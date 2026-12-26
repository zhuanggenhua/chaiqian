#include "CantonBattle.h"
#include "StreetContact.h"
#include "Components/BoxComponent.h"
#include "Components/InstancedStaticMeshComponent.h"
#include "Engine/StaticMesh.h"
#include "Engine/StaticMeshActor.h"
#include "Engine/World.h"
#include "EngineUtils.h"
#include "Materials/MaterialInstanceDynamic.h"
#include "ProceduralMeshComponent.h"
#include "Serialization/MemoryReader.h"

#include "CantonSoilSweep.h"
#include "StreetTraffic.inl"

namespace CantonStreet
{
    enum ESection : uint8 { Root, Shaft, Head };
    using FBatchMesh=UInstancedStaticMeshComponent;

    // The first row on the south Landscape is visible through every breach
    // in the street. Reuse the six street species in place of the distant
    // crown proxies. These are outside the playable field (south of Y=380m)
    // and retain the original survey actors' non-colliding behaviour.
    static void PlantSouthVerge(UWorld* World,FBatchMesh* (&Trees)[6][3])
    {
        int32 Rows=0,Mature=0,Young=0;
        const FCollisionObjectQueryParams Terrain(ECC_WorldStatic);
        for(TActorIterator<AStaticMeshActor> It(World);It;++It)
        {
            const FTransform Row=It->GetActorTransform();
            const FVector Origin=Row.GetLocation();
            if(FMath::Abs(Origin.X)>13000.||Origin.Y<40500.||Origin.Y>44500.||It->IsHidden())continue;
            // Tools/Pearl/districts.py exports SM_PR_Grove<count>_<variant>
            // in groups of up to seven, with ten metres between local roots.
            int32 Count=0;
            for(const FName& Tag:It->Tags)
            {
                FString Key=Tag.ToString();
                if(Key.RemoveFromStart(TEXT("SM_PR_Grove"))&&Key.Len()==3&&Key[1]=='_'&&Key[0]>='1'&&Key[0]<='7')
                    Count=Key[0]-'0';
            }
            if(!Count)continue;
            FRandomStream Stream(FMath::RoundToInt(Origin.X+13.*Origin.Y));
            TArray<FVector,TInlineAllocator<7>> Roots;
            auto Seat=[&](FVector& P)
            {
                // Fit each tree to the actual ramp from the gameplay grid
                // to the landscaped roadside. The old merged row was flat.
                FHitResult Hit;
                if(P.Y<38800.||!World->LineTraceSingleByObjectType(Hit,P+FVector(0,0,450.),
                    P-FVector(0,0,850.),Terrain)||Hit.ImpactNormal.Z<.88||Hit.ImpactPoint.Z>15.)return false;
                P.Z=Hit.ImpactPoint.Z-3.;
                return true;
            };
            for(int32 I=0;I<Count;++I)
            {
                FVector P=Row.TransformPosition(FVector(I*1000.,Stream.FRandRange(-88.f,88.f),0.));
                if(!Seat(P))break;
                Roots.Add(P);
            }
            if(Roots.Num()!=Count)
            {
                UE_LOG(LogTemp,Warning,TEXT("Street landscape missing terrain under %s at %s"),
                    *It->GetName(),*Origin.ToString());
                continue;
            }
            auto Plant=[&](const FVector& P,double Size)
            {
                const int32 Species=Stream.RandRange(0,5);
                const FTransform T(FRotator(0.,Stream.FRand()*360.,0.),P,FVector(Size));
                for(FBatchMesh* Part:Trees[Species])Part->AddInstance(T,true);
            };
            for(const FVector& Root:Roots)
            {
                Plant(Root,Stream.FRandRange(.90f,1.21f));
                ++Mature;
                // Leave gaps between staggered pockets of young trees on the
                // open grass. Stay on the verge, away from the outer road.
                if(Stream.FRand()>.34f)continue;
                const FVector Center=Root-Row.GetUnitAxis(EAxis::Y)*Stream.FRandRange(1200.f,3450.f);
                for(double Side:{-1.,1.})
                {
                    FVector P=Center+Row.GetUnitAxis(EAxis::X)*(Side*240.);
                    P.Y+=Stream.FRandRange(-150.f,150.f);
                    if(!Seat(P))continue;
                    Plant(P,Stream.FRandRange(.4f,.75f));
                    ++Young;
                }
            }
            It->SetActorHiddenInGame(true);
            ++Rows;
        }
        UE_LOG(LogTemp,Display,TEXT("Street landscape rows=%d mature=%d young=%d"),Rows,Mature,Young);
    }

    struct FPart
    {
        FBatchMesh* Batch;
        int32 Id;
        FTransform World;
        ESection Zone;
    };
    struct FSite
    {
        FVector Base;
        double Scale=1, Height=0;
        bool Lamp=false, Broken=false, Loose=false, FootingLost=false;
        UBoxComponent* Post=nullptr;
        TArray<FPart> Parts;
        void Add(FBatchMesh* Batch,ESection Zone,const FTransform& World)
        {
            Parts.Add({Batch,Batch->AddInstance(World,true),World,Zone});
        }
    };
    struct FShard
    {
        UBoxComponent* Body;
        FVector Start,Previous;
        bool Lamp;
        double MaxTravel=0, Drop=0;
    };
}

struct FCantonStreetFurniture
{
    ACantonPlaza& City;
    CantonStreet::FTraffic Traffic;
    TArray<CantonStreet::FSite> Sites;
    TArray<CantonStreet::FShard> Free;
    TMap<UPrimitiveComponent*,int32> Standing;
    TMap<int32,FVector> Knock;
    int32 Contacts=0,Blast=0,Failed=0,Impacts=0,TreeCount=0;
    UMaterialInterface* Dark=nullptr;
    UMaterialInterface* StopLens=nullptr;
    explicit FCantonStreetFurniture(ACantonPlaza& InCity):City(InCity){}

    // Keep world transforms of the intact instances until a hit transfers
    // them to a physical body. Indices remain stable across successive hits.
    void Release(CantonStreet::FSite& S,CantonStreet::ESection First,CantonStreet::ESection Last,
        const FVector& Speed,const FVector& Omega)
    {
        using namespace CantonStreet;
        FBox B(ForceInit);
        for(auto& P:S.Parts)
            if(P.Id!=INDEX_NONE&&First<=P.Zone&&P.Zone<=Last)
                B+=P.Batch->GetStaticMesh()->GetBoundingBox().TransformBy(P.World);
        if(!B.IsValid)return;
        auto* Body=NewObject<UBoxComponent>(&City);
        const FVector Full=B.GetExtent();
        const bool Top=First==Head;
        // Air between leaves isn't solid. Use the core of the fork, not the
        // full bounding box of the canopy, so branches overlap on landing.
        const double Width=(S.Lamp?12.:Top?99.:39.)*S.Scale;
        const double Half=FMath::Max(6.,Full.Z*(Top&&!S.Lamp?.69:Last==Head&&!S.Lamp?.87:.995));
        const FVector Centre=Top?B.GetCenter():FVector(S.Base.X,S.Base.Y,B.Min.Z+Half);
        Body->InitBoxExtent(FVector(Top&&S.Lamp?Full.X:Width,Top&&S.Lamp?Full.Y:Width,Half));
        Body->SetWorldLocation(Centre);
        Body->SetMobility(EComponentMobility::Movable);
        Body->SetCollisionProfileName(TEXT("PhysicsActor"));
        Body->SetCollisionEnabled(ECollisionEnabled::QueryAndPhysics);
        Body->SetCollisionResponseToChannel(ECC_Visibility,ECR_Block);
        Body->ComponentTags.Add(TEXT("CantonFallen"));
        Body->SetUseCCD(true);
        Body->SetNotifyRigidBodyCollision(true);
        Body->RegisterComponent();
        for(auto& P:S.Parts)
        {
            if(P.Id==INDEX_NONE||P.Zone<First||P.Zone>Last)continue;
            auto* Visual=NewObject<UStaticMeshComponent>(&City);
            Visual->SetMobility(EComponentMobility::Movable);
            Visual->SetStaticMesh(P.Batch->GetStaticMesh());
            Visual->SetCollisionEnabled(ECollisionEnabled::NoCollision);
            Visual->SetupAttachment(Body);
            Visual->SetRelativeTransform(P.World.GetRelativeTransform(Body->GetComponentTransform()));
            if(S.Lamp)
            {
                auto* Material=P.Batch->GetMaterial(0);
                Visual->SetMaterial(0,P.Zone==Head||Material==StopLens?Dark:Material);
            }
            Visual->RegisterComponent();
            P.Batch->UpdateInstanceTransform(P.Id,FTransform(FQuat::Identity,S.Base,FVector::ZeroVector),true,true,true);
            P.Id=INDEX_NONE;
        }
        const double Weight=S.Lamp?(Top?18.:Last==Root?90.:108.):(Top?354.:Last==Root?190.:Last==Head?875.:410.);
        Body->SetMassOverrideInKg(NAME_None,float(Weight*S.Scale*S.Scale*S.Scale),true);
        Body->SetAngularDamping(Top?.96f:.52f);
        Body->SetLinearDamping(S.Lamp?(Top?.54f:.20f):Last==Head?.31f:.12f);
        Body->SetSimulatePhysics(true);
        Body->SetPhysicsLinearVelocity(Speed);
        Body->SetPhysicsAngularVelocityInRadians(Omega);
        Free.Add({Body,Centre,Centre,S.Lamp});
    }

    void Break(int32 Index,FVector Velocity,bool Collapse,bool Split)
    {
        using namespace CantonStreet;
        auto& S=Sites[Index];
        if(S.Loose||(S.Broken&&!Collapse))return;
        const bool Uproot=S.FootingLost||Collapse;
        const auto Start=Uproot?Root:Shaft;
        const FVector Side=Velocity.GetSafeNormal2D();
        const FVector Axis=FVector::CrossProduct(FVector::UpVector,Side);
        const FVector Spin=Axis*(Collapse?.56:FMath::Clamp(Velocity.Size()*.0021,.85,6.4));
        if(S.Broken)Release(S,Root,Root,Velocity,Spin);
        else if(Split)
        {
            Release(S,Start,Shaft,Velocity*.77,Spin);
            Release(S,Head,Head,Velocity*1.28+FVector(0,0,225),Spin*1.48+FVector(0,0,1.8));
        }
        else Release(S,Start,Head,Velocity,Spin);
        S.Broken=true;
        S.Loose=Uproot;
        if(S.Loose)
        {
            Standing.Remove(S.Post);
            S.Post->SetCollisionEnabled(ECollisionEnabled::NoCollision);
        }
        else
        {
            const double Half=(S.Lamp?25.:36.)*S.Scale;
            S.Post->SetBoxExtent(FVector(21.,21.,Half));
            S.Post->SetWorldLocation(S.Base+FVector(0,0,Half));
        }
        UE_LOG(LogTemp,Display,TEXT("Street break id=%d kind=%s base=%s cause=%s velocity=%.0f split=%d root=%d"),
            Index,S.Lamp?TEXT("lamp"):TEXT("tree"),*S.Base.ToCompactString(),
            Collapse?TEXT("support"):TEXT("impact"),Velocity.Size(),Split,Uproot);
    }
};

void CantonStreetContact(FCantonStreetFurniture* Street,UPrimitiveComponent* Body,UPrimitiveComponent* Other,
    FVector Impulse,const FHitResult& Hit)
{
    if(!Street||!Other)return;
    if(Body->ComponentHasTag(TEXT("CantonVehicle")))
    {
        for(auto& Car:Street->Traffic.Cars)if(Car.Body==Body)
        {
            Car.HitSpeed=FMath::Max(Car.HitSpeed,Impulse.Size()/FMath::Max(1.f,Body->GetMass()));
            break;
        }
        return;
    }
    if(Body->ComponentHasTag(TEXT("CantonFallen")))
    {
        if(Impulse.Size()>Body->GetMass()*165.)++Street->Contacts;
        return;
    }
    if(const int32* Id=Street->Standing.Find(Body))
    {
        // Defer detachment until the end of the physics step. Lever arm
        // matters when falling masonry or a loose trunk strikes a post.
        const auto& S=Street->Sites[*Id];
        const double Lever=FMath::Clamp((Hit.ImpactPoint.Z-S.Base.Z)/S.Height,.15,1.);
        if(Impulse.Size()*Lever>(S.Lamp?23000.:51000.))
            Street->Knock.Add(*Id,(S.Base-Other->Bounds.Origin).GetSafeNormal2D()*680.+FVector(0,0,95.));
    }
}

void ACantonPlaza::HitStreet(FVector At,float Radius)
{
    if(!StreetFurniture||Radius<=0)return;
    auto& Town=*StreetFurniture;
    Town.Traffic.Pressure(*this,At,Radius);
    // Re-accelerate previously detached pieces before creating new ones.
    for(auto& Piece:Town.Free)
    {
        const FVector D=Piece.Body->GetComponentLocation()-At;
        const double Power=1.-D.Size()/(Radius*1.32);
        if(Power>0.)Piece.Body->AddImpulse((D.GetSafeNormal()+FVector(0,0,.45))*Power*1600.,NAME_None,true);
    }
    for(int32 I=0;I<Town.Sites.Num();++I)
    {
        auto& S=Town.Sites[I];
        if(S.Broken)continue;
        const FVector Near=S.Base+FVector(0,0,FMath::Clamp(At.Z-S.Base.Z,0.,S.Height));
        const FVector Delta=Near-At;
        const double Reach=Radius*(S.Lamp?1.23:1.37);
        if(Delta.SizeSquared()>Reach*Reach)continue;
        if(SoilBlocks(At+FVector(0,0,12.),Near+FVector(0,0,28.)))continue;
        const double Energy=1.-Delta.Size()/Reach;
        if(Energy<.115*S.Scale)continue;
        FVector Out=Delta.GetSafeNormal2D();
        if(Out.IsNearlyZero())Out=FVector::ForwardVector;
        const double Speed=(330.+Energy*1940.)*(S.Lamp?.94:1.)/S.Scale;
        const double Up=FMath::Clamp(.46+Delta.GetSafeNormal().Z*.56,.09,.92);
        Town.Break(I,(Out+FVector(0,0,Up))*Speed,false,Energy>.46);
        ++Town.Blast;
    }
}

void ACantonPlaza::CheckStreetSupport(FVector At,float Radius)
{
    if(!StreetFurniture)return;
    for(auto& S:StreetFurniture->Sites)
    {
        if(S.Loose||FVector::DistSquared2D(At,S.Base)>FMath::Square(Radius+425.))continue;
        const double Span=(S.Lamp?36.:86.)*S.Scale;
        int32 Anchored=0;
        for(FVector Offset:{FVector::ZeroVector,FVector::ForwardVector,-FVector::ForwardVector,FVector::RightVector,-FVector::RightVector})
        {
            const FVector Point=S.Base+Span*Offset;
            Anchored+=HasFooting(Point)&&Ground(Point)>S.Base.Z-48.;
        }
        S.FootingLost=Anchored<3;
    }
}

void ACantonPlaza::StepStreetFurniture(float Dt)
{
    if(!StreetFurniture)return;
    auto& Town=*StreetFurniture;
    Town.Traffic.Step(*this);
    for(auto& P:Town.Knock)
    {
        if(Town.Sites[P.Key].Broken)continue;
        Town.Break(P.Key,P.Value,false,false);
        ++Town.Impacts;
    }
    Town.Knock.Reset();
    for(int32 I=0;I<Town.Sites.Num();++I)
    {
        auto& S=Town.Sites[I];
        if(!S.FootingLost||S.Loose)continue;
        const FVector X(135,0,0),Y(0,135,0);
        FVector Down(Ground(S.Base-X)-Ground(S.Base+X),Ground(S.Base-Y)-Ground(S.Base+Y),0);
        if(!Down.Normalize())Down=FVector(FMath::Cos(I*2.4),FMath::Sin(I*2.4),0.);
        Town.Break(I,Down*22.,true,false);
        ++Town.Failed;
    }
    if(auto* Match=GetWorld()->GetGameState<ACantonState>())
    for(auto* Mech:{static_cast<AMechPawn*>(Match->Pilot.Get()),Match->Rival.Get()})
    {
        if(!Mech)continue;
        auto& Frame=Mech->Frame();
        if(Frame.Movement<.01&&Frame.Momentum.IsNearlyZero())continue;
        for(const FName Name:{FName("FootL"),FName("FootR")})
        {
            auto* Part=Frame.Parts.Find(Name);
            if(!Part||!Part->Mesh.IsValid())continue;
            auto& Shoe=*Part->Mesh.Get();
            const FBox Box=Shoe.GetStaticMesh()->GetBoundingBox();
            const FTransform& T=Shoe.GetComponentTransform();
            for(auto& Car:Town.Traffic.Cars)
            {
                const FVector Pos=Car.Body->GetComponentLocation();
                if(Car.bCrushed||!Box.ExpandBy(55.).IsInside(T.InverseTransformPosition(Pos)))continue;
                Car.Dent(Pos,1.);
                Car.Body->AddImpulse((Pos-Frame.Base).GetSafeNormal2D()*370.,NAME_None,true);
            }
            for(int32 I=0;I<Town.Sites.Num();++I)
            {
                const auto& S=Town.Sites[I];
                if(S.Broken||FVector::DistSquared2D(S.Base,Shoe.Bounds.Origin)>FMath::Square(1550.))continue;
                const FVector A=T.InverseTransformPosition(S.Base),B=T.InverseTransformPosition(S.Base+FVector(0,0,S.Height));
                if(!FMath::LineBoxIntersection(Box,A,B,B-A))continue;
                Town.Break(I,(S.Base-Frame.Base).GetSafeNormal2D()*626.+FVector(0,0,120.),false,false);
                ++Town.Impacts;
            }
        }
    }
    for(auto& Piece:Town.Free)
    {
        if(!Piece.Body->OnComponentHit.IsBound())Piece.Body->OnComponentHit.AddDynamic(this,&ACantonPlaza::HandleStoreyHit);
        CantonStreet::SweepBody(*this,*Piece.Body,Piece.Previous,Town.Traffic.SoilContacts);
        const FVector Delta=Piece.Body->GetComponentLocation()-Piece.Start;
        Piece.MaxTravel=FMath::Max(Piece.MaxTravel,Delta.Size());
        Piece.Drop=FMath::Max(Piece.Drop,-Delta.Z);
    }
}

bool ACantonPlaza::StreetForegroundBlocked(const FVector& Eye,const FVector& Look) const
{
    if(!StreetFurniture)return false;
    // Poles have thin gameplay colliders. Keep the lens and the near field
    // clear of the actual overhanging luminaire and canopy as well.
    const FVector NearEnd=Eye+(Look-Eye)*.48;
    const double Low=FMath::Min(Eye.Z,NearEnd.Z),High=FMath::Max(Eye.Z,NearEnd.Z);
    for(const auto& Site:StreetFurniture->Sites)
    {
        if(Site.Broken||Site.Loose||Site.Base.Z>High+160.||Site.Base.Z+Site.Height<Low-220.)continue;
        if(FMath::Abs(Site.Base.X-Eye.X)>FMath::Abs(NearEnd.X-Eye.X)+700.)continue;
        const double Radius=Site.Lamp?150.:350.;
        const FVector Extent(Radius,Radius,Site.Height*.5+150.);
        FVector Centre=Site.Base+FVector(0,0,Site.Height*.5);
        if(Site.Lamp)
        {
            Centre.Y+=Site.Base.Y>32800.?-135.:135.;
        }
        const FVector Span=Extent+FVector(0.,Site.Lamp?145.:0.,0.);
        const FBox Box(Centre-Span,Centre+Span);
        if(Box.IsInside(Eye)||FMath::LineBoxIntersection(Box,Eye,NearEnd,NearEnd-Eye))return true;
    }
    return false;
}

void ACantonPlaza::StreetReport() const
{
    if(!StreetFurniture)return;
    auto& Town=*StreetFurniture;
    double Tree=0,Lamp=0,Fall=0,TravelCm=0;
    int Dents=0,Crushed=0;
    double WorstBurial=0.;
    FVector Farthest=FVector::ZeroVector;
    for(const auto& Car:Town.Traffic.Cars)
    {
        Dents+=Car.bDented;Crushed+=Car.bCrushed;
        WorstBurial=FMath::Max(WorstBurial,Car.DeepestBurial);
        if(Car.MaxTravel>TravelCm){TravelCm=Car.MaxTravel;Farthest=Car.Body->GetComponentLocation();}
    }
    UE_LOG(LogTemp,Display,TEXT("Traffic report dents=%d crushed=%d travelCm=%.1f sweeps=%d buriedCm=%.2f end=%s"),Dents,Crushed,TravelCm,Town.Traffic.SoilContacts,WorstBurial,*Farthest.ToString());
    int32 Wood=0,Steel=0;
    for(auto& Piece:Town.Free)
    {
        auto& Travel=Piece.Lamp?Lamp:Tree;
        Travel=FMath::Max(Travel,Piece.MaxTravel);
        Fall=FMath::Max(Fall,Piece.Drop);
        if(Piece.Lamp)++Steel;
        else ++Wood;
    }
    UE_LOG(LogTemp,Display,TEXT("Street physics blast=%d support=%d collision=%d treeBodies=%d lampBodies=%d treeCm=%.1f lampCm=%.1f dropCm=%.1f contacts=%d"),
        Town.Blast,Town.Failed,Town.Impacts,Wood,Steel,Tree,Lamp,Fall,Town.Contacts);
}

void ACantonPlaza::SetupStreetFurniture()
{
    using namespace CantonStreet;
    TArray<uint8> Bytes;
    if(!FFileHelper::LoadFileToArray(Bytes,*(FPaths::ProjectContentDir()/TEXT("Fabrication/AvenueKeep.bin"))))return;
    FMemoryReader R(Bytes);
    int32 Lamps=0,Groups=0;
    R<<Lamps;
    if(Lamps!=144)return;
    TArray<FVector4f> Survey;
    Survey.SetNum(Lamps);
    R.Serialize(Survey.GetData(),16*Lamps);
    R<<Groups;
    if(Groups!=14)return;

    // Resolve complete replacements before retiring any of the old actors.
    TMap<FName,AStaticMeshActor*> Map;
    for(TActorIterator<AStaticMeshActor> It(GetWorld());It;++It)
        for(auto Name:It->Tags)Map.Add(Name,*It);
    TArray<AStaticMeshActor*> Retire;
    for(FName Name:{FName("SM_GZ072"),FName("SM_GZ095"),FName("SM_GZ114"),FName("SM_PR_Legacy125"),FName("SM_PR_Legacy126"),FName("SM_PR_Legacy145")})
    {
        if(!Map.Contains(Name)){UE_LOG(LogTemp,Error,TEXT("Missing tree actor %s"),*Name.ToString());return;}
        Retire.Add(Map[Name]);
    }
    for(int32 I=0;I<Groups;++I)
    {
        ANSICHAR Tag[33]={};
        R.Serialize(Tag,32);
        FName Name(ANSI_TO_TCHAR(Tag));
        int32 Count=0;
        R<<Count;
        if(!Map.Contains(Name)||Count<0||Count>120000||R.TotalSize()-R.Tell()<36LL*Count)
        { UE_LOG(LogTemp,Error,TEXT("Street survey mismatch: %s"),*Name.ToString());return; }
        auto* Old=Map[Name];
        Retire.Add(Old);
        if(!Count)continue;
        TArray<FVector> V,N;
        TArray<int32> Faces;
        V.Reserve(3*Count);N.Reserve(3*Count);Faces.Reserve(3*Count);
        for(int32 J=0;J<Count;++J)
        {
            FVector3f Points[3];
            R.Serialize(Points,36);
            const FVector Normal=FVector::CrossProduct(FVector(Points[2]-Points[0]),FVector(Points[1]-Points[0])).GetSafeNormal();
            for(auto& P:Points){Faces.Add(V.Add(FVector(P)));N.Add(Normal);}
        }
        auto* Keep=NewObject<UProceduralMeshComponent>(this);
        Keep->SetCollisionEnabled(ECollisionEnabled::NoCollision);
        Keep->RegisterComponent();
        Keep->CreateMeshSection(0,V,Faces,N,{}, {}, {},false);
        Keep->SetMaterial(0,Old->GetStaticMeshComponent()->GetMaterial(0));
    }
    if(!R.AtEnd())return;
    auto Batch=[&](UStaticMesh* Mesh,UMaterialInterface* Material=nullptr)
    {
        auto* Pool=NewObject<FBatchMesh>(this);
        Pool->SetMobility(EComponentMobility::Movable);
        Pool->SetStaticMesh(Mesh);
        if(Material)Pool->SetMaterial(0,Material);
        Pool->SetCollisionEnabled(ECollisionEnabled::NoCollision);
        Pool->SetCanEverAffectNavigation(false);
        Pool->RegisterComponent();
        return Pool;
    };
    FBatchMesh* Trees[6][3];
    for(int32 I=0;I<6;++I)for(int32 J=0;J<3;++J)
    {
        const TCHAR* Part=J==0?TEXT("Stump"):J==1?TEXT("Stem"):TEXT("Crown");
        const auto Key=FString::Printf(TEXT("SM_GZTree_%d_%s"),I,Part);
        const auto Path=TEXT("/Game/Pearl/StreetTrees/")+Key+TEXT(".")+Key;
        auto* Asset=LoadObject<UStaticMesh>(nullptr,*Path);
        if(!Asset){UE_LOG(LogTemp,Error,TEXT("Missing %s"),*Path);return;}
        Trees[I][J]=Batch(Asset);
    }
    auto* Round=LoadObject<UStaticMesh>(nullptr,TEXT("/Engine/BasicShapes/Cylinder.Cylinder"));
    auto* Box=LoadObject<UStaticMesh>(nullptr,TEXT("/Engine/BasicShapes/Cube.Cube"));
    auto* Master=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/Finish/Materials/M_Street.M_Street"));
    if(!Master||!Round||!Box)return;
    StreetFurniture=MakeShared<FCantonStreetFurniture>(*this);
    auto& Town=*StreetFurniture;
    Town.Traffic.Place(*this);
    for(auto& Car:Town.Traffic.Cars)
        Car.Body->OnComponentHit.AddDynamic(this,&ACantonPlaza::HandleStoreyHit);
    for(auto* Old:Retire)
    {
        Old->SetActorHiddenInGame(true);
        Old->SetActorEnableCollision(false);
    }
    auto Metal=[&](FLinearColor Tint,float Glow)
    {
        auto* Mat=UMaterialInstanceDynamic::Create(Master,this);
        Mat->SetVectorParameterValue(TEXT("Albedo"),Tint);
        Mat->SetScalarParameterValue(TEXT("Metallic"),Glow>0?.05f:.73f);
        Mat->SetScalarParameterValue(TEXT("Roughness"),.39f);
        Mat->SetScalarParameterValue(TEXT("Radiance"),Glow);
        Mat->SetVectorParameterValue(TEXT("LightColor"),FLinearColor(1.f,.79f,.54f));
        return Mat;
    };
    Town.Dark=Metal(FLinearColor(.074f,.086f,.094f),0);
    auto* Steel=Metal(FLinearColor(.31f,.345f,.36f),0);
    auto* Diffuser=Metal(FLinearColor(.65f,.63f,.59f),0.f);
    auto* Foot=Batch(Round,Town.Dark);
    auto* Pole=Batch(Round,Steel);
    auto* Housing=Batch(Box,Town.Dark);
    auto* LED=Batch(Box,Diffuser);
    // Attach signs and signals to the same shafts as the streetlights.
    // Batches survive until the post is hit, then transfer with the pole.
    auto* Wayfinding=Batch(Box,Metal(FLinearColor(.006f,.097f,.106f),0.f));
    Town.StopLens=Metal(FLinearColor(.36f,.009f,.003f),4.8f);
    CastChecked<UMaterialInstanceDynamic>(Town.StopLens)->SetVectorParameterValue(
        TEXT("LightColor"),FLinearColor(1.f,.032f,.008f));
    auto* Red=Batch(Round,Town.StopLens);
    auto AddPost=[&](FSite& S)
    {
        auto* Post=NewObject<UBoxComponent>(this);
        S.Post=Post;
        const double Half=S.Height*(S.Lamp?.49:.30);
        const double W=S.Scale*(S.Lamp?11.:22.);
        Post->InitBoxExtent(FVector(W,W,Half));
        Post->SetWorldLocation(S.Base+FVector(0,0,Half));
        Post->SetCollisionProfileName(TEXT("BlockAllDynamic"));
        Post->SetCollisionEnabled(ECollisionEnabled::QueryAndPhysics);
        Post->SetCollisionResponseToChannel(ECC_Visibility,ECR_Block);
        Post->SetNotifyRigidBodyCollision(true);
        Post->ComponentTags.Add(S.Lamp?TEXT("CantonLamp"):TEXT("CantonTree"));
        Post->OnComponentHit.AddDynamic(this,&ACantonPlaza::HandleStoreyHit);
        Post->RegisterComponent();
        Town.Standing.Add(Post,Town.Sites.Num()-1);
    };
    FRandomStream Rand(4729);
    auto Tree=[&](double X,double Y,double Scale)
    {
        auto& S=Town.Sites.AddDefaulted_GetRef();
        S.Base=FVector(X,Y,0.);
        S.Base.Z=Grade(S.Base);
        S.Scale=Scale;
        const int32 Species=Rand.RandRange(0,5);
        const FTransform T(FRotator(0,Rand.FRand()*360,0),S.Base,FVector(Scale));
        S.Height=Trees[Species][Head]->GetStaticMesh()->GetBoundingBox().Max.Z*Scale;
        for(int32 I=0;I<3;++I)S.Add(Trees[Species][I],ESection(I),T);
        AddPost(S);
        ++Town.TreeCount;
    };
    const double Grove[][3]={
#include "StreetSurvey.inl"
    };
    for(const auto& P:Grove)Tree(P[0],P[1],P[2]*.79);
    auto Lamp=[&](double X,double Y,double H,bool Avenue)
    {
        auto& S=Town.Sites.AddDefaulted_GetRef();
        S.Base=FVector(X,Y,0.);
        S.Base.Z=Grade(S.Base);
        S.Lamp=true;
        S.Scale=FMath::Clamp(H/960.,.68,1.1);
        S.Height=H;
        const double K=S.Scale;
        const double Sign=Y>32800.?-1.:1.;
        auto Part=[&](FBatchMesh* Mesh,ESection Zone,double Offset,double Z,FVector Cm,double Roll=0.)
        {
            S.Add(Mesh,Zone,FTransform(FRotator(0.,0.,Roll*Sign),S.Base+FVector(0,Offset*Sign,Z),Cm*.01));
        };
        Part(Foot,Root,0,6*K,FVector(59,59,12)*K);
        Part(Foot,Root,0,28*K,FVector(35,35,46)*K);
        Part(Pole,Shaft,0,82*K,FVector(24,24,66)*K);
        Part(Pole,Shaft,0,.5*(H+98*K),FVector(16*K,16*K,H-126*K));
        Part(Foot,Shaft,0,119*K,FVector(28,28,16)*K);
        Part(Foot,Shaft,0,H-28*K,FVector(24,24,38)*K);
        if(Avenue)
        {
            Part(Pole,Shaft,91*K,H-29*K,FVector(11,11,191)*K,81);
            Part(Pole,Shaft,53*K,H-70*K,FVector(7,7,135)*K,52);
            Part(Housing,Head,213*K,H-12*K,FVector(53,129,20)*K);
            Part(LED,Head,214*K,H-23*K,FVector(45,111,6)*K);
            const double Crossing=X<-2800.?-6400.:X<3300.?800.:5800.;
            if(FMath::Abs(X-Crossing)<1200.)
            {
                // Direction plates carry a reversible arrow towards the
                // nearest marked crossing, visible from each pavement.
                const double ArrowDir=X<Crossing?1.:-1.;
                const double Mount=S.Base.Y+14.*Sign;
                auto Plate=[&](FBatchMesh* Pool,double U,double Z,double Offset,FVector Size,double Pitch=0.)
                {
                    S.Add(Pool,Shaft,FTransform(FRotator(Pitch,0.,0.),
                        FVector(X+U*ArrowDir,Mount+Offset*Sign,S.Base.Z+Z),Size*.01));
                };
                Plate(LED,0.,411.,0.,FVector(225,10,72));
                Plate(Wayfinding,0.,411.,5.,FVector(219,4,66));
                Plate(LED,-6.,411.,9.,FVector(144,5,9));
                for(int Edge:{-1,1})Plate(LED,53.,411.+Edge*10.,9.,FVector(40,5,9),-Edge*ArrowDir*31.);
                // Signal heads sit over the inner lane. A broken pole loses
                // the powered lens along with both lamp diffusers.
                Part(Housing,Shaft,149.,708.,FVector(15,304,15));
                Part(Pole,Shaft,81.,748.,FVector(9,9,182),65.);
                Part(Housing,Shaft,281.,626.,FVector(35,56,152));
                for(int LampIndex=0;LampIndex<3;++LampIndex)
                {
                    const double Z=674.-LampIndex*48.;
                    S.Add(LampIndex==0?Red:Foot,Shaft,FTransform(FRotator(90.,0.,0.),
                        S.Base+FVector(20.*Sign,281.*Sign,Z),FVector(.35,.35,.08)));
                }
            }
        }
        else
        {
            Part(LED,Head,0,H-64*K,FVector(23,23,110)*K);
            Part(Housing,Head,0,H-5*K,FVector(32,32,10)*K);
        }
        AddPost(S);
    };
    for(const auto& P:Survey)Lamp(P.X,P.Y,P.W,false);
    for(int32 Side:{-1,1})
    {
        for(int32 X:{-87,-77,-69,-59,-49,-39,-29,-19,-9,1,14,24,34,44,53,63,73,83})
            Tree(100.*X,32800.+Side*2130.,Rand.FRandRange(.83f,1.02f));
        for(int32 X:{-82,-54,-34,-14,19,39,68,88})
            Lamp(X*100.,32800.+Side*1780.,1020.,true);
    }
    PlantSouthVerge(GetWorld(),Trees);
    UE_LOG(LogTemp,Display,TEXT("Street planted trees=%d lamps=%d survey=%d restored=%d"),
        Town.TreeCount,Town.Sites.Num()-Town.TreeCount,Lamps,Groups);
}
