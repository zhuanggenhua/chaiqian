#include "CantonBattle.h"
#include "StreetContact.h"
#include "DebrisShadow.h"
#include "CantonBreakField.h"
#include "CantonTower.h"
#include "CantonArena.h"
#include "Materials/MaterialInstanceDynamic.h"
#include "ProceduralMeshComponent.h"
#include "Engine/StaticMeshActor.h"
#include "EngineUtils.h"
#include "Components/SphereComponent.h"
#include "DrawDebugHelpers.h"
#include "Async/Async.h"
#include "Async/ParallelFor.h"
#include "PhysicsEngine/PhysicsConstraintComponent.h"
#include "PhysicsEngine/BodySetup.h"
#include "PhysicalMaterials/PhysicalMaterial.h"
#include "Serialization/MemoryReader.h"
#include "Misc/FileHelper.h"
#include "Materials/MaterialInterface.h"
#include "SceneInterface.h"
#include "CantonBending.h"
#include "Presentation/CollapseFX.h"

namespace
{
constexpr int Side=3200, Step=200, PlazaCells=Side/Step;
constexpr int TileColumns=(CantonArena::East-CantonArena::West)/Side;
constexpr int TileRows=(CantonArena::South-CantonArena::North)/Side;
static FVector TileOrigin(FIntVector Tile)
{
    return FVector(CantonArena::West+Tile.X*Side,CantonArena::North+Tile.Y*Side,Tile.Z*Side);
}
struct FBatch
{
    TArray<FVector> Vert,Normal;
    TArray<int32> MemberEnds;
    TArray<FVector2D> UV;
    TArray<int32> Id;
    void Face(FVector A,FVector B,FVector C,FVector Out)
    {
        FVector Dir=FVector::CrossProduct(C-A,B-A);
        if(!Dir.Normalize()) return;
        if(Dir.Dot(Out)<0){Swap(B,C);Dir=-Dir;}
        for(FVector V:{A,B,C})
        {
            Id.Add(Vert.Add(V));
            Normal.Add(Dir);
            UV.Emplace((V.X-CantonArena::West)/(TileColumns*Side),(V.Y-CantonArena::North)/(TileRows*Side));
        }
    }
    void Set(UProceduralMeshComponent* Comp,int32 Index,UMaterialInterface* Mat,bool Collision=true) const
    {
        if(Id.IsEmpty()){if(Comp->GetNumSections()>Index)Comp->ClearMeshSection(Index);return;}
        Comp->CreateMeshSection(Index,Vert,Id,Normal,UV,{}, {},Collision);
        Comp->SetMaterial(Index,Mat);
    }
};
// A full annulus has a large, mostly empty shadow footprint. Keep narrow
// cores together and split broad rings into quadrants or octants. Assign
// whole members, never individual triangles of the same collision shell.
void BuildTowerPatches(FCitySurface& Surface)
{
    constexpr double BandHeight=3200.;
    constexpr double Span=3200.;
    TMap<int32,double> ReachSquared;
    for(auto& Member:Surface.Members)
    {
        const int32 Band=FMath::Max(0,FMath::FloorToInt(Member.Center.Z/BandHeight));
        Member.PatchId=Band;
        double& Radius2=ReachSquared.FindOrAdd(Band,0.);
        for(int32 I=Member.First;I<Member.First+Member.Count;++I)
            Radius2=FMath::Max(Radius2,Surface.Positions[I].SizeSquared2D());
    }
    for(auto& Member:Surface.Members)
    {
        const double Radius2=ReachSquared.FindChecked(Member.PatchId);
        const FVector& P=Member.Center;
        int32 Sector=0;
        if(Radius2>FMath::Square(Span*.5))
            Sector=(P.X<0.?1:0)|(P.Y<0.?2:0);
        if(Radius2>FMath::Square(Span)&&FMath::Abs(P.X)>FMath::Abs(P.Y))
            Sector|=4;
        Member.PatchId=Member.PatchId*8+Sector;
    }
    // CantonTower::Prepare has verified that all three corners belong
    // to the same member. Its original indices and winding stay intact.
    for(int32 I=0;I<Surface.Triangles.Num();I+=3)
    {
        const int32* Face=Surface.Triangles.GetData()+I;
        const int32 Key=Surface.Members[Surface.MemberOf[Face[0]]].PatchId;
        Surface.Patches.FindOrAdd(Key).Faces.Append(Face,3);
    }
}
UProceduralMeshComponent* Solid(AActor* Owner)
{
    auto* M=NewObject<UProceduralMeshComponent>(Owner);
    M->SetCollisionProfileName(TEXT("BlockAllDynamic"));
    M->bUseComplexAsSimpleCollision=true;
    M->RegisterComponent();
    return M;
}

}

// VSM marks the full chunk bounds for every material section. All opaque
// sections with the same culling mode can submit their depth in one batch.
// Keep face winding and local positions. Never merge opacity masks or WPO.
int32 BatchDebrisShadow(UProceduralMeshComponent* Chunk,TWeakObjectPtr<UProceduralMeshComponent>* OutProxy)
{
    const int32 Sections=Chunk->GetNumSections();
    if(Sections<2)return Sections;
    struct FDepthBatch
    {
        UMaterialInterface* Material=nullptr;
        TArray<FVector> Positions;
        TArray<int32> Indices;
        TMap<FVector,int32> Vertex;
    };
    FDepthBatch Depth[2];
    int32 Batches=0;
    for(int32 Slot=0;Slot<Sections;++Slot)
    {
        if(Chunk->GetProcMeshSection(Slot)->ProcIndexBuffer.IsEmpty())continue;
        UMaterialInterface* Material=Chunk->GetMaterial(Slot);
        if(!Material||Material->GetBlendMode()!=BLEND_Opaque||
            Material->IsUsingWorldPositionOffset_Concurrent(Chunk->GetScene()->GetShaderPlatform()))
        {
            // A later material can invalidate a previously merged storey.
            if(OutProxy&&OutProxy->IsValid())
            {
                OutProxy->Get()->DestroyComponent();
                OutProxy->Reset();
                Chunk->SetCastShadow(true);
            }
            return Sections;
        }
        auto& Batch=Depth[Material->IsTwoSided()?1:0];
        if(!Batch.Material){Batch.Material=Material;++Batches;}
    }
    if(!Batches||Batches>=Sections)return Sections;
    for(int32 Slot=0;Slot<Sections;++Slot)
    {
        const FProcMeshSection* Part=Chunk->GetProcMeshSection(Slot);
        if(Part->ProcIndexBuffer.IsEmpty())continue;
        auto& Batch=Depth[Chunk->GetMaterial(Slot)->IsTwoSided()?1:0];
        if(OutProxy)
        {
            // During the staged cut copy contiguous buffers, without rehashing
            // every corner of all earlier layers each frame.
            const int32 Base=Batch.Positions.Num();
            for(const auto& V:Part->ProcVertexBuffer)Batch.Positions.Add(V.Position);
            for(uint32 Id:Part->ProcIndexBuffer)Batch.Indices.Add(Base+Id);
            continue;
        }
        for(uint32 Id:Part->ProcIndexBuffer)
        {
            const FVector P=Part->ProcVertexBuffer[Id].Position;
            int32& Index=Batch.Vertex.FindOrAdd(P,INDEX_NONE);
            if(Index==INDEX_NONE)Index=Batch.Positions.Add(P);
            Batch.Indices.Add(Index);
        }
    }
    auto* Proxy=OutProxy?OutProxy->Get():nullptr;
    if(!Proxy)
    {
        Proxy=NewObject<UProceduralMeshComponent>(Chunk->GetOwner());
        Proxy->SetupAttachment(Chunk);
        Proxy->SetCollisionEnabled(ECollisionEnabled::NoCollision);
        Proxy->SetGenerateOverlapEvents(false);
        Proxy->SetCanEverAffectNavigation(false);
        Proxy->SetHiddenInGame(true);
        Proxy->SetCastShadow(true);
        Proxy->SetCastHiddenShadow(true);
        Proxy->SetRenderInMainPass(false);
        Proxy->SetRenderInDepthPass(false);
        Proxy->SetVisibleInRayTracing(false);
        Proxy->SetAffectDistanceFieldLighting(false);
        Proxy->SetAffectDynamicIndirectLighting(false);
    }
    int32 Slot=0;
    for(auto& Batch:Depth)if(Batch.Material)
    {
        Proxy->CreateMeshSection(Slot,Batch.Positions,Batch.Indices,{}, {}, {}, {},false);
        Proxy->SetMaterial(Slot++,Batch.Material);
    }
    if(!Proxy->IsRegistered())Proxy->RegisterComponent();
    if(OutProxy)*OutProxy=Proxy;
    Chunk->SetCastShadow(false);
    return Slot;
}

ACantonTerrainBrush::ACantonTerrainBrush()
{
    BoundsGuide=CreateDefaultSubobject<USphereComponent>(TEXT("Extent"));
    RootComponent=BoundsGuide;
    BoundsGuide->SetCollisionEnabled(ECollisionEnabled::NoCollision);
    BoundsGuide->SetGenerateOverlapEvents(false);
    BoundsGuide->SetHiddenInGame(true);
    BoundsGuide->SetUsingAbsoluteScale(true);
    BoundsGuide->InitSphereRadius(Radius);
}

void ACantonTerrainBrush::OnConstruction(const FTransform& Transform)
{
    Super::OnConstruction(Transform);
    BoundsGuide->SetSphereRadius(Radius);
    BoundsGuide->ShapeColor=!bEnabled?FColor::Silver:bTunnel?FColor::Orange:Elevation<0?FColor::Cyan:FColor::Green;
    BoundsGuide->MarkRenderStateDirty();
}

void ACantonTerrainBrush::PreviewTerrain()
{
#if WITH_EDITOR
    if(!GetWorld()||GetWorld()->IsGameWorld())return;
    FActorSpawnParameters Params;
    Params.ObjectFlags=RF_Transient;
    auto* Proxy=GetWorld()->SpawnActor<ACantonPlaza>(Params);
    if(!Proxy)return;
    Proxy->ReadBrushes();
    const FVector C=GetActorLocation();
    for(int i=-12;i<=12;++i)
    for(int j=-12;j<=12;++j)
    {
        auto Sample=[&](int X,int Y)
        {
            FVector V=C+FVector(X,Y,0)*(Radius/12.f);
            V.Z=Proxy->Ground(V);
            return V;
        };
        const FVector P=Sample(i,j);
        if(i<12)DrawDebugLine(GetWorld(),P,Sample(i+1,j),FColor::Cyan,false,8,1,6);
        if(j<12)DrawDebugLine(GetWorld(),P,Sample(i,j+1),FColor::Cyan,false,8,1,6);
    }
    Proxy->Destroy();
#endif
}

#include "CantonBlocks.inl"

ACantonPlaza::ACantonPlaza()
{
    PrimaryActorTick.bCanEverTick=true;
    RootComponent=CreateDefaultSubobject<USceneComponent>(TEXT("SurveyOrigin"));
}

void ACantonPlaza::Tick(float Dt)
{
    Super::Tick(Dt);
    FlushTerrain();
    FallRocks(Dt);
    StepStreetFurniture(Dt);
    SettleTower(Dt);
    if(Blocks)Blocks->Step(Dt);
}

void ACantonPlaza::ReadBrushes()
{
    for(TActorIterator<ACantonTerrainBrush> B(GetWorld());B;++B)
    {
        if(!B->bEnabled)continue;
        const FVector C=B->GetActorLocation();
        if(B->bTunnel) Voids.Emplace(C,B->Radius);
        else Sculpt.Emplace(C.X,C.Y,B->Elevation,B->Radius);
    }
}

static float SurfaceHeight(const FVector& V,TConstArrayView<FVector4> Sculpt)
{
    const double W=FMath::Clamp((-7400.-V.X)/1800.,0.,1.),E=FMath::Clamp((V.X-9400.)/1400.,0.,1.);
    const double Z=-241.6*W-246.2*E;
    // Measured west ramp. This changes grade only, never the playable limits.
    const double West=FMath::Lerp(-9600.,-9200.,FMath::Clamp((V.Y-19200.)/2800.,0.,1.));
    const double Skirt=FMath::Clamp(FMath::Max3((West-V.X)/(West+11200.),(V.X-10800.)/1500.,(-V.Y-10400.)/1500.),0.,1.);
    const double Base=FMath::Lerp(FMath::Lerp(Z,-314.,FMath::Clamp((-V.Y-8000.)/2400.,0.,1.)),-510.,Skirt);
    double Delta=0;
    for(const auto& B:Sculpt)
    {
        const double R2=FVector::DistSquared2D(V,FVector(B));
        if(R2<B.W*B.W)Delta+=B.Z*(1.-FMath::SmoothStep(0.,B.W,FMath::Sqrt(R2)));
    }
    const double Edge=CantonArena::Margin(V);
    return float(Base+FMath::Clamp(Delta,-2400.,2400.)*FMath::SmoothStep(0.,400.,Edge));
}
float ACantonPlaza::GradeBefore(const FVector& V,TConstArrayView<FVector4> Mounds) const
{
    return SurfaceHeight(V,Mounds);
}
float ACantonPlaza::Grade(const FVector& V) const
{
    if(CantonArena::Margin(V)<0.)
    {
        // Query only the native Landscape heightfields. A world visibility
        // trace here would mistake decks, falling steel and roofs for soil.
        const FVector Start(V.X,V.Y,5000.),End(V.X,V.Y,CantonArena::Lava);
        for(const auto& Ref:LandscapeFields)
        {
            auto* Field=Ref.Get();
            if(!Field)continue;
            const FBox Box=Field->Bounds.GetBox();
            if(V.X<Box.Min.X-.1||V.X>Box.Max.X+.1||V.Y<Box.Min.Y-.1||V.Y>Box.Max.Y+.1)continue;
            FHitResult Hit;
            if(Field->LineTraceComponent(Hit,Start,End,FCollisionQueryParams(SCENE_QUERY_STAT(CantonGrade),true)))
                return float(Hit.ImpactPoint.Z);
        }
    }
    return SurfaceHeight(V,Sculpt);
}
void ACantonPlaza::DisturbMagma(int32 Victim,const FVector& Point,float Radius)
{
    if(!Magma)return;
    auto* Surface=CastChecked<UMaterialInstanceDynamic>(Magma->GetMaterial(0));
    Surface->SetVectorParameterValue(Victim?TEXT("Splash1"):TEXT("Splash0"),
        FLinearColor(Point.X,Point.Y,Point.Z,Radius));
}

// The editable tiles terminate against solid strata. Outside this footprint
// the surveyed grade continues, but neither craters nor liquid follow it.
void ACantonPlaza::BuildBedrock()
{
    // The four existing R16 landscapes meet the editable square exactly.
    // Reuse their collision geometry, including edits made in Landscape mode.
    const UClass* Heightfield=FindObject<UClass>(nullptr,TEXT("/Script/Landscape.LandscapeHeightfieldCollisionComponent"));
    if(Heightfield)
        for(TActorIterator<AActor> It(GetWorld());It;++It)
            for(UActorComponent* Component:It->GetComponents())
                if(Component&&Component->IsA(Heightfield))
                    LandscapeFields.Add(CastChecked<UPrimitiveComponent>(Component));
    UE_LOG(LogTemp,Display,TEXT("Canton native landscape fields=%d"),LandscapeFields.Num());
    FBatch RockWall,Boundary;
    constexpr double Depth=CantonArena::Lava;
    const FVector Corners[]={{CantonArena::West,CantonArena::North,Depth},
        {CantonArena::East,CantonArena::North,Depth},{CantonArena::East,CantonArena::South,Depth},
        {CantonArena::West,CantonArena::South,Depth}};
    Boundary.Face(Corners[0],Corners[1],Corners[2],FVector::UpVector);
    Boundary.Face(Corners[2],Corners[3],Corners[0],FVector::UpVector);
    for(int i=0;i<4;i++)
    {
        const FVector A=Corners[i],B=Corners[(i+1)%4];
        const FVector Across=(B-A).GetSafeNormal();
        const FVector Outside=Across.Cross(FVector::UpVector);
        const int N=FMath::RoundToInt((B-A).Size()/Step);
        auto Rim=[&](int J)
        {
            FVector Vertex=A+Across*(Step*J);
            Vertex.Z=Grade(Vertex);
            return Vertex;
        };
        for(int j=0;j<N;++j)
        {
            const FVector C=Rim(j),D=Rim(j+1);
            const FVector Low(C.X,C.Y,Depth),End(D.X,D.Y,Depth);
            RockWall.Face(C,D,End,-Outside);RockWall.Face(C,End,Low,-Outside);
        }
    }
    auto* Bedrock=Solid(this);
    Bedrock->ComponentTags.Add(TEXT("CantonBedrock"));
    RockWall.Set(Bedrock,0,Rock);
    Boundary.Set(Magma,0,Magma->GetMaterial(0),false);
}

void ACantonPlaza::ConfigureCity()
{
    UCantonBreakField::Prepare(*this);
    TMap<int32,AStaticMeshActor*> Actors;
    for(TActorIterator<AStaticMeshActor> It(GetWorld());It;++It)
    {
        if(!It->Tags.Num())continue;
        const FString Name=It->Tags[0].ToString();
        if(Name.StartsWith(TEXT("SM_GZ")))Actors.Add(FCString::Atoi(*Name.Right(3)),*It);
    }
    TArray<uint8> Bytes;
    if(!Actors.Contains(113)||!FFileHelper::LoadFileToArray(Bytes,*(FPaths::ProjectContentDir()/TEXT("Fabrication/Plaza.bin"))))return;
    FMemoryReader R(Bytes);
    while(!R.AtEnd())
    {
        int32 ID,Count,Faces;
        R<<ID<<Count<<Faces;
        if(!Actors.Contains(ID)||Count<0||Faces<0||Count>2000000||Faces>2000000||R.TotalSize()-R.Tell()<12LL*(Count+Faces))return;
        auto& Surf=City.AddDefaulted_GetRef();
        Surf.Index=ID;
        Surf.Original=Actors[ID];
        for(int i=0;i<Count;i++)
        {
            FVector3f V;
            R.Serialize(&V,12);
            Surf.Positions.Emplace(V);
            Surf.Bounds+=FVector(V);
        }
        Surf.Triangles.SetNumUninitialized(Faces*3);
        R.Serialize(Surf.Triangles.GetData(),Faces*12);
        if(ID<19)
        {
            if(!CantonTower::Prepare(Surf))
            {
                UE_LOG(LogTemp,Error,TEXT("Canton lattice index mismatch GZ%03d"),ID);
                return;
            }
            BuildTowerPatches(Surf);
            for(auto& Pair:Surf.Patches)
            {
                UpdatePatch(Surf,Pair.Key);
                Pair.Value.Mesh->SetVisibility(ID==3||ID==7||ID==12);
            }
            if(ID==3||ID==7||ID==12)Surf.Original->SetActorHiddenInGame(true);
            Surf.Original->SetActorEnableCollision(false);
        }
    }
    Blocks=MakeShared<FCantonBlocks>(*this);
    auto AddSolid=[&](const TCHAR* Label,const TArray<FVector>& V){Blocks->Add(Label,V);};
#include "PearlRoofs.inl"
    auto* Original=Actors[113];
    Pavement=Original->GetStaticMeshComponent()->GetMaterial(0);
    Rock=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/Canton/Materials/MI_GZ_029.MI_GZ_029"));
    if(!Pavement||!Rock)return;
    auto* Exposed=UMaterialInstanceDynamic::Create(Rock,this);
    Exposed->SetScalarParameterValue(TEXT("Excavated"),1.f);
    Rock=Exposed;
    auto* Slab=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/Canton/Fracture/MI_Cut.MI_Cut"));
    if(!Slab||!Blocks->Init(Actors,Slab))
    {
        UE_LOG(LogTemp,Error,TEXT("Failed to associate near-bank buildings with facade geometry"));
        return;
    }
    UCantonCollapseFX::Prepare(*this);
    if(!BuildServiceBuildings())return;
    // The source artist combined 45 pedestals in one actor. Only two belong
    // to the service buildings. Preserve all 516 faces of the other 43.
    AStaticMeshActor* Plinths=nullptr;
    for(TActorIterator<AStaticMeshActor> It(GetWorld()); It; ++It)
        if(It->ActorHasTag("SM_PR_Legacy153")){Plinths=*It;break;}
    TArray<uint8> KeepBytes;
    if(!Plinths||!FFileHelper::LoadFileToArray(KeepBytes,*(FPaths::ProjectContentDir()/TEXT("Fabrication/ApronKeep.bin"))))
    {
        UE_LOG(LogTemp,Error,TEXT("Canton missing Pearl service plinth source"));return;
    }
    FMemoryReader Reader(KeepBytes);
    int32 FaceCount=0;
    Reader<<FaceCount;
    if(FaceCount!=516||Reader.TotalSize()!=4+FaceCount*36)
    {
        UE_LOG(LogTemp,Error,TEXT("Canton plinth export mismatch"));return;
    }
    FBatch Keep;
    for(int32 K=0;K<FaceCount;++K)
    {
        FVector3f V[3];
        Reader.Serialize(V,36);
        const FVector A(V[0]),B(V[1]),C(V[2]);
        Keep.Face(A,B,C,FVector::CrossProduct(C-A,B-A));
    }
    auto* StaticBases=Solid(this);
    StaticBases->SetCollisionEnabled(ECollisionEnabled::NoCollision);
    Keep.Set(StaticBases,0,Plinths->GetStaticMeshComponent()->GetMaterial(0),false);
    Plinths->SetActorHiddenInGame(true);
    Plinths->SetActorEnableCollision(false);
    UE_LOG(LogTemp,Display,TEXT("Canton plinth preserved=%d mutable=%d"),Keep.Id.Num()/3,ServiceBuildings.Num());
    Original->SetActorHiddenInGame(true);
    Original->SetActorEnableCollision(false);
    // Every playable surface belongs to a mutable tile. The only continuous
    // plane underneath is the non-colliding hazard, visible through deep cuts.
    auto* LavaMaterial=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/Finish/Materials/M_Magma.M_Magma"));
    if(!LavaMaterial){UE_LOG(LogTemp,Error,TEXT("Missing Canton magma material"));return;}
    Magma=Solid(this);
    Magma->ComponentTags.Add(TEXT("CantonMagma"));
    Magma->SetCollisionEnabled(ECollisionEnabled::NoCollision);
    Magma->SetCastShadow(false);
    ReadBrushes();
    Magma->SetMaterial(0,UMaterialInstanceDynamic::Create(LavaMaterial,this));
    BuildBedrock();
    SetupStreetFurniture();
    if(!StreetFurniture){UE_LOG(LogTemp,Error,TEXT("Canton street setup failed"));return;}
    TArray<FVector4> Initial=MoveTemp(Voids);
    for(int x=0;x<TileColumns;x++)for(int y=0;y<TileRows;y++){
        PendingTerrain.Add({x,y,-1});
        if(!Sculpt.IsEmpty())PendingTerrain.Add({x,y,0});
    }
    for(const auto& C:Initial)Excavate(FVector(C),C.W);
    FlushTerrain();
    bConfigured=true;
    UE_LOG(LogTemp,Display,TEXT("Canton structure=%d terrain=%d"),City.Num(),Tiles.Num());
}
void ACantonPlaza::UpdatePatch(FCitySurface& S,int Id)
{
    auto& Cell=S.Patches.FindChecked(Id);
    if(!Cell.Mesh.IsValid())
    {
        Cell.Mesh=Solid(this);
        if(CantonTower::Skeleton(S.Index))Cell.Mesh->ComponentTags.Add(TEXT("CantonSteel"));
        if(S.Index==12)Cell.Mesh->ComponentTags.Add(TEXT("CantonGlass"));
        Cell.Mesh->ComponentTags.Add(TEXT("CantonSection"));
        Cell.Mesh->bUseAsyncCooking=true;
    }
    FBatch Batch;
    auto& V=S.Positions;
    auto& Tris=Cell.Faces;
    for(int i=0;i<Tris.Num();i+=3)
    {
        const FVector A=V[Tris[i]],B=V[Tris[i+1]],C=V[Tris[i+2]];
        Batch.Face(A,B,C,FVector::CrossProduct(C-A,B-A));
    }
    const bool Collision=CantonTower::Physical(S.Index);
    if(!Collision)Cell.Mesh->SetCollisionEnabled(ECollisionEnabled::NoCollision);
    Batch.Set(Cell.Mesh.Get(),0,S.Original->GetStaticMeshComponent()->GetMaterial(0),Collision);
}
struct FCantonTile
{
    FIntVector Tile;
    FBatch Surface,Stone;
    bool Unchanged=false;
};

struct FCantonMeshJob
{
    TArray<FCantonTile> Tiles;
    TArray<FVector4> Voids,Sculpt;
    int32 PreviousCount=0;
    TAtomic<bool> Ready{false};
};

// Only value types cross the task boundary. Neither the world nor its components
// are captured, including when the player restarts with a job still in flight.
static void CalculateTile(FCantonTile& Data,int32 PreviousCount,const TArray<FVector4>& Voids,const TArray<FVector4>& Sculpt)
{
    const FIntVector Tile=Data.Tile;
    const FVector Start=TileOrigin(Tile);
    const FBox Cell(Start,Start+FVector(Side));
    TArray<FVector4> Cuts;
    int OldCuts=0;
    for(int i=0;i<Voids.Num();++i)
    {
        const auto& V=Voids[i];
        if(Cell.ComputeSquaredDistanceToPoint(FVector(V))>FMath::Square(V.W+Step*1.74))continue;
        Cuts.Add(V);
        if(i<PreviousCount)++OldCuts;
    }
    // Dynamic upheaval can change the grade without touching a void in
    // the same tile. Restrict those edits to their two surface layers.
    TArray<FVector4> LocalGrade;
    if(Tile.Z>=-1)
        for(const auto& B:Sculpt)
            if(Cell.ComputeSquaredDistanceToPoint(FVector(B.X,B.Y,Start.Z))<=FMath::Square(B.W+Step))
                LocalGrade.Add(B);
    if(Tile.Z>=0&&LocalGrade.IsEmpty())return;
    bool Changed=PreviousCount<0||!LocalGrade.IsEmpty();
    auto& Surface=Data.Surface;
    auto& Stone=Data.Stone;
    const auto Grade=[&](const FVector& V){return SurfaceHeight(V,LocalGrade);};
    constexpr int Spacing=Step/2;
    static_assert(Step==2*Spacing&&Side%Step==0);
    if(Cuts.IsEmpty()&&Tile.Z==-1&&LocalGrade.IsEmpty())
    {
        for(int x=0;x<PlazaCells;x++)for(int y=0;y<PlazaCells;y++)
        {
            auto Base=[&](int I,int J){FVector V=Start+FVector(I*Step,J*Step,Side);V.Z=Grade(V);return V;};
            auto A=Base(x,y),B=Base(x,y+1),C=Base(x+1,y+1),D=Base(x+1,y);
            if(x>0&&y>0&&x+1<PlazaCells&&y+1<PlazaCells)
            {
                Surface.Face(A,B,C,FVector::UpVector);Surface.Face(A,C,D,FVector::UpVector);
                continue;
            }
            // Every border must sample the same grade at the same pitch as
            // the tetrahedral neighbour, even before that neighbour is dug.
            auto Half=[&](FVector P,FVector Q)
            {
                FVector M=(P+Q)*.5;
                M.Z=Grade(M);
                return M;
            };
            const FVector Center=Half(A,C);
            auto Border=[&](FVector P,FVector Q,bool Split)
            {
                if(!Split){Surface.Face(P,Q,Center,FVector::UpVector);return;}
                const FVector M=Half(P,Q);
                Surface.Face(P,M,Center,FVector::UpVector);
                Surface.Face(M,Q,Center,FVector::UpVector);
            };
            Border(A,B,x==0);Border(B,C,y+1==PlazaCells);
            Border(C,D,x+1==PlazaCells);Border(D,A,y==0);
        }
    }
    else
    {
        if(Cuts.IsEmpty()&&(Tile.Z<-1||LocalGrade.IsEmpty()))return;
        // Intact tiles use the original two-metre street grid. Refine only
        // edited tiles; compute sphere distances in the narrow affected band
        // instead of evaluating every historical cut at every lattice point.
        constexpr int Cells=Side/Spacing,W=Cells+1;
        constexpr float Band=Spacing*1.74f;
        struct FSample { float Grade, Cut; };
        TArray<FSample> Samples;
        Samples.SetNumUninitialized(W*W*W);
        for(int y=0;y<W;++y)for(int x=0;x<W;++x)
        {
            const FVector Base=Start+FVector(x,y,0)*Spacing;
            const double Elevation=Grade(Base);
            for(int z=0;z<W;++z)
                Samples[x+W*y+W*W*z]={float(Base.Z+z*Spacing-Elevation),-Band};
        }
        for(int Index=0;Index<Cuts.Num();++Index)
        {
            const auto& Cut=Cuts[Index];
            const FVector C=FVector(Cut)-Start;
            const double R=Cut.W+Band;
            auto Lo=[&](double V){return FMath::Max(0,FMath::CeilToInt((V-R)/Spacing));};
            auto Hi=[&](double V){return FMath::Min(Cells,FMath::FloorToInt((V+R)/Spacing));};
            const int X0=Lo(C.X),X1=Hi(C.X),Y0=Lo(C.Y),Y1=Hi(C.Y),Z0=Lo(C.Z),Z1=Hi(C.Z);
            for(int z=Z0;z<=Z1;++z)for(int y=Y0;y<=Y1;++y)
            {
                const double D=FMath::Square(C.Z-z*Spacing)+FMath::Square(C.Y-y*Spacing);
                if(D>R*R)continue;
                for(int x=X0;x<=X1;++x)
                {
                    auto& Sample=Samples[x+W*y+W*W*z];
                    if(Sample.Grade>Band||Sample.Cut>=Band)continue;
                    const double D2=D+FMath::Square(C.X-x*Spacing);
                    if(D2>=R*R)continue;
                    const float Next=float(Cut.W-FMath::Sqrt(D2));
                    if(Next<=Sample.Cut)continue;
                    Changed|=Index>=OldCuts;
                    Sample.Cut=Next;
                }
            }
        }
        if(!Changed){Data.Unchanged=true;return;}
        constexpr int Tet[][4]={{0,1,3,7},{0,3,2,7},{0,2,6,7},{0,6,4,7},{0,4,5,7},{0,5,1,7}};
        struct FRimVertex { FVector At; double Other; };
        for(int z=0;z<Cells;z++)for(int y=0;y<Cells;y++)for(int x=0;x<Cells;x++)
        {
            FSample D[8];
            int RoadBits=0,CutBits=0;
            for(int k=0;k<8;k++)
            {
                const int a=x+(k&1),b=y+((k>>1)&1),c=z+(k>>2);
                D[k]=Samples[a+b*W+c*W*W];
                if(D[k].Grade<0)RoadBits|=1<<k;
                if(D[k].Cut<0)CutBits|=1<<k;
            }
            if(!RoadBits||!CutBits||(RoadBits==255&&CutBits==255))continue;
            FVector P[8];
            for(int k=0;k<8;k++)
                P[k]=Start+FVector(x+(k&1),y+((k>>1)&1),z+(k>>2))*Spacing;
            for(const auto& T:Tet)
            {
                auto Emit=[&](bool Top)
                {
                    int I[4],O[4],a=0,b=0;
                    const int Mask=Top?RoadBits:CutBits;
                    for(int k:T)if(Mask&(1<<k))I[a++]=k;else O[b++]=k;
                    if(!a||!b)return;
                    const FVector Normal=P[O[0]]-P[I[0]];
                    auto Edge=[&](int L,int R)->FRimVertex
                    {
                        const double A=Top?D[L].Grade:D[L].Cut, B=Top?D[R].Grade:D[R].Cut;
                        const double C=Top?D[L].Cut:D[L].Grade, E=Top?D[R].Cut:D[R].Grade;
                        const double U=A/(A-B);
                        return {FMath::Lerp(P[L],P[R],U),FMath::Lerp(C,E,U)};
                    };
                    FRimVertex Hull[4];
                    const int Count=a==2?4:3;
                    if(a==2)
                    {
                        Hull[0]=Edge(I[0],O[0]);Hull[1]=Edge(I[0],O[1]);
                        Hull[2]=Edge(I[1],O[1]);Hull[3]=Edge(I[1],O[0]);
                    }
                    else for(int k=0;k<3;k++)
                        Hull[k]=a==1?Edge(I[0],O[k]):Edge(I[k],O[0]);
                    // Clip both polygons to the same intersection line. A
                    // clipped convex quad has at most five vertices.
                    FVector Ring[5];
                    int N=0;
                    for(int k=0;k<Count;k++)
                    {
                        const auto& A=Hull[k?k-1:Count-1];
                        const auto& B=Hull[k];
                        if((A.Other<0&&B.Other>0)||(A.Other>0&&B.Other<0))
                            Ring[N++]=FMath::Lerp(A.At,B.At,A.Other/(A.Other-B.Other));
                        if(B.Other<=0.)Ring[N++]=B.At;
                    }
                    if(N<3)return;
                    FBatch& Batch=Top?Surface:Stone;
                    const int First=Batch.Vert.Num();
                    for(int k=2;k<N;k++)Batch.Face(Ring[0],Ring[k-1],Ring[k],Normal);
                    if(Top)
                    {
                        if(!LocalGrade.IsEmpty())
                        {
                            const FVector DX(Spacing*.42,0,0),DY(0,Spacing*.42,0);
                            for(int Index=First;Index<Surface.Vert.Num();++Index)
                            {
                                const FVector V=Surface.Vert[Index];
                                Surface.Normal[Index]=FVector(Grade(V-DX)-Grade(V+DX),
                                    Grade(V-DY)-Grade(V+DY),Spacing*.84).GetSafeNormal();
                            }
                        }
                        return;
                    }
                    for(int Index=First;Index<Stone.Vert.Num();++Index)
                    {
                        const FVector Point=Stone.Vert[Index];
                        double Best=-MAX_dbl;
                        FVector Inward=FVector::ZeroVector;
                        for(const FVector4& Cut:Cuts)
                        {
                            const FVector Ray=FVector(Cut)-Point;
                            const double Field=Cut.W-Ray.Size();
                            if(Field>Best){Best=Field;Inward=Ray;}
                        }
                        if(Inward.Normalize()&&Inward.Dot(Stone.Normal[Index])>.55)
                            Stone.Normal[Index]=(Stone.Normal[Index]*.67+Inward*.33).GetSafeNormal();
                    }
                };
                if(RoadBits!=255)Emit(true);
                if(CutBits!=255)Emit(false);
            }
        }
    }
}

void ACantonPlaza::PublishTile(const FCantonTile& Data)
{
    if(Data.Unchanged)return;
    const FIntVector Tile=Data.Tile;
    if(Data.Surface.Id.IsEmpty()&&Data.Stone.Id.IsEmpty()&&!Tiles.Contains(Tile))return;
    auto& Ptr=Tiles.FindOrAdd(Tile);
    if(!Ptr.IsValid())
    {
        Ptr=Solid(this);
        Ptr->ComponentTags.Add(TEXT("CantonSoil"));
    }
    auto* Mesh=Ptr.Get();
    const auto& Top=Data.Surface;
    if(Data.Stone.Id.IsEmpty())
    {
        // The next surface create/clear commits the whole component, including
        // removal of the rock faces that may have existed on the previous cut.
        if(auto* OldRock=Mesh->GetProcMeshSection(1))OldRock->Reset();
        Mesh->bUseAsyncCooking=bConfigured;
        Top.Set(Mesh,0,Pavement);
        return;
    }

    // Every PMC Create/Clear starts another cook of all collision sections.
    // Stage the pavement in slot 0 and publish both with the rock commit.
    // A new two-material tile first needs an empty slot; allocate it with no
    // triangles and no async work, never publishing a half-edited collider.
    if(!Top.Id.IsEmpty()&&!Mesh->GetNumSections())
    {
        Mesh->bUseAsyncCooking=false;
        Mesh->SetProcMeshSection(0,FProcMeshSection());
    }
    if(auto* Surface=Mesh->GetProcMeshSection(0))
    {
        Surface->Reset();
        if(!Top.Id.IsEmpty())
        {
            // FBatch::Face emits three fresh, fully attributed vertices per
            // triangle. Keep its winding, normals, UVs and material numbering.
            check(Top.Id.Num()==Top.Vert.Num()&&Top.Normal.Num()==Top.Vert.Num()&&Top.UV.Num()==Top.Vert.Num());
            Surface->ProcVertexBuffer.Reserve(Top.Vert.Num());
            Surface->ProcIndexBuffer.Reserve(Top.Id.Num());
            for(int32 I=0;I<Top.Vert.Num();++I)
            {
                auto& V=Surface->ProcVertexBuffer.AddDefaulted_GetRef();
                V.Position=Top.Vert[I];
                V.Normal=Top.Normal[I];
                V.UV0=Top.UV[I];
                Surface->SectionLocalBox+=V.Position;
                checkSlow(Top.Id[I]==I);
                Surface->ProcIndexBuffer.Add(Top.Id[I]);
            }
            Surface->bEnableCollision=true;
            Mesh->SetMaterial(0,Pavement);
        }
    }
    Mesh->bUseAsyncCooking=bConfigured;
    Data.Stone.Set(Mesh,1,Rock);
}

void ACantonPlaza::FlushTerrain()
{
    if(ActiveMeshJob)
    {
        if(!ActiveMeshJob->Ready.Load())return;
        for(const auto& Data:ActiveMeshJob->Tiles)PublishTile(Data);
        for(auto& Rockfall:FallingRocks)
        {
            if(!Rockfall.ReleaseCut||Rockfall.ReleaseCut>QueuedCutCount)continue;
            Rockfall.ReleaseCut=0;
            if(auto* Mesh=Rockfall.Mesh.Get())Mesh->SetVisibility(true);
        }
        ActiveMeshJob.Reset();
    }
    if(PendingTerrain.IsEmpty())return;
    // Handle all cuts from the same tick together, after direct structural
    // damage but before the asynchronous mesh job publishes its new surface.
    if(Voids.Num()!=QueuedCutCount)CheckFootings();
    auto Job=MakeShared<FCantonMeshJob,ESPMode::ThreadSafe>();
    Job->PreviousCount=bConfigured?QueuedCutCount:-1;
    QueuedCutCount=Voids.Num();
    Job->Voids=Voids;
    Job->Sculpt=Sculpt;
    Job->Tiles.SetNum(PendingTerrain.Num());
    for(int i=0;i<PendingTerrain.Num();i++)Job->Tiles[i].Tile=PendingTerrain[i];
    PendingTerrain.Reset();
    auto Compute=[Job]()
    {
        ParallelFor(Job->Tiles.Num(),[&](int i)
        {
            CalculateTile(Job->Tiles[i],Job->PreviousCount,Job->Voids,Job->Sculpt);
        });
        Job->Ready.Store(true);
    };
    if(!bConfigured)
    {
        Compute();
        for(const auto& Data:Job->Tiles)PublishTile(Data);
        return;
    }
    ActiveMeshJob=Job;
    AsyncTask(ENamedThreads::AnyBackgroundThreadNormalTask,MoveTemp(Compute));
}
void ACantonPlaza::RaiseRim(FVector At,float Height,float Radius)
{
    if(!bConfigured||Radius<=0.f||CantonArena::Margin(At)<-Radius)return;
    Sculpt.Emplace(At.X,At.Y,Height,Radius);
    const FVector Origin(At.X,At.Y,0.);
    const double Range=Radius+Step;
    const int X0=FMath::Max(0,FMath::FloorToInt((At.X-Range-CantonArena::West)/Side));
    const int Y0=FMath::Max(0,FMath::FloorToInt((At.Y-Range-CantonArena::North)/Side));
    const int X1=FMath::Min(TileColumns-1,FMath::FloorToInt((At.X+Range-CantonArena::West)/Side));
    const int Y1=FMath::Min(TileRows-1,FMath::FloorToInt((At.Y+Range-CantonArena::North)/Side));
    for(int X=X0;X<=X1;++X)for(int Y=Y0;Y<=Y1;++Y)
    {
        const FVector P=TileOrigin({X,Y,0});
        if(FBox(P,P+FVector(Side)).ComputeSquaredDistanceToPoint(Origin)>Range*Range)continue;
        PendingTerrain.AddUnique({X,Y,-1});
        PendingTerrain.AddUnique({X,Y,0});
    }
}

void ACantonPlaza::ExcavateRaw(FVector At,float Radius)
{
    if(!Magma||Radius<=0||At.Z>Radius+2400||At.Z+Radius<=CantonArena::Lava||
       CantonArena::Margin(At)<-Radius)return;
    for(const auto& V:Voids)
    {
        const double Contained=V.W+(At.Z<-6400?295:30)-Radius;
        if(Contained>=0.&&FVector::DistSquared(FVector(V),At)<=Contained*Contained)return;
    }
    Voids.Emplace(At,Radius);
    // The lamp strips and three layers of each well are separate meshes.
    // Remove the parts above a newly opened footprint, retaining a tunnel roof.
    const double Height=Grade(At);
    const double Footprint=FMath::Square(double(Radius))-FMath::Square(At.Z-Height);
    if(Footprint>0)CutSurfaces(FVector(At.X,At.Y,Height),FMath::Sqrt(Footprint),true);
    auto Low=[&](double P){return FMath::FloorToInt((P-Radius-Step*1.74)/Side);};
    auto High=[&](double P){return FMath::FloorToInt((P+Radius+Step*1.74)/Side);};
    for(int x=FMath::Max(0,Low(At.X-CantonArena::West));x<=FMath::Min(TileColumns-1,High(At.X-CantonArena::West));x++)
    for(int y=FMath::Max(0,Low(At.Y-CantonArena::North));y<=FMath::Min(TileRows-1,High(At.Y-CantonArena::North));y++)
    for(int z=FMath::Max(CantonArena::Lava/Side,Low(At.Z));z<=FMath::Min(Sculpt.IsEmpty()?-1:0,High(At.Z));z++)
    {
        const FIntVector Cell(x,y,z);
        const FVector Corner=TileOrigin(Cell);
        if(FBox(Corner,Corner+FVector(Side)).ComputeSquaredDistanceToPoint(At)>FMath::Square(Radius+Step*1.74))continue;
        PendingTerrain.AddUnique(Cell);
    }
}
// Clip the camera against the excavated volume, even before an asynchronous
// terrain cook finishes. Limit each sweep to the connected free interval.
FVector ACantonPlaza::TunnelEye(const FVector& Pivot,const FVector& Desired) const
{
    const FVector Arm=Desired-Pivot;
    const double Length=Arm.Size();
    if(Length<1.)return Pivot;
    const FVector Dir=Arm/Length;
    double Reach=0.;
    for(int Pass=0;Pass<3;++Pass)
    {
        const double Prev=Reach;
        for(int I=Voids.Num()-1;I>=0;--I)
        {
            const FVector4& Hole=Voids[I];
            const FVector Offset=FVector(Hole)-Pivot;
            const double Radius=Hole.W-2.*Step;
            if(Radius<=0||Offset.SizeSquared()>FMath::Square(Radius+Length))continue;
            const double Along=Offset.Dot(Dir);
            const double D=Radius*Radius-(Offset.SizeSquared()-Along*Along);
            if(D<=0)continue;
            const double Span=FMath::Sqrt(D);
            if(Along-Span<=Reach)Reach=FMath::Max(Reach,Along+Span);
            if(Reach>=Length)return Desired;
        }
        if(Reach<=Prev)break;
    }
    return Pivot+Dir*Reach;
}
bool ACantonPlaza::HasFooting(FVector At) const
{
    // The load-bearing layer is the first cell under the local surveyed grade.
    // A tunnel with an intact roof below this layer does not remove support.
    if(CantonArena::Margin(At)<0)return true;
    At.Z=Grade(At)-Step*.5;
    for(const auto& Cut:Voids)
        if(FVector::DistSquared(At,FVector(Cut))<FMath::Square(Cut.W))return false;
    return true;
}

float ACantonPlaza::Ground(FVector At) const
{
    At.Z=Grade(At);
    return FloorBelow(At);
}

float ACantonPlaza::FloorBelow(FVector At) const
{
    // Follow the connected vertical interval containing the feet. A roof
    // above an underground actor must not pull them back to the street.
    double Height=Grade(At);
    if(CantonArena::Margin(At)<0)return float(Height);
    for(const auto& Cut:Voids)
    {
        const double D=FMath::Square(Cut.W)-FVector::DistSquared2D(At,FVector(Cut));
        if(D>0&&FMath::Square(At.Z-Cut.Z)<=D)
            Height=FMath::Min(Height,Cut.Z-FMath::Sqrt(D));
    }
    for(int Layer=0;Layer<Voids.Num();++Layer)
    {
        double Next=Height;
        for(const auto& Cut:Voids)
        {
            const double D=FMath::Square(Cut.W)-FVector::DistSquared2D(At,FVector(Cut));
            if(D<=0)continue;
            const double Half=FMath::Sqrt(D);
            if(Height<=Cut.Z+Half&&Height>Cut.Z-Half)Next=FMath::Min(Next,Cut.Z-Half);
        }
        if(Next==Height)break;
        Height=Next;
    }
    return float(FMath::Max(double(CantonArena::Lava),Height));
}
bool ACantonPlaza::Fracture(FVector At,float Radius,ELoad Load)
{
    UCantonBreakField::WakeDebris(*this,At,Radius);
    if(Load==ELoad::Impact)HitStreet(At,Radius);
    // Blast against a moving section: use its current compound shape and
    // local contact, never the old position of the standing tower.
    int32 Affected=0;
    if(ReleaseLayer>19+Storeys.Num()&&Radius>1800.f)
    {
        for(auto& Pair:Storeys)
        {
            auto& Group=Pair.Value;
            auto* Body=Group.Body.Get();
            if(!Body||Group.Impacted||!Body->IsSimulatingPhysics())continue;
            FVector Contact;
            const float D=Body->GetClosestPointOnCollision(At,Contact);
            if(D<0||D>Radius)continue;
            ++Affected;
            Group.Impacted=true;
            Group.ImpactPoint=D>0?Contact:At;
            Group.ContactLocal=Body->GetComponentTransform().InverseTransformPosition(Group.ImpactPoint);
            PendingImpacts.AddUnique(Pair.Key);
        }
    }

    const int32 Facades=Blocks?Blocks->Blast(At,Radius):0;
    return CutSurfaces(At,Radius,false)||Facades>0||Affected>0;
}
namespace
{
// M_Lantern derives its lit colour from absolute height. Unpowered steel
// keeps its paint and roughness, with no glowing stripes as it falls.
UMaterialInterface* UnpoweredSteel(AActor* Owner,UMaterialInterface* Original)
{
    auto* Instance=UMaterialInstanceDynamic::Create(Original,Owner);
    Instance->SetScalarParameterValue(TEXT("Radiance"),0.f);
    return Instance;
}
}

int32 ACantonPlaza::CutTower(FVector At,float Radius)
{
    using namespace CantonTower;
    if(ReleaseLayer>0&&ReleaseLayer<=19+Storeys.Num())return 0;
    FCitySurface* TowerParts[19]={};
    for(auto& S:City)if(S.Index<19)TowerParts[S.Index]=&S;
    if(!TowerParts[17]||!TowerParts[6]||!TowerParts[8])return 0;
    TArray<int32> Broken[19];
    auto Sever=[&](int Kind,int Index)
    {
        auto& Member=TowerParts[Kind]->Members[Index];
        if(Member.Severed)return;
        Member.Severed=true;
        Broken[Kind].Add(Index);
    };
    bool Hit=false;
    for(auto* S:TowerParts)
    {
        if(!S||S->Bounds.ComputeSquaredDistanceToPoint(At)>Radius*Radius)continue;
        const auto& V=S->Positions;
        const auto& I=S->Triangles;
        for(int N=0;N<I.Num();N+=3)
        {
            const int Index=S->MemberOf[I[N]];
            if(S->Members[Index].Severed)continue;
            const FVector Closest=FMath::ClosestPointOnTriangleToPoint(At,V[I[N]],V[I[N+1]],V[I[N+2]]);
            if(FVector::DistSquared(Closest,At)>Radius*Radius)continue;
            Hit=true;
            Sever(S->Index,Index);
        }
    }
    if(!Hit)return 0;

    // Actual endpoints in the export: vertical, rising diagonal, horizontal.
    // Walk from the foot rings so that a still-braced neighbour stays put.
    auto OtherEnd=[](int Kind,int I)
    {
        return Node(I/Columns+(Kind!=8),I%Columns+(Kind!=17));
    };
    TArray<TArray<int>> Links;
    Links.SetNum((Lifts+1)*Columns);
    for(int Kind:{17,6,8})
    {
        const auto& M=TowerParts[Kind]->Members;
        for(int I=0;I<M.Num();++I)if(!M[I].Severed)
        {
            const int Other=OtherEnd(Kind,I);
            Links[I].Add(Other);
            Links[Other].Add(I);
        }
    }
    TBitArray<> Rooted(false,Links.Num());
    TArray<int> Frontier;
    for(int I=0;I<Columns;++I){Frontier.Add(I);Rooted[I]=true;}
    for(int I=0;I<Frontier.Num();++I)
    {
        for(int Adj:Links[Frontier[I]])if(!Rooted[Adj])
        {
            Rooted[Adj]=true;
            Frontier.Add(Adj);
        }
    }
    for(int Kind:{17,6,8})for(int I=0;I<TowerParts[Kind]->Members.Num();++I)
        if(!Rooted[I])Sever(Kind,I);
    const auto& Shafts=TowerParts[17]->Members;
    auto Missing=[&](int Index){return !Shafts.IsValidIndex(Index)||Shafts[Index].Severed;};
    for(int Kind:{2,4,5,9,10,15,16,18})
    {
        if(!TowerParts[Kind])continue;
        const auto& List=TowerParts[Kind]->Members;
        for(int I=0;I<List.Num();++I)
        {
            if(List[I].Severed)continue;
            const int Anchor=List[I].Anchor;
            bool Detached=Missing(Anchor)&&Missing(Anchor-Columns);
            if(Kind==4||Kind==5)
                Detached=TowerParts[8]->Members.IsValidIndex(Anchor)&&TowerParts[8]->Members[Anchor].Severed;
            if(Kind==9||Kind==10)Detached=Missing(Anchor);
            if(Detached)Sever(Kind,I);
        }
    }
    for(int I:Broken[17])LostSupports[I/(2*Columns)]|=1u<<(I%Columns);
    int32 Removed=0,Lights=0;
    for(auto* Surface:TowerParts)
    {
        if(!Surface||!Broken[Surface->Index].Num())continue;
        auto& S=*Surface;
        const int Kind=S.Index;
        const auto& V=S.Positions;
        auto Gone=[&](int Index){return S.Members[S.MemberOf[Index]].Severed;};
        auto* Original=S.Original.Get();
        if(Light(Kind))Lights+=Broken[Kind].Num();
        // Remove collision before spawning moving steel. Each severed
        // member dirties exactly one patch, even after base deformation.
        TSet<int32> Dirty;
        for(int32 Id:Broken[Kind])Dirty.Add(S.Members[Id].PatchId);
        for(int32 Key:Dirty)
        {
            auto& Patch=S.Patches.FindChecked(Key);
            if(!Patch.Faces.RemoveAll(Gone))continue;
            Patch.Mesh->bUseAsyncCooking=false;
            UpdatePatch(S,Key);
        }
        if(!Original->IsHidden())
        {
            Original->SetActorHiddenInGame(true);
            for(auto& Pair:S.Patches)Pair.Value.Mesh->SetVisibility(true);
        }
        if(Kind==17)
        {
            auto* Material=UnpoweredSteel(this,Original->GetStaticMeshComponent()->GetMaterial(0));
            // Each freed shaft is the actual tapered 12-sided, closed prism.
            // Keep its full cross-section instead of the old flying face strip.
            FBatch Section;
            auto& I=S.Triangles;
            for(int N=0;N<I.Num();)
            {
                const int Index=S.MemberOf[I[N]];
                const auto& M=S.Members[Index];
                if(!M.Severed){N+=3;continue;}
                const FVector Pivot=M.Center;
                Section=FBatch();
                do
                {
                    const FVector A=V[I[N]]-Pivot,B=V[I[N+1]]-Pivot,C=V[I[N+2]]-Pivot;
                    Section.Face(A,B,C,FVector::CrossProduct(C-A,B-A));
                    N+=3;
                }
                while(N<I.Num()&&S.MemberOf[I[N]]==Index);
                auto* Piece=NewObject<UProceduralMeshComponent>(this);
                Piece->bUseComplexAsSimpleCollision=false;
                Piece->SetCollisionEnabled(ECollisionEnabled::NoCollision);
                Piece->ComponentTags.Add(TEXT("CantonSteel"));
                Piece->RegisterComponent();
                Piece->SetWorldLocation(Pivot);
                Section.Set(Piece,0,Material,false);
                TArray<FVector> Hull;
                for(int J=0;J<M.Count;++J)Hull.Add(V[M.First+J]-Pivot);
                Piece->AddCollisionConvexMesh(Hull);
                Piece->SetCollisionProfileName(TEXT("PhysicsActor"));
                Piece->SetCollisionEnabled(ECollisionEnabled::QueryAndPhysics);
                Piece->SetCollisionResponseToChannel(ECC_Visibility,ECR_Block);
                Piece->SetMassOverrideInKg(NAME_None,14000.f,true);
                Piece->SetSimulatePhysics(true);
                const FVector Away=(Pivot-At).GetSafeNormal();
                Piece->SetPhysicsLinearVelocity(Away*620.+FVector(0,0,165));
                Piece->SetPhysicsAngularVelocityInRadians(FVector::CrossProduct(FVector::UpVector,Away)*1.2);
            }
        }
        Removed+=S.Triangles.RemoveAll(Gone)/3;
        if(Kind==6||Kind==8)for(int Index:Broken[Kind])
        {
            const int Start=S.Members[Index].First;
            FVector A=FVector::ZeroVector,B=FVector::ZeroVector;
            for(int J=0;J<8;J++){A+=V[Start+J];B+=V[Start+8+J];}
            A/=8.;B/=8.;
            const auto Type=Kind==6?ECantonMember::Diagrid:ECantonMember::Hoop;
            const double Length=CantonFracture::Shapes[int(Type)].Size.Z;
            const FQuat Q=FRotationMatrix::MakeFromZX(B-A,V[Start]-A).ToQuat();
            UCantonBreakField::Release(*this,Type,FTransform(Q,(A+B)*.5,FVector(1,1,(B-A).Size()/Length)),At);
        }
    }
    if(Broken[12].Num())OnGlassBreak.Broadcast(At);
    UE_LOG(LogTemp,Display,TEXT("Canton lattice hit %s radius=%.1f shafts=%d diagonals=%d hoops=%d windows=%d lights=%d"),
        *At.ToCompactString(),Radius,Broken[17].Num(),Broken[6].Num(),Broken[8].Num(),Broken[12].Num(),Lights);
    return Removed;
}

bool ACantonPlaza::CutSurfaces(FVector At,float Radius,bool PavementOnly)
{
    const int32 Members=PavementOnly?0:BreakServiceBuildings(At,Radius);
    const int32 Lattice=PavementOnly?0:CutTower(At,Radius);
    int32 Removed=Lattice;
    const bool Tower=Lattice>0;
    for(auto& Surface:City)
    {
        if(Surface.Index<19)continue;
        if(PavementOnly&&!(Surface.Index>=54&&Surface.Index<=71)&&
            !(Surface.Index>=110&&Surface.Index<=112)&&Surface.Index!=120)continue;
        if(!Surface.Original.IsValid()||Surface.Bounds.ComputeSquaredDistanceToPoint(At)>Radius*Radius)continue;
        auto& V=Surface.Positions;
        auto& Tris=Surface.Triangles;
        int Before=Tris.Num();
        FBatch Chips;
        for(int n=Tris.Num()-3;n>=0;n-=3)
        {
            const FVector A=V[Tris[n]],B=V[Tris[n+1]],C=V[Tris[n+2]];
            const bool Direct=FVector::DistSquared(FMath::ClosestPointOnTriangleToPoint(At,A,B,C),At)<Radius*Radius;
            if(Direct)
            {
                const FVector Mid=(A+B+C)/3;
                if(Chips.Id.Num()<1350 && (A-B).SizeSquared()<5000*5000 && (A-C).SizeSquared()<5000*5000 && FVector::DistSquared(Mid,At)>Radius*Radius*.36f)
                    Chips.Face(A,B,C,FVector::CrossProduct(C-A,B-A));
                Tris.RemoveAtSwap(n,3,EAllowShrinking::No);
            }
        }
        if(Before==Tris.Num())continue;
        Removed+=(Before-Tris.Num())/3;
        auto* Old=Surface.Original.Get();
        if(Chips.Id.Num()>6&&FallingBands.Num()<26)
        {
            auto* Piece=NewObject<UProceduralMeshComponent>(this);
            Piece->SetCollisionEnabled(ECollisionEnabled::NoCollision);
            Piece->RegisterComponent();
            Piece->CreateMeshSection(0,Chips.Vert,Chips.Id,Chips.Normal,Chips.UV,{}, {},false);
            Piece->SetMaterial(0,Old->GetStaticMeshComponent()->GetMaterial(0));
            auto& Band=FallingBands.AddDefaulted_GetRef();
            Band.Surface=Piece;Band.Pivot=At;
            Band.Axis=FMath::VRand();
            Band.Drift=(At.GetSafeNormal2D()+FMath::VRand()*.65f)*FMath::FRandRange(290.f,920.f);
            Band.Bottom=FMath::Max(110.f,float(At.Z));
            Band.Speed=FMath::FRandRange(.68f,1.9f);
        }
        if(!Surface.Replacement.IsValid())
        {
            Surface.Replacement=Solid(this);
            Surface.Replacement->bUseAsyncCooking=true;
            Old->SetActorHiddenInGame(true);
            Old->SetActorEnableCollision(false);
        }
        FBatch Batch;
        for(int i=0;i<Tris.Num();i+=3)
        {
            auto A=V[Tris[i]],B=V[Tris[i+1]],C=V[Tris[i+2]];
            Batch.Face(A,B,C,FVector::CrossProduct(C-A,B-A));
        }
        Batch.Set(Surface.Replacement.Get(),0,Old->GetStaticMeshComponent()->GetMaterial(0));
    }
    if(Removed||Members)
    {
        if(Tower&&TowerDrop<=0)SolveSupports();
        if(!PavementOnly)OnBreach.Broadcast(At,Radius,Tower);
        UE_LOG(LogTemp,Display,TEXT("Breach %d faces at %s service members=%d"),Removed,*At.ToCompactString(),Members);
    }
    return Removed>0||Members>0;
}

// Each ring has 24 vertical load paths. A broken column transfers its load
// through the ring to the nearest intact columns. Check capacity and the
// foundation footprint, including a gap that crosses the zero-angle seam.
void ACantonPlaza::SolveSupports()
{
    const auto* Shafts=City.FindByPredicate([](const FCitySurface& S){return S.Index==17;});
    if(!Shafts)return;
    double Carry[24]={};
    TowerStress=0;
    for(int Layer=23;Layer>=0;--Layer)
    {
        double Reactions[24]={};
        uint32 Lost=LostSupports[Layer];
        if(!Layer)
            for(int i=0;i<CantonTower::Columns;++i)
                if(!HasFooting(Shafts->Members[CantonTower::Node(0,i)].Center))
                    Lost|=1u<<i;
        const auto Missing=[Lost](int Index){return (Lost&(1u<<((Index+24)%24)))!=0;};
        FVector Moment=FVector::ZeroVector;
        int Longest=0;
        for(int i=0;i<24;++i)
        {
            const double Load=Carry[i]+1.;
            if(!Missing(i)){Reactions[i]+=Load;continue;}
            int L=1,R=1;
            while(L<24&&Missing(i-L))++L;
            while(R<24&&Missing(i+R))++R;
            Longest=FMath::Max(Longest,L+R-1);
            const int Column=CantonTower::Node(FMath::Min(Layer*2,CantonTower::Lifts-1),i);
            Moment+=Shafts->Members[Column].Center.GetSafeNormal2D()*Load;
            if(L==24)continue;
            Reactions[(i+24-L)%24]+=Load*R/(L+R);
            Reactions[(i+R)%24]+=Load*L/(L+R);
        }
        double Peak=0;
        for(int i=0;i<24;i++)
        {
            Carry[i]=Reactions[i];
            Peak=FMath::Max(Peak,Carry[i]);
        }
        if(!Lost)continue;
        const double Capacity=4.5*(24-Layer);
        const float Utilization=FMath::Max(Peak/Capacity,Longest/12.);
        if(Utilization>TowerStress)
        {
            TowerStress=Utilization;
            FailureAxis=Moment.IsNearlyZero()?FVector::ForwardVector:Moment.GetSafeNormal2D();
            Hinge=Layer*2000.f;
            // The compressive side of the torn ring still carries the upper
            // column. Its surviving shafts define the eccentric bearing.
            FVector Support(0.);
            int Intact=0;
            for(int i=0;i<24;++i)if(!Missing(i))
            {
                const int Shaft=CantonTower::Node(FMath::Min(2*Layer,CantonTower::Lifts-1),i);
                Support+=Shafts->Members[Shaft].Center;
                ++Intact;
            }
            // At terrain level there is no lower storey to act as a
            // second world hinge. The ground already provides the reaction.
            HasBearing=Intact>0&&Hinge>0;
            Bearing=Support/FMath::Max(1,Intact);
            Bearing.Z=Hinge;
        }
    }
}

// Each member stays closed through static damage, detachment and secondary
// fracture. Keep the original query collision until all 19 groups are built.
void ACantonPlaza::ReleaseTower()
{
    if(ReleaseLayer>=19)return;
    const int Released=ReleaseLayer++;
    auto* Entry=City.FindByPredicate([Released](const FCitySurface& X){return X.Index==Released;});
    if(!Entry||!Entry->Original.IsValid()||Entry->Bounds.Max.Z<=Hinge)return;
    auto& S=*Entry;
    auto* Old=S.Original.Get();
    auto* Material=Old->GetStaticMeshComponent()->GetMaterial(0);
    auto* FallingMaterial=(CantonTower::Light(Released)||CantonTower::Skeleton(Released))?
        UnpoweredSteel(this,Material):Material;
    TMap<int,FBatch> Sections;
    const auto& V=S.Positions;
    const auto& I=S.Triangles;
    constexpr double Span=CantonTower::SectionHeight;
    for(int N=0;N<I.Num();)
    {
        const int Id=S.MemberOf[I[N]];
        auto& M=S.Members[Id];
        const int Layer=FMath::FloorToInt((M.Center.Z-Hinge+1.)/Span);
        if(Layer<0){N+=3;continue;}
        M.Severed=true;
        FBatch& Target=Sections.FindOrAdd(Layer);
        do
        {
            const FVector A=V[I[N]],B=V[I[N+1]],C=V[I[N+2]];
            Target.Face(A,B,C,FVector::CrossProduct(C-A,B-A));
            N+=3;
        }
        while(N<I.Num()&&S.MemberOf[I[N]]==Id);
        Target.MemberEnds.Add(Target.Id.Num());
    }
    // Keep the intact query mesh and the lit facade up until replacement
    // collision and depth for all storeys are ready in the same frame.
    for(auto& Pair:Sections)
    {
        if(!Pair.Value.Id.Num())continue;
        // All material sections in a storey ride on one simulated body.
        // Keep vertices relative to the body's pivot so Chaos receives local bounds.
        const int i=Pair.Key;
        const FVector Pivot(0,0,Hinge+(i+.5)*Span);
        auto& Group=Storeys.FindOrAdd(i);
        if(!Group.Body.IsValid())
        {
            auto* Body=NewObject<UProceduralMeshComponent>(this);
            Body->bUseComplexAsSimpleCollision=false;
            Body->SetCastShadow(false);
            Body->SetCollisionEnabled(ECollisionEnabled::NoCollision);
            Body->SetVisibility(false);
            Body->SetGenerateOverlapEvents(false);
            Body->SetCanEverAffectNavigation(false);
            AddInstanceComponent(Body);
            Body->SetWorldLocation(Pivot);
            Group.Body=Body;
        }
        auto* Body=Group.Body.Get();
        for(FVector& Point:Pair.Value.Vert)
        {
            Point-=Pivot;
            Group.Bounds+=Point;
        }
        const int Section=Body->GetNumSections();
        Body->CreateMeshSection(Section,Pair.Value.Vert,Pair.Value.Id,Pair.Value.Normal,Pair.Value.UV,{}, {},false);
        Body->SetMaterial(Section,FallingMaterial);
        Group.MemberEnds.Add(MoveTemp(Pair.Value.MemberEnds));
        Group.SurfaceKinds.Add(Released);
    }
}

namespace
{
// Only the broad contact shapes are grouped. The projectile and sight queries
// trace the surviving, exact triangle sections (SimpleAndComplex).
struct FCantonContactShell
{
    TMap<int,FBox> Boxes;

    void Add(int Kind,const FBox& Member)
    {
        const bool Core=Kind==3;
        const bool Inner=Kind==7||Kind==12;
        const int Sides=Core?8:Inner?12:24;
        const FVector C=Member.GetCenter();
        const int Angle=FMath::RoundToInt(FMath::Atan2(C.Y,C.X)*Sides/UE_TWO_PI);
        const int Key=Kind==1?60:(Core?36:Inner?24:0)+(Angle+Sides)%Sides;
        Boxes.FindOrAdd(Key,FBox(ForceInit))+=Member;
    }

    // Each released piece owns a convex cell in the local frame. A box
    // fitted to a whole sector can otherwise span two newly separated cells
    // and force the solver to expel the neighbouring piece. Intersect the
    // proxy with its site's bisectors. Render and trace triangles stay intact.
    static TArray<FVector> Clip(const FBox& Box,TConstArrayView<FVector> Sites,int Cell)
    {
        struct FSide { FVector N; double D; };
        TArray<FSide,TInlineAllocator<12>> Planes;
        for(int i=0;i<3;++i)
        {
            FVector N(0.);N[i]=1.;
            Planes.Add({N,Box.Max[i]});
            Planes.Add({-N,-Box.Min[i]});
        }
        for(int j=0;j<Sites.Num();++j)if(j!=Cell)
        {
            const FVector N=(Sites[j]-Sites[Cell]).GetSafeNormal();
            if(!N.IsNearlyZero())Planes.Add({N,N.Dot((Sites[j]+Sites[Cell])*.5)});
        }
        TArray<FVector> Points;
        for(int i=0;i<Planes.Num();++i)for(int j=0;j<i;++j)for(int k=0;k<j;++k)
        {
            const auto& A=Planes[i];const auto& B=Planes[j];const auto& C=Planes[k];
            const FVector Cross=B.N^C.N;
            const double Den=A.N.Dot(Cross);
            if(FMath::Abs(Den)<1.e-7)continue;
            const FVector P=(Cross*A.D+(C.N^A.N)*B.D+(A.N^B.N)*C.D)/Den;
            if(Planes.ContainsByPredicate([&](const FSide& S){return S.N.Dot(P)>S.D+.001;}))continue;
            if(!Points.ContainsByPredicate([&](const FVector& V){return P.Equals(V,.01);}))Points.Add(P);
        }
        return Points;
    }

    void Apply(UProceduralMeshComponent* Mesh,const FVector& Pivot,TConstArrayView<FVector> Sites={},int Cell=INDEX_NONE) const
    {
        TArray<TArray<FVector>> Hulls;
        for(const auto& Pair:Boxes)
        {
            if(Cell!=INDEX_NONE)
            {
                auto Cut=Clip(Pair.Value,Sites,Cell);
                if(Cut.Num()<4)continue;
                FVector Center(0.);
                for(const auto& Point:Cut)Center+=Point;
                Center/=double(Cut.Num());
                // Shrink about an interior point, preserving disjoint cells.
                for(auto& Point:Cut)Point=Center-Pivot+(Point-Center)*.86;
                Hulls.Add(MoveTemp(Cut));
                continue;
            }
            const FVector Center=Pair.Value.GetCenter()-Pivot;
            const FVector E=Pair.Value.GetExtent()*.89;
            auto& Hull=Hulls.AddDefaulted_GetRef();
            for(int X:{-1,1})for(int Y:{-1,1})for(int Z:{-1,1})
                Hull.Add(Center+E*FVector(X,Y,Z));
        }
        check(!Hulls.IsEmpty());
        Mesh->ComponentTags.Add(TEXT("CantonSteel"));
        Mesh->ComponentTags.Add(TEXT("CantonSection"));
        Mesh->SetCollisionConvexMeshes(Hulls);
    }
};

FBox MemberBox(const FProcMeshSection& Section,int First,int Stop)
{
    FBox Box(ForceInit);
    for(int I=First;I<Stop;++I)Box+=Section.ProcVertexBuffer[Section.ProcIndexBuffer[I]].Position;
    return Box;
}

void PrepareCantonBody(FStoreyBody& G,bool AsyncCook=true)
{
    auto* Body=G.Body.Get();
    if(!Body||!G.Bounds.IsValid)return;
    FCantonContactShell Shell;
    for(int Slot=0;Slot<G.SurfaceKinds.Num();++Slot)
    {
        const int Kind=G.SurfaceKinds[Slot];
        if(!CantonTower::Physical(Kind))continue;
        auto* Section=Body->GetProcMeshSection(Slot);
        // The SetCollisionConvexMeshes below cooks these triangles once for
        // the entire component, instead of on every CreateMeshSection.
        Section->bEnableCollision=true;
        int First=0;
        for(int Stop:G.MemberEnds[Slot])
        {
            if(Stop>First)Shell.Add(Kind,MemberBox(*Section,First,Stop));
            First=Stop;
        }
    }
    if(Shell.Boxes.IsEmpty())return;
    // A PMC re-creates all of its sections on the render thread on edit.
    // Register only once, and cook the full shell off the game thread.
    if(!Body->IsRegistered())Body->RegisterComponent();
    Body->bUseAsyncCooking=AsyncCook;
    Shell.Apply(Body,FVector::ZeroVector);
    BatchDebrisShadow(Body,&G.Shadow);
    if(G.Shadow.IsValid())G.Shadow->SetCastHiddenShadow(false);
    UE_LOG(LogTemp,Display,TEXT("Canton dynamic shell hulls=%d precise=1"),Shell.Boxes.Num());
}
}

void ACantonPlaza::ActivateStoreys()
{
    for(auto& Surface:City)if(Surface.Index<19)
    {
        auto Released=[&](int Vertex){return Surface.Members[Surface.MemberOf[Vertex]].Severed;};
        Surface.Original->SetActorHiddenInGame(true);
        Surface.Triangles.RemoveAll(Released);
        for(auto It=Surface.Patches.CreateIterator();It;++It)
        {
            auto& Patch=It.Value();
            const int32 Removed=Patch.Faces.RemoveAll(Released);
            if(Patch.Faces.IsEmpty())
            {
                Patch.Mesh->DestroyComponent();
                It.RemoveCurrent();
                continue;
            }
            if(Removed)
            {
                Patch.Mesh->bUseAsyncCooking=false;
                UpdatePatch(Surface,It.Key());
            }
            Patch.Mesh->SetVisibility(true);
            Patch.Mesh->SetCollisionObjectType(ECC_Destructible);
        }
    }
    WreckMaterial=NewObject<UPhysicalMaterial>(this);
    WreckMaterial->Restitution=.025f;
    WreckMaterial->bOverrideRestitutionCombineMode=true;
    WreckMaterial->RestitutionCombineMode=EFrictionCombineMode::Min;
    WreckMaterial->Friction=.78f;
    const FVector Roll=FVector::CrossProduct(FVector::UpVector,FailureAxis);
    const FVector Omega=Roll*.052;
    int Count=0;
    for(auto& Pair:Storeys)
    {
        auto& G=Pair.Value;
        auto* Body=G.Body.Get();
        if(!Body||!G.Bounds.IsValid)continue;
        if(!Body->ComponentHasTag(TEXT("CantonSection")))continue;
        Body->SetCollisionProfileName(TEXT("PhysicsActor"));
        Body->SetCollisionEnabled(ECollisionEnabled::QueryAndPhysics);
        Body->SetCollisionResponseToChannel(ECC_Visibility,ECR_Block);
        Body->bUseAsyncCooking=false;
        Body->SetVisibility(true);
        if(G.Shadow.IsValid())G.Shadow->SetCastHiddenShadow(true);
        else Body->SetCastShadow(true);
        Body->SetPhysMaterialOverride(WreckMaterial);
        Body->SetMaxDepenetrationVelocity(NAME_None,180.f);
        Body->SetLinearDamping(.024f);
        Body->SetAngularDamping(.035f);
        // The bearing accounts for the crushed interface. No duplicate
        // blocker between its two overlapping end caps.
        if(Pair.Key==0&&HasBearing)
        {
            Body->SetCollisionResponseToChannel(ECC_Destructible,ECR_Ignore);
            G.Press=MakeShared<FCantonBasePress>();
            G.Press->Bind(City,Bearing,FailureAxis);
            FCantonContactShell Shell;
            for(int Slot=0;Slot<G.SurfaceKinds.Num();++Slot)
            {
                const int Kind=G.SurfaceKinds[Slot];
                if(!CantonTower::Physical(Kind))continue;
                const auto* Section=Body->GetProcMeshSection(Slot);
                int First=0;
                for(int Stop:G.MemberEnds[Slot])
                {
                    if(Stop>First)Shell.Add(Kind,MemberBox(*Section,First,Stop));
                    First=Stop;
                }
            }
            Shell.Boxes.GenerateValueArray(G.Press->Sectors);
        }
        Body->SetMassOverrideInKg(NAME_None,FMath::Clamp(float(G.Bounds.GetVolume()*1.e-5),8000.f,5000000.f),true);
        Body->SetSimulatePhysics(true);
        const int32 DepthSections=G.Shadow.IsValid()?G.Shadow->GetNumSections():Body->GetNumSections();
        UE_LOG(LogTemp,Display,TEXT("Storey depth group=%d sections=%d shadow=%d"),Pair.Key,Body->GetNumSections(),DepthSections);
        Body->SetNotifyRigidBodyCollision(true);
        Body->OnComponentHit.AddDynamic(this,&ACantonPlaza::HandleStoreyHit);
        // A single angular velocity field leaves zero relative velocity at
        // every shared joint, including the support on the broken ring.
        if(Pair.Key>Crown){Crown=Pair.Key;CrownHeight=Body->GetComponentLocation().Z;}
        G.PreviousVelocity=FVector::CrossProduct(Omega,Body->GetCenterOfMass()-Bearing);
        G.PreviousOmega=Omega;
        Body->SetPhysicsLinearVelocity(G.PreviousVelocity);
        Body->SetPhysicsAngularVelocityInRadians(Omega);
        if(Body->IsSimulatingPhysics())Count++;
    }
    for(auto& Pair:Storeys)
    {
        auto* Lower=Storeys.Find(Pair.Key-1);
        if(!Lower||!Lower->Body.IsValid())continue;
        auto* A=Lower->Body.Get();
        auto* B=Pair.Value.Body.Get();
        auto* Joint=NewObject<UPhysicsConstraintComponent>(this);
        Joint->RegisterComponent();
        // The twist axis is the column, not world X. Both lateral bending
        // directions must be available regardless of the shot's azimuth.
        Joint->SetWorldLocationAndRotation((A->GetComponentLocation()+B->GetComponentLocation())*.5,
            FRotationMatrix::MakeFromXY(FVector::UpVector,FailureAxis).Rotator());
        Joint->SetDisableCollision(true);
        Joint->SetProjectionEnabled(false);
        const float InitialLimit=CantonBending::ElasticLimit(Pair.Key);
        Joint->SetAngularSwing1Limit(ACM_Limited,InitialLimit);
        Joint->SetAngularSwing2Limit(ACM_Limited,InitialLimit);
        Joint->SetAngularTwistLimit(ACM_Locked,0.f);
        // The structural joint stays continuous until an impact actually
        // severs one of its members. SplitStorey releases those two links.
        Joint->SetConstrainedComponents(A,NAME_None,B,NAME_None);
        StoreyLinks.Add(Pair.Key,Joint);
    }
    if(HasBearing&&Storeys.Contains(0))
    {
        auto* BearingJoint=NewObject<UPhysicsConstraintComponent>(this);
        BearingJoint->RegisterComponent();
        BearingJoint->SetWorldLocationAndRotation(Bearing,Roll.Rotation());
        BearingJoint->SetProjectionEnabled(false);
        BearingJoint->SetAngularSwing1Limit(ACM_Locked,0.f);
        BearingJoint->SetAngularSwing2Limit(ACM_Locked,0.f);
        BearingJoint->SetAngularTwistLimit(ACM_Free,0.f);
        BearingJoint->SetConstrainedComponents(Storeys.FindChecked(0).Body.Get(),NAME_None,nullptr,NAME_None);
        StoreyLinks.Add(0,BearingJoint);
        UE_LOG(LogTemp,Display,TEXT("Bearing pivot=%s direction=%s spin=%.3f"),*Bearing.ToString(),*FailureAxis.ToString(),Omega.Size());
    }
    UE_LOG(LogTemp,Display,TEXT("Canton structural release at %.1f Chaos=%d groups=%d"),Hinge,Count,Storeys.Num());
}

void ACantonPlaza::HandleStoreyHit(UPrimitiveComponent* Body,AActor* Other,UPrimitiveComponent* OtherComp,FVector Impulse,const FHitResult& Hit)
{
    if(!OtherComp)return;
    if(Body->ComponentHasTag(TEXT("CantonVehicle"))||Body->ComponentHasTag(TEXT("CantonFallen"))||Body->ComponentHasTag(TEXT("CantonTree"))||Body->ComponentHasTag(TEXT("CantonLamp")))
    {
        CantonStreetContact(StreetFurniture.Get(),Body,OtherComp,Impulse,Hit);
        return;
    }
    const bool Impact=Impulse.Size()>=Body->GetMass()*390.;
    const auto* Foot=Storeys.Find(0);
    // A failed foundation already touching the ground has zero run-up.
    // Evaluate its supported weight instead of requiring a high-speed hit.
    // Only the failed foot on a real upward support may crush in compression.
    const bool Foundation=Hinge==0&&TowerStress>=1.f&&Foot&&Foot->Body.Get()==Body&&
        !OtherComp->IsSimulatingPhysics()&&Hit.ImpactNormal.Z>.5&&
        FMath::Abs(Hit.ImpactPoint.Z-Ground(Hit.ImpactPoint))<550.;
    const double WeightImpulse=Body->GetMass()*FMath::Abs(GetWorld()->GetGravityZ())*GetWorld()->GetDeltaSeconds();
    // When a tilted lower ring slides down the remaining support its impact
    // may be distributed over multiple edges. A ground reaction over three
    // times its weight can buckle the ring even at a low closing speed.
    const bool LoadedEdge=Hinge>0&&Foot&&Foot->Body.Get()==Body&&!StoreyLinks.Contains(0)&&
        !OtherComp->IsSimulatingPhysics()&&Hit.ImpactNormal.Z>.85&&FMath::Abs(Body->GetUpVector().Z)<.32&&
        FMath::Abs(Hit.ImpactPoint.Z-Ground(Hit.ImpactPoint))<220.&&FMath::Abs(Impulse.Z)>3.*WeightImpulse;
    const bool Crush=(Foundation&&FMath::Abs(Impulse.Z)>WeightImpulse*1.5)||LoadedEdge;
    static const bool CheckContacts=FParse::Param(FCommandLine::Get(),TEXT("CompareTake"));
    if(CheckContacts&&Foot&&!Foot->Impacted&&Foot->Body.Get()==Body&&Impulse.Size()>Body->GetMass()*35.)
    {
        const FVector Last=Foot->PreviousVelocity+FVector::CrossProduct(Foot->PreviousOmega,Hit.ImpactPoint-Body->GetCenterOfMass());
        const FVector Relative=OtherComp->IsSimulatingPhysics()?OtherComp->GetPhysicsLinearVelocityAtPoint(Hit.ImpactPoint):OtherComp->GetComponentVelocity();
        UE_LOG(LogTemp,Display,TEXT("Foot contact t=%.3f at=%s surface=%s dynamic=%d change=%.1f approach=%.1f n=%.2f"),TowerDrop,
            *Hit.ImpactPoint.ToCompactString(),*OtherComp->GetName(),OtherComp->IsSimulatingPhysics(),Impulse.Size()/Body->GetMass(),
            (Relative-Last).Dot(Hit.ImpactNormal),Hit.ImpactNormal.Z);
    }
    if(!Impact&&!Crush)return;
    if(Body->ComponentHasTag(TEXT("CantonRubble")))
    {
        // The slab cracking cue belongs to the first hard landing. Chaos may
        // keep reporting load impulses while the same fragment is pinned.
        if(Impact&&!OtherComp->ComponentHasTag(TEXT("CantonRubble"))&&
            Body->ComponentTags.RemoveSingle(FName(TEXT("CantonFirstLanding")))>0)
        {
            static const bool TraceSfx=FParse::Param(FCommandLine::Get(),TEXT("ResonanceTrace"));
            if(TraceSfx)UE_LOG(LogTemp,Display,TEXT("Rubble landing body=%s"),*Body->GetName());
            OnRubbleImpact.Broadcast(Hit.ImpactPoint);
        }
        // Plastic contact is dissipative. Remove the rebound component in
        // the struck body's frame without cancelling sliding or gravity.
        const FVector N=Hit.ImpactNormal.GetSafeNormal();
        const FVector V=Body->GetPhysicsLinearVelocity();
        const FVector Reference=OtherComp->IsSimulatingPhysics()?OtherComp->GetPhysicsLinearVelocity():FVector::ZeroVector;
        if(OtherComp->ComponentHasTag(TEXT("CantonBuilding"))&&Blocks)
            Blocks->Hit(OtherComp,Hit.ImpactPoint,N,V-N*(Impulse.Size()/FMath::Max(double(Body->GetMass()),1.)),Impulse.Size(),-1);
        const double Rebound=FMath::Min(V.Dot(N),(V-Reference).Dot(N));
        if(Rebound>0.)Body->SetPhysicsLinearVelocity(V-N*(Rebound*.85));
        Body->SetPhysicsAngularVelocityInRadians(Body->GetPhysicsAngularVelocityInRadians()*.58);
        return;
    }
    // A chipped column or an adjacent storey cannot act as a second
    // demolition charge. Require a closing impact against the environment.
    if(OtherComp->ComponentHasTag(TEXT("CantonSection"))||
       OtherComp->ComponentHasTag(TEXT("CantonSteel")))return;
    for(auto& Pair:Storeys)
    {
        auto& G=Pair.Value;
        if(G.Body.Get()!=Body||G.Impacted)continue;
        const FVector Previous=G.PreviousVelocity+FVector::CrossProduct(G.PreviousOmega,Hit.ImpactPoint-Body->GetCenterOfMass());
        const FVector OtherSpeed=OtherComp->IsSimulatingPhysics()?OtherComp->GetPhysicsLinearVelocityAtPoint(Hit.ImpactPoint):OtherComp->GetComponentVelocity();
        const double Closing=FVector::DotProduct(OtherSpeed-Previous,Hit.ImpactNormal);
        if(!Crush&&Closing<390.)return;
        if(LoadedEdge&&Closing<60.)return;
        if(LoadedEdge&&Closing<390.)UE_LOG(LogTemp,Display,TEXT("Ring compression reaction=%.1f weightImpulse=%.1f speed=%.1f up=%.3f normal=%.3f t=%.3f"),
            FMath::Abs(Impulse.Z),WeightImpulse,Closing,Body->GetUpVector().Z,Hit.ImpactNormal.Z,TowerDrop);
        if(Foundation&&Crush)UE_LOG(LogTemp,Display,TEXT("Foundation crushing reaction=%.1f weightImpulse=%.1f contact=%s"),
            FMath::Abs(Impulse.Z),WeightImpulse,*OtherComp->GetName());
        G.Impacted=true;
        G.ClosingSpeed=FMath::Max(0.,Closing);
        G.ImpactPoint=Hit.ImpactPoint;
        G.ContactNormal=Hit.ImpactNormal.GetSafeNormal();
        const bool Block=OtherComp->ComponentHasTag(TEXT("CantonBuilding"));
        G.GroundImpact=!Block&&FMath::Abs(Hit.ImpactPoint.Z-Ground(Hit.ImpactPoint))<220.;
        const FString SurfaceName=Block?OtherComp->ComponentTags[1].ToString():OtherComp->GetName();
        if(Block&&Blocks)Blocks->Hit(OtherComp,Hit.ImpactPoint,G.ContactNormal,Previous,Impulse.Size(),Pair.Key);
        const ECantonImpact Type=Block?ECantonImpact::Concrete:(Foundation?ECantonImpact::Steel:ECantonImpact::Ground);
        UCantonCollapseFX::Impact(*this,Hit.ImpactPoint,G.ContactNormal,Previous,Impulse.Size(),Type);
        OnDebrisHit.Broadcast(Hit.ImpactPoint);
        UE_LOG(LogTemp,Display,TEXT("Chaos group=%d impact=%s impulse=%.1f closing=%.1f other=%s ground=%d t=%.3f"),Pair.Key,*Hit.ImpactPoint.ToCompactString(),Impulse.Size(),Closing,*SurfaceName,G.GroundImpact,TowerDrop);
        G.ContactLocal=Body->GetComponentTransform().InverseTransformPosition(Hit.ImpactPoint);
        PendingImpacts.Add(Pair.Key);
        break;
    }
}

// Repartition the already cut geometry in the moving frame. The first site
// follows the actual impact. Other sites spread over the remaining surface.
void ACantonPlaza::SplitStorey(int32 Index)
{
    auto& Group=Storeys.FindChecked(Index);
    auto* Body=Group.Body.Get();
    if(!Body||!Body->IsSimulatingPhysics())return;
    const FVector Hit=Group.ContactLocal;
    const FVector Span=Group.Bounds.GetExtent();
    constexpr int Count=5;
    FVector Site[Count]={Hit};
    const double Azimuth=FMath::Atan2(Hit.Y,Hit.X);
    for(int i=1;i<Count;++i)
    {
        const double Angle=Azimuth+i*2.*PI/Count;
        Site[i]=Group.Bounds.GetCenter()+Span*FVector(.68*FMath::Cos(Angle),.68*FMath::Sin(Angle),(i%2?.49:-.43));
    }
    const CantonBending::FCrush Crush(Group,*Body);
    for(FVector& Point:Site)Point=Crush.Apply(Point);
    double PeakSet=0.,SumSqSet=0.;
    int32 Moved=0,Vertices=0;
    struct FChunk
    {
        FBox Bounds=FBox(ForceInit);
        TMap<int32,FBatch> Materials;
        FCantonContactShell Shell;
        int32 Faces=0;
    };
    FChunk Pieces[Count];
    int32 Total=0;
    for(int32 Material=0;Material<Body->GetNumSections();++Material)
    {
        const auto* Section=Body->GetProcMeshSection(Material);
        if(!Section)continue;
        TArray<FVector> V;
        V.Reserve(Section->ProcVertexBuffer.Num());
        for(const auto& Vertex:Section->ProcVertexBuffer)
        {
            const FVector Point=Crush.Apply(Vertex.Position);
            V.Add(Point);
            const double Sq=FVector::DistSquared(Point,Vertex.Position);
            SumSqSet+=Sq;
            PeakSet=FMath::Max(PeakSet,Sq);
            if(Sq>1.)++Moved;
            ++Vertices;
        }
        const auto& I=Section->ProcIndexBuffer;
        int First=0;
        for(int Stop:Group.MemberEnds[Material])
        {
            if(Stop<=First)continue;
            FBox Box(ForceInit);
            for(int N=First;N<Stop;++N)Box+=V[I[N]];
            const FVector Mid=Box.GetCenter();
            int32 Best=0;
            double D=FVector::DistSquared(Mid,Site[0]);
            for(int32 j=1;j<Count;++j)
            {
                const double Next=FVector::DistSquared(Mid,Site[j]);
                if(Next<D){Best=j;D=Next;}
            }
            auto& Piece=Pieces[Best];
            if(CantonTower::Physical(Group.SurfaceKinds[Material]))Piece.Shell.Add(Group.SurfaceKinds[Material],Box);
            auto& Batch=Piece.Materials.FindOrAdd(Material);
            for(int N=First;N<Stop;N+=3)
            {
                const FVector A=V[I[N]],B=V[I[N+1]],C=V[I[N+2]];
                Batch.Face(A,B,C,FVector::CrossProduct(C-A,B-A));
                Piece.Bounds+=A;Piece.Bounds+=B;Piece.Bounds+=C;
                ++Piece.Faces;
                ++Total;
            }
            First=Stop;
        }
    }
    // A site can receive only lights. Keep these with a physical neighbour.
    for(auto& Piece:Pieces)if(Piece.Faces&&Piece.Shell.Boxes.IsEmpty())
    {
        FChunk* Near=nullptr;
        double MinD=MAX_dbl;
        for(auto& Other:Pieces)if(!Other.Shell.Boxes.IsEmpty())
        {
            const double D=Other.Bounds.ComputeSquaredDistanceToPoint(Piece.Bounds.GetCenter());
            if(D<MinD){Near=&Other;MinD=D;}
        }
        if(!Near)return;
        for(auto& Pair:Piece.Materials)
        {
            auto& To=Near->Materials.FindOrAdd(Pair.Key);
            auto& From=Pair.Value;
            for(int I:From.Id)To.Id.Add(To.Vert.Num()+I);
            To.Vert.Append(From.Vert);
            To.Normal.Append(From.Normal);
            To.UV.Append(From.UV);
        }
        Near->Bounds+=Piece.Bounds;
        Near->Faces+=Piece.Faces;
        Piece.Faces=0;
    }
    int32 Active=0;
    for(const auto& Piece:Pieces)if(Piece.Faces>0)++Active;
    if(Active<2)return;
    Group.SplitStarted=TowerDrop;
    for(int32 Link:{Index,Index+1})
    {
        auto Joint=StoreyLinks.FindRef(Link);
        if(Joint.IsValid())Joint->BreakConstraint();
        StoreyLinks.Remove(Link);
    }
    Body->SetNotifyRigidBodyCollision(false);
    // Keep the colliding parent live until the entire child set has cooked.
    // Do not switch the body setup of a simulating fragment.
    int32 Kept=0,DrawSections=0,ShadowSections=0;
    for(auto& Piece:Pieces)
    {
        if(!Piece.Faces)continue;
        const FVector Pivot=Piece.Bounds.GetCenter();
        auto& Part=Group.Fragments.AddDefaulted_GetRef();
        Part.Pivot=Pivot;
        Part.MassFraction=double(Piece.Faces)/Total;
        auto* Chunk=NewObject<UProceduralMeshComponent>(this);
        Chunk->SetCollisionEnabled(ECollisionEnabled::NoCollision);
        Chunk->bUseComplexAsSimpleCollision=false;
        Part.Body=Chunk;
        Chunk->SetVisibility(false);
        Chunk->SetGenerateOverlapEvents(false);
        Chunk->SetCanEverAffectNavigation(false);
        Chunk->SetCastShadow(false);
        int32 Slot=0;
        TArray<int32> SolidSlots;
        for(auto& Pair:Piece.Materials)
        {
            auto& Batch=Pair.Value;
            for(FVector& Point:Batch.Vert)Point-=Pivot;
            Chunk->CreateMeshSection(Slot,Batch.Vert,Batch.Id,Batch.Normal,Batch.UV,{}, {},false);
            if(CantonTower::Physical(Group.SurfaceKinds[Pair.Key]))SolidSlots.Add(Slot);
            Chunk->SetMaterial(Slot++,Body->GetMaterial(Pair.Key));
            Kept+=Batch.Id.Num()/3;
        }
        for(int SolidSlot:SolidSlots)Chunk->GetProcMeshSection(SolidSlot)->bEnableCollision=true;
        Chunk->RegisterComponent();
        Chunk->bUseAsyncCooking=true;
        Piece.Shell.Apply(Chunk,Pivot,MakeArrayView(Site),int(&Piece-Pieces));
        DrawSections+=Slot;
        ShadowSections+=BatchDebrisShadow(Chunk,&Part.Shadow);
        if(Part.Shadow.IsValid())Part.Shadow->SetCastHiddenShadow(false);
    }
    UE_LOG(LogTemp,Display,TEXT("Debris depth group=%d sections=%d shadow=%d"),Index,DrawSections,ShadowSections);
    UE_LOG(LogTemp,Display,TEXT("Steel plastic band=%d t=%.3f closing=%.1f peakCm=%.2f rmsCm=%.2f moved=%d/%d faces=%d/%d"),
        Index,TowerDrop,Group.ClosingSpeed,FMath::Sqrt(PeakSet),FMath::Sqrt(SumSqSet/FMath::Max(Vertices,1)),Moved,Vertices,Kept,Total);
    ensureAlways(Kept==Total);
}

void ACantonPlaza::PublishFragments(int32 Index)
{
    auto& Group=Storeys.FindChecked(Index);
    auto* Body=Group.Body.Get();
    if(!Body||Group.Fragments.IsEmpty())return;
    for(auto& Part:Group.Fragments)
    {
        auto* Chunk=Part.Body.Get();
        if(!Chunk||!Chunk->GetBodySetup()->AggGeom.ConvexElems.Num())
        {
            if(TowerDrop-Group.SplitStarted>1.f&&Chunk)
            {
                UE_LOG(LogTemp,Warning,TEXT("Retrying incomplete fragment cook for band %d"),Index);
                Chunk->bUseAsyncCooking=false;
                // Retain the original convexes and re-cook precisely once.
                const FProcMeshSection Section=*Chunk->GetProcMeshSection(0);
                Chunk->SetProcMeshSection(0,Section);
            }
            return;
        }
    }
    const FTransform World=Body->GetComponentTransform();
    const double Mass=Body->GetMass();
    const FVector COM=Body->GetCenterOfMass(),Velocity=Body->GetPhysicsLinearVelocity();
    const FVector Spin=Body->GetPhysicsAngularVelocityInRadians()*(Group.ContactNormal.IsNearlyZero()?1.:.44);
    int32 Simulated=0,Kept=0,Total=0;
    for(int i=0;i<Body->GetNumSections();++i)Total+=Body->GetProcMeshSection(i)->ProcIndexBuffer.Num()/3;
    Body->SetSimulatePhysics(false);
    Body->SetCollisionEnabled(ECollisionEnabled::NoCollision);
    Body->SetVisibility(false);
    if(auto* Depth=Group.Shadow.Get())Depth->DestroyComponent();
    Group.Shadow.Reset();
    for(auto& Part:Group.Fragments)
    {
        auto* Chunk=Part.Body.Get();
        Chunk->bUseAsyncCooking=false;
        Chunk->SetWorldLocationAndRotation(World.TransformPosition(Part.Pivot),World.GetRotation());
        Chunk->SetVisibility(true);
        if(Part.Shadow.IsValid())Part.Shadow->SetCastHiddenShadow(true);
        else Chunk->SetCastShadow(true);
        Chunk->SetCollisionProfileName(TEXT("PhysicsActor"));
        Chunk->SetCollisionEnabled(ECollisionEnabled::QueryAndPhysics);
        Chunk->SetCollisionResponseToChannel(ECC_Visibility,ECR_Block);
        Chunk->SetMassOverrideInKg(NAME_None,float(Mass*Part.MassFraction),true);
        Chunk->SetPhysMaterialOverride(WreckMaterial);
        Chunk->SetMaxDepenetrationVelocity(NAME_None,180.f);
        Chunk->SetLinearDamping(.14f);
        Chunk->SetAngularDamping(.85f);
        Chunk->ComponentTags.Add(TEXT("CantonRubble"));
        Chunk->ComponentTags.Add(TEXT("CantonFirstLanding"));
        Chunk->SetSimulatePhysics(true);
        Chunk->SetUseCCD(true);
        Chunk->SetNotifyRigidBodyCollision(true);
        Chunk->OnComponentHit.AddDynamic(this,&ACantonPlaza::HandleStoreyHit);
        const FVector Lever=Chunk->GetCenterOfMass()-COM;
        FVector V=Velocity+FVector::CrossProduct(Spin,Lever);
        // Plastic deformation absorbs normal rebound, not tangential motion.
        V-=Group.ContactNormal*.89*FMath::Max(0.,FVector::DotProduct(V,Group.ContactNormal));
        Chunk->SetPhysicsLinearVelocity(V);
        Chunk->SetPhysicsAngularVelocityInRadians(Spin);
        for(int i=0;i<Chunk->GetNumSections();++i)Kept+=Chunk->GetProcMeshSection(i)->ProcIndexBuffer.Num()/3;
        if(Chunk->IsSimulatingPhysics())++Simulated;
    }
    const int32 Active=Group.Fragments.Num();
    Body->DestroyComponent();
    Group.Body.Reset();
    // Transfer load to facades once, at the actual contact. Publishing the
    // new bodies must never synthesize a second weapon blast on that block.
    const float Radius=float(FMath::Clamp(640.+Group.ClosingSpeed*.22,720.,2100.));
    if(Group.GroundImpact)Excavate(Group.ImpactPoint,Radius*.72f);
    CutSurfaces(Group.ImpactPoint,Radius,false);
    UE_LOG(LogTemp,Display,TEXT("Secondary fracture group=%d pieces=%d faces=%d/%d pass=%d"),Index,Simulated,Kept,Total,Simulated==Active&&Kept==Total);
}

void ACantonPlaza::Skyline(FVector& Eye,FVector& Look,float& Fov) const
{
    // Follow the measured drop of the uppermost rigid body. The widening
    // footprint moves the aim point; a spectator never drives the solver.
    const double P=FMath::SmoothStep(0.,1.,CrownDrop);
    const double Reach=.47*(60000.-Hinge)*FMath::Sqrt(CrownDrop*(2.-CrownDrop));
    Look=FailureAxis*Reach+FVector(0,0,26100.-20100.*CrownDrop);
    Eye=Look+FMath::Lerp(FVector(-53500,-30000,-8100),FVector(-26500,-33800,29000),P);
    Fov=float(58.-14.*P);
    // Keep a full view through contact. Inspect the first loaded facade
    // after the initial dust front has cleared, including subsequent slips.
    if(Blocks&&Blocks->FirstImpact.IsSet())
    {
        const double Zoom=FMath::SmoothStep(18.3,22.5,double(TowerDrop));
        const FVector Center=Blocks->FirstImpact.GetValue()-FVector(0,0,1200.);
        Look=FMath::Lerp(Look,Center,Zoom);
        Eye=FMath::Lerp(Eye,Center+FVector(-8700.,-11200.,11600.),Zoom);
        Fov=FMath::Lerp(Fov,38.f,float(Zoom));
    }
}

void ACantonPlaza::TrackCollapse()
{
    if(auto* Top=Storeys.Find(Crown);Top&&Top->Body.IsValid()&&CrownHeight>Hinge)
        CrownDrop=FMath::Clamp(1.-(Top->Body->GetComponentLocation().Z-Hinge)/(CrownHeight-Hinge),CrownDrop,1.);
    static const bool LogMotion=FParse::Param(FCommandLine::Get(),TEXT("CompareTake"));
    const bool Sample=LogMotion&&FMath::Fmod(TowerDrop,.25f)<GetWorld()->GetDeltaSeconds();
    CantonBending::UpdateJoints(Storeys,StoreyLinks,GetWorld()->GetDeltaSeconds(),FMath::Abs(GetWorld()->GetGravityZ()),TowerDrop,Sample);
    if(auto* Base=Storeys.Find(0);Base&&Base->Press&&Base->Body.IsValid())
    {
        auto& Press=*Base->Press;
        auto* Foot=Base->Body.Get();
        if(TowerDrop>=Press.Next||Base->Impacted)
        {
            Press.Next=TowerDrop+.12f;
            if(Press.Advance(Foot->GetComponentTransform(),Base->Impacted))
            {
                for(auto& S:City)if(S.Index<19)
                    for(int32 Key:Press.Compress(S))
                    {
                        const auto& Patch=S.Patches.FindChecked(Key);
                        auto* Mesh=Patch.Mesh.Get();
                        const auto& Indices=Patch.Faces;
                        const auto* Section=Mesh->GetProcMeshSection(0);
                        if(!Section||Section->ProcVertexBuffer.Num()!=Indices.Num())
                        {
                            UpdatePatch(S,Key);
                            continue;
                        }
                        // Fixed topology: update the existing render vertices
                        // and triangle collision together without a recook.
                        TArray<FVector> V,N;
                        V.Reserve(Indices.Num());N.Reserve(Indices.Num());
                        for(int I:Indices)V.Add(S.Positions[I]);
                        for(int I=0;I<V.Num();I+=3)
                        {
                            const FVector Normal=FVector::CrossProduct(V[I+2]-V[I],V[I+1]-V[I]).GetSafeNormal();
                            N.Add(Normal);N.Add(Normal);N.Add(Normal);
                        }
                        Mesh->UpdateMeshSection(0,V,N,{}, {}, {});
                    }
            }
            const bool Clear=!StoreyLinks.Contains(0)&&!Press.Touching;
            if(Clear)Foot->SetCollisionResponseToChannel(ECC_Destructible,ECR_Block);
            if(Clear||Base->Impacted)
            {
                // When the parent breaks before clearing the support, let
                // the normal PhysicsActor profiles of its children take over.
                int32 Pressed=0;
                for(const auto& Cell:Press.Cells)if(Cell.Scale<1.)++Pressed;
                UE_LOG(LogTemp,Display,TEXT("Bearing crush t=%.3f pressed=%d/%d back=%d maxCm=%.2f clear=%d handoff=%d"),
                    TowerDrop,Pressed,Press.Cells.Num(),Press.Preserved,Press.MaxDrop,Clear,Base->Impacted);
                Base->Press.Reset();
            }
        }
    }
    if(Sample)
    {
        double Height=-DBL_MAX,Speed=0,Up=0;
        int32 Count=0;
        for(const auto& Entry:Storeys)for(const auto& Part:Entry.Value.Fragments)
        {
            const auto* Mesh=Part.Body.Get();
            if(!Mesh||!Mesh->IsSimulatingPhysics())continue;
            Height=FMath::Max(Height,Mesh->GetCenterOfMass().Z);
            const FVector Motion=Mesh->GetPhysicsLinearVelocity();
            Speed=FMath::Max(Speed,Motion.Size());
            Up=FMath::Max(Up,Motion.Z);
            ++Count;
        }
        if(Count)UE_LOG(LogTemp,Display,TEXT("Landing t=%.3f count=%d maxCOM=%.1f speed=%.1f rise=%.1f"),TowerDrop,Count,Height,Speed,Up);
    }
    // Lose the compressed bearing once the projected centre of the first
    // band leaves the available footprint. Subsequent descent is ballistic.
    if(auto Joint=StoreyLinks.FindRef(0);Joint.IsValid())
    {
        auto& Foot=Storeys.FindChecked(0);
        const FVector Up=Foot.Body->GetUpVector();
        const FVector Extent=Foot.Bounds.GetExtent();
        const double Width=FMath::Max(200.,FMath::Abs(FailureAxis.X)*Extent.X+FMath::Abs(FailureAxis.Y)*Extent.Y);
        if(Up.Z<=0||Up.Size2D()*CantonTower::SectionHeight*.5>Width*Up.Z)
        {
            Joint->BreakConstraint();
            StoreyLinks.Remove(0);
            UE_LOG(LogTemp,Display,TEXT("Bearing yielded t=%.2f angle=%.2f"),TowerDrop,FMath::RadiansToDegrees(FMath::Acos(Up.Z)));
        }
    }
    for(auto& Pair:Storeys)
    {
        auto& G=Pair.Value;
        auto* Body=G.Body.Get();
        if(!Body||G.Impacted||!Body->IsSimulatingPhysics())continue;
        G.PreviousVelocity=Body->GetPhysicsLinearVelocity();
        G.PreviousOmega=Body->GetPhysicsAngularVelocityInRadians();
        if(Sample)
        {
            const FVector C=Body->GetCenterOfMass();
            UE_LOG(LogTemp,Display,TEXT("Fall t=%.3f band=%d offset=%.1f z=%.1f angle=%.2f vz=%.1f"),TowerDrop,Pair.Key,C.Size2D(),C.Z,
                FMath::RadiansToDegrees(FMath::Acos(Body->GetUpVector().Z)),G.PreviousVelocity.Z);
        }
    }
}

void ACantonPlaza::SettleTower(float Dt)
{
    if(TowerStress>=1.f&&ReleaseLayer<19)
    {
        if(!ReleaseLayer){OnCollapse.Broadcast();TowerDrop=.001f;}
        const double Start=FPlatformTime::Seconds();
        do{ReleaseTower();}while(ReleaseLayer<19&&FPlatformTime::Seconds()-Start<.005);
    }
    else if(ReleaseLayer>=19&&ReleaseLayer<19+Storeys.Num())
    {
        int Next=ReleaseLayer-19;
        for(auto& Pair:Storeys)if(Next--==0)
        {
            PrepareCantonBody(Pair.Value);
            break;
        }
        ++ReleaseLayer;
    }
    else if(ReleaseLayer>=19&&ReleaseLayer==19+Storeys.Num())
    {
        // FinishPhysicsAsyncCook swaps in the fully cooked setup on the
        // game thread. Do not recreate the physics state mid-flight.
        bool Waiting=false;
        for(auto& Pair:Storeys)
        {
            auto* Body=Pair.Value.Body.Get();
            if(!Body||!Body->GetBodySetup()->AggGeom.ConvexElems.Num())Waiting=true;
        }
        if(Waiting)
        {
            CookWait+=Dt;
            if(CookWait<1.f)return;
            for(auto& Pair:Storeys)
            {
                auto* Body=Pair.Value.Body.Get();
                if(!Body||Body->GetBodySetup()->AggGeom.ConvexElems.Num())continue;
                UE_LOG(LogTemp,Warning,TEXT("Retrying incomplete tower cook for band %d"),Pair.Key);
                Body->bUseAsyncCooking=false;
                PrepareCantonBody(Pair.Value,false);
            }
        }
        ActivateStoreys();
        ++ReleaseLayer;
    }
    if(ReleaseLayer>19+Storeys.Num()){TowerDrop+=Dt;TrackCollapse();}
    if(!PendingImpacts.IsEmpty())
    {
        const int32 Index=PendingImpacts.Pop();
        SplitStorey(Index);
    }
    if(TowerDrop>0)
    {
        for(auto& Pair:Storeys)if(!Pair.Value.Fragments.IsEmpty()&&Pair.Value.Body.IsValid())PublishFragments(Pair.Key);
    }
    for(int j=FallingBands.Num()-1;j>=0;j--)
    {
        auto& B=FallingBands[j];
        auto* M=B.Surface.Get();
        if(!M){FallingBands.RemoveAtSwap(j);continue;}
        B.Age+=Dt;
        const float T=B.Age-B.Delay;
        if(T<0)continue;
        const float Distance=B.Bottom+800;
        const float Duration=FMath::Sqrt(Distance/490.f)+.05f;
        const float Time=FMath::Min(T,Duration);
        const FQuat BandRotation(B.Axis,FMath::Min(1.35f,Time*B.Speed));
        FVector Offset=B.Pivot+B.Drift*Time-FVector(0,0,FMath::Min(Distance,Time*Time*490));
        M->SetWorldLocationAndRotation(Offset-BandRotation.RotateVector(B.Pivot),BandRotation);
        if(T>=Duration)
        {
            M->DestroyComponent();
            FallingBands.RemoveAtSwap(j);
        }
    }
}
