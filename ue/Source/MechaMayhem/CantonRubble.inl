// Lightweight members never consume a Chaos body or a draw per object.
// Live debris shares one moving mesh per material. Sleeping pieces are
// batched by district so they cull independently and need no integration.
struct FCantonRubble
{
    enum EFinish : int32 { Stone, Metal, Glass, Asphalt, FinishCount };
    // Rigid asphalt sections use a local CCW contour, independent of the
    // triangles needed to draw their caps. Remnants can grow extra corners.
    using FRing=TArray<FVector,TInlineAllocator<8>>;
    struct FPrism
    {
        FRing Corner;
        FVector UVOrigin=FVector::ZeroVector;
        double Area=0.;
    };
    struct FShapeCounts
    {
        int32 Tri=0,Quad=0,Pent=0,Hex=0,SevenPlus=0,MaxSides=0;
        void Add(int32 Sides)
        {
            MaxSides=FMath::Max(MaxSides,Sides);
            if(Sides==3)++Tri;
            else if(Sides==4)++Quad;
            else if(Sides==5)++Pent;
            else if(Sides==6)++Hex;
            else ++SevenPlus;
        }
    };
    struct FSectionArea
    {
        FVector Center=FVector::ZeroVector;
        double Area=0.;
        explicit FSectionArea(const FRing& V)
        {
            // A triangle fan is used only for integration. Its internal
            // diagonals are neither cracks nor collision boundaries.
            for(int I=2;I<V.Num();++I)
            {
                const double A=(V[I-1]-V[0]).Cross(V[I]-V[0]).Z*.5;
                Area+=A;
                Center+=(V[0]+V[I-1]+V[I])*A;
            }
            if(Area>0.)Center/=3.*Area;
        }
    };
    // Split a convex CCW polygon by a half plane; both children share
    // exactly the same intersection points. Null Outside is a pure clip.
    static void Slice(FRing& Inside,const FVector& Normal,double Offset,FRing* Outside=nullptr)
    {
        if(Inside.IsEmpty())return;
        FRing Kept;
        FVector A=Inside.Last();
        double D=Normal.Dot(A)-Offset;
        for(const FVector& B:Inside)
        {
            const double E=Normal.Dot(B)-Offset;
            if((D<0.&&E>0.)||(D>0.&&E<0.))
            {
                const FVector P=A+(B-A)*(D/(D-E));
                Kept.Add(P);
                if(Outside)Outside->Add(P);
            }
            if(E<=0.)Kept.Add(B);
            if(Outside&&E>=0.)Outside->Add(B);
            A=B;D=E;
        }
        Inside=MoveTemp(Kept);
    }
    // Eliminate coincident and numerically collinear corners before
    // emitting either caps or a bearing face.
    static void CleanRing(FRing& V)
    {
        for(int I=V.Num()-1;I>=0&&V.Num()>=3;--I)
        {
            const FVector& A=V[(I+V.Num()-1)%V.Num()];
            const FVector& B=V[I];
            const FVector& C=V[(I+1)%V.Num()];
            if((B-A).SizeSquared()<1.e-8||FMath::Abs((B-A).Cross(C-B).Z)<1.e-5)
                V.RemoveAt(I,1,EAllowShrinking::No);
        }
    }
    struct FShard
    {
        FVector P,Half,V,W;
        FQuat Q;
        int32 Finish;
        uint8 MineralSeed=0;
        int32 Bounces=0;
        int32 Split=INDEX_NONE;
        int32 Across=INDEX_NONE;
        double CutA=0.,CutB=0.;
        bool Cover=false;
        int32 CheckGroup=0;
        TSharedPtr<FPrism> Road=nullptr;
        int32 RestId=0,SupportId=0;
        // Signed face index (1..3). Zero means an unmodified Chaos pose
        // with no analytic contact. The contact stays fixed until wake.
        int32 Seat=0;
        FVector Contact=FVector::ZeroVector;
        int32 GroundCut=INDEX_NONE;
    };
    struct FBatch
    {
        TWeakObjectPtr<UCantonShardStream> Mesh;
        // The rendering district stays intact. Physics pages keep small
        // local changes from recreating the entire static pile in Chaos.
        static constexpr int32 PageSize=24;
        struct FPage
        {
            TWeakObjectPtr<UProceduralMeshComponent> Body;
            bool Dirty=true;
        };
        TArray<FPage> Pages;
        void Touch(int32 I)
        {
            if(Pages.IsValidIndex(I/PageSize))Pages[I/PageSize].Dirty=true;
        }
        void Lift(int32 I)
        {
            Touch(I);
            Touch(Resting.Num()-1);
            Resting.RemoveAtSwap(I,EAllowShrinking::No);
        }
        TArray<FShard> Resting;
        TArray<int32> Flying;
        bool Rebuild=false;
        TArray<FVector> Vertices,Normals;
        TArray<int32> Indices;
        TArray<FVector2D> UV;
        TArray<FColor> Colors;
        bool Dirty=false,Cover=false;
    };
    struct FPlate
    {
        TWeakObjectPtr<UStaticMeshComponent> Mesh;
        double Age=0.;
        double Still=0.;
        bool Active=false;
    };
    AActor& Owner;
    TArray<FShard> Mobile;
    TMap<FIntVector,FBatch> Settled;
    FBatch Live[FinishCount];
    TArray<FPlate> Pool;
    CantonFracture::FPlateCounts Counts;
    TArray<FVector> Unit,Normals;
    TArray<FVector2D> UV;
    TArray<int32> Triangles,CornerMap;
    int32 SoilContacts=0,SoilConfirmed=0,SoilReused=0,SlopeSeats=0;
    int32 Cladding=0,Sent=0,Sleeping=0,Published=0,Updates=0,PeakMoving=0;
    double Elapsed=0.,PeakMs=0.;
    int32 Revived=0,Unsupported=0,ProbeGroup=0,Sequence=0,Covers=0,Checks=0;
    int32 AirHits=0,Stacked=0,Recuts=0,StackLoss=0,RoadImpacts=0,Submerged=0;
    double SupportClock=0.;
    struct FPulse { FVector P=FVector::ZeroVector; double Energy=0.; };
    FPulse Impacts[2];
    bool Fresh=false;

    explicit FCantonRubble(AActor& InOwner):Owner(InOwner)
    {
        TArray<FProcMeshTangent> Tangents;
        UKismetProceduralMeshLibrary::GenerateBoxMesh(FVector(1.),Unit,Triangles,Normals,UV,Tangents);
        // Render seams split normals and UVs at the same eight corners.
        // Physics needs only their positions. Preserve triangle winding.
        TArray<FVector> Corners;
        for(const auto& Point:Unit)CornerMap.Add(Corners.AddUnique(Point));
        check(Corners.Num()==8);
        const TCHAR* Paths[]={
            TEXT("/Game/Finish/Materials/M_SpalledConcrete.M_SpalledConcrete"),
            TEXT("/Game/Canton/Fracture/MI_BrokenSteel.MI_BrokenSteel"),
            TEXT("/Game/Pearl/Materials/MI_P_Glass.MI_P_Glass"),
            TEXT("/Game/Finish/Materials/M_TornAsphalt.M_TornAsphalt")
        };
        for(int32 I=0;I<FinishCount;++I)
        {
            auto* Material=LoadObject<UMaterialInterface>(nullptr,Paths[I]);
            if(!Material)UE_LOG(LogTemp,Error,TEXT("Missing rubble finish %s"),Paths[I]);
            InitBatch(Live[I],Material);
        }
        UE_LOG(LogTemp,Display,TEXT("Canton rubble policy slots=%d family=%d concrete=%d"),
            Counts.Slots,CantonFracture::NearSteel,CantonFracture::NearConcrete);
    }

    UProceduralMeshComponent* CoverBody(UMaterialInterface* Material)
    {
        auto* Body=NewObject<UProceduralMeshComponent>(&Owner);
        Body->SetVisibility(false);
        Body->SetCastShadow(false);
        Body->SetGenerateOverlapEvents(false);
        Body->SetCanEverAffectNavigation(false);
        Body->bUseComplexAsSimpleCollision=true;
        Body->SetCollisionObjectType(ECC_Destructible);
        Body->SetCollisionResponseToAllChannels(ECR_Ignore);
        Body->SetCollisionResponseToChannel(ECC_Visibility,ECR_Block);
        Body->SetCollisionResponseToChannel(ECC_PhysicsBody,ECR_Block);
        Body->SetCollisionEnabled(ECollisionEnabled::QueryAndPhysics);
        Body->ComponentTags.Add(TEXT("CantonSection"));
        Body->ComponentTags.Add(TEXT("CantonSlabCover"));
        Body->SetMaterial(0,Material);
        Body->RegisterComponent();
        return Body;
    }

    void InitBatch(FBatch& Batch,UMaterialInterface* Material,bool Cover=false,bool RestingStone=false)
    {
        auto* Mesh=NewObject<UCantonShardStream>(&Owner);
        Batch.Cover=Cover;
        Mesh->SetCollisionEnabled(ECollisionEnabled::NoCollision);
        Mesh->SetGenerateOverlapEvents(false);
        Mesh->SetCanEverAffectNavigation(false);
        // A world-wide mobile batch would invalidate the shadow cache on
        // every step. Only cast from district-sized piles of resting masonry.
        Mesh->SetCastShadow(Cover||RestingStone);
        Mesh->SetMaterial(0,Material);
        Mesh->RegisterComponent();
        Batch.Mesh=Mesh;
    }

    double Distance(const FVector& At) const
    {
        auto* PC=Owner.GetWorld()->GetFirstPlayerController();
        return PC&&PC->PlayerCameraManager ? FVector::Dist(At,PC->PlayerCameraManager->GetCameraLocation()):0.;
    }

#include "CantonPile.inl"

    void Add(FBatch& Batch,const FShard& Part)
    {
        // Material coordinates follow the fragment through rotation and
        // reactivation. Proximity to a real support shades the seated edge.
        const bool Seated=Part.RestId!=0||Part.Seat!=0;
        const auto Shade=[&](const FVector& Position,bool Torn)
        {
            const double Rise=Seated?FMath::Max(0.,Position.Z-Part.Contact.Z):80.;
            const uint8 Occluded=Part.Seat?uint8(255.*FMath::Max(0.,1.-Rise/46.)):0;
            Batch.Colors.Emplace(Torn?255:0,Part.MineralSeed,Occluded,255);
        };
        if(Part.Road)
        {
            const auto& V=Part.Road->Corner;
            const int Base=Batch.Vertices.Num(),Count=V.Num();
            const FVector Up=Part.Q.GetAxisZ(),Thick=Up*Part.Half.Z;
            auto Vertex=[&](FVector P,FVector N,double U,double T)
            {
                Batch.Vertices.Add(P);
                Batch.Normals.Add(N);
                Batch.UV.Emplace(U*.008,T*.008);
                Shade(P,N.Dot(Up)<.95);
            };
            auto Triangle=[&](int A,int B,int C)
            {
                Batch.Indices.Add(A);Batch.Indices.Add(B);Batch.Indices.Add(C);
            };
            // Cap vertices are shared across the fan so no diagonal ever
            // receives a separate normal, UV seam or exposed cut wall.
            for(const FVector& Point:V)
            {
                const FVector P=Part.P+Part.Q.RotateVector(Point),UVPoint=Part.Road->UVOrigin+Point;
                Vertex(P+Thick,Up,UVPoint.X,UVPoint.Y);
                Vertex(P-Thick,-Up,UVPoint.X,UVPoint.Y);
            }
            for(int I=2;I<Count;++I)
            {
                const int C=Base+2*I;
                Triangle(Base,C,C-2);
                Triangle(Base+1,C-1,C+1);
            }
            double Along=0.;
            for(int I=0;I<Count;++I)
            {
                const int L=Base+2*I,R=Base+2*((I+1)%Count);
                const FVector A=Batch.Vertices[L],B=Batch.Vertices[R];
                const FVector Side=(B-A).Cross(Up).GetSafeNormal();
                const double End=Along+(B-A).Size();
                const int K=Batch.Vertices.Num();
                Vertex(Batch.Vertices[L+1],Side,Along,0.);
                Vertex(A,Side,Along,2.*Part.Half.Z);
                Vertex(B,Side,End,2.*Part.Half.Z);
                Vertex(Batch.Vertices[R+1],Side,End,0.);
                Triangle(K,K+1,K+2);
                Triangle(K,K+2,K+3);
                Along=End;
            }
            Batch.Dirty=true;
            return;
        }
        const int32 First=Batch.Vertices.Num();
        for(int I=0;I<Unit.Num();++I)
        {
            FVector N=Normals[I];
            const FVector Local=BoxPoint(Part,Unit[I],&N);
            Batch.Vertices.Add(Part.P+Part.Q.RotateVector(Local));
            Batch.Normals.Add(Part.Q.RotateVector(N));
            if(Part.Finish==Stone)
            {
                const auto& Axis=Normals[I];
                const bool Cap=Part.Split>=0&&FMath::Abs(Axis[Part.Split])>.9&&
                    (Axis[Part.Split]<0.?Part.CutA:Part.CutB)!=0.;
                const double U=FMath::Abs(Axis.X)>.9?Local.Y:Local.X;
                const double T=FMath::Abs(Axis.Z)>.9?Local.Y:Local.Z;
                const double Origin=Part.MineralSeed/67.;
                Batch.UV.Emplace(.008*U+Origin,.008*T+.53*Origin);
                Shade(Batch.Vertices.Last(),Cap);
            }
            else
            {
                Batch.UV.Add(UV[I]);
                Batch.Colors.Add(FColor::White);
            }
        }
        for(int I:Triangles)Batch.Indices.Add(First+I);
        Batch.Dirty=true;
    }

    // All landing, pile and re-cut decisions stay in their original serial
    // order. Once the lists are frozen, workers can prepare independent
    // render packets while the game thread publishes exact cover collision.
    int32 RecookedPieces=0,KeptPieces=0;
    int64 AuditedCorners=0,BadCorners=0;
    void PublishCover(FBatch& B)
    {
        const int32 N=B.Resting.Num();
        constexpr int32 PageSize=FBatch::PageSize;
        const int32 Active=FMath::DivideAndRoundUp(N,PageSize);
        while(B.Pages.Num()<Active)
            B.Pages.AddDefaulted_GetRef().Body=CoverBody(B.Mesh->GetMaterial(0));
        int32 V=0,I=0;
        for(int32 Page=0;Page<B.Pages.Num();++Page)
        {
            auto& State=B.Pages[Page];
            auto* Body=State.Body.Get();
            if(Page>=Active)
            {
                if(State.Dirty)Body->ClearMeshSection(0);
                State.Dirty=false;
                continue;
            }
            const int32 First=Page*PageSize,End=FMath::Min(First+PageSize,N);
            const int32 V0=V,I0=I;
            for(int32 K=First;K<End;++K)
            {
                const auto& Road=B.Resting[K].Road;
                const int32 Sides=Road?Road->Corner.Num():4;
                V+=6*Sides;
                I+=12*Sides-12;
            }
            if(!State.Dirty){KeptPieces+=End-First;continue;}
            RecookedPieces+=End-First;
            FProcMeshSection Geometry;
            Geometry.bEnableCollision=true;
            Geometry.ProcVertexBuffer.Reserve((V-V0)/3);
            Geometry.ProcIndexBuffer.Reserve(I-I0);
            int32 SourceV=V0,SourceI=I0;
            for(int32 K=First;K<End;++K)
            {
                const auto& Road=B.Resting[K].Road;
                const int32 Sides=Road?Road->Corner.Num():4;
                const int32 Base=Geometry.ProcVertexBuffer.Num();
                for(int32 J=0;J<6*Sides;++J)
                {
                    const int32 Local=Road?J:CornerMap[J];
                    if(Base+Local<Geometry.ProcVertexBuffer.Num())continue;
                    if(Local>=2*Sides)break;
                    auto& P=Geometry.ProcVertexBuffer.AddDefaulted_GetRef();
                    P.Position=B.Vertices[SourceV+J];
                    Geometry.SectionLocalBox+=P.Position;
                }
                check(Geometry.ProcVertexBuffer.Num()==Base+2*Sides);
                for(int32 J=0;J<12*Sides-12;++J)
                {
                    const int32 Original=B.Indices[SourceI++];
                    const int32 Local=Original-SourceV;
                    int32 Corner;
                    if(!Road)Corner=CornerMap[Local];
                    else if(Local<2*Sides)Corner=Local;
                    else
                    {
                        // Side winding is lower left, upper left, upper right,
                        // lower right. The cap alternates upper and lower.
                        const int32 Edge=Local-2*Sides;
                        const int32 Slot=Edge%4;
                        Corner=2*((Edge/4+int32(Slot>=2))%Sides)+int32(Slot==0||Slot==3);
                    }
                    checkSlow(Geometry.ProcVertexBuffer[Base+Corner].Position.Equals(B.Vertices[Original],.0001));
                    Geometry.ProcIndexBuffer.Add(Base+Corner);
                }
                SourceV+=6*Sides;
            }
            check(SourceV==V&&SourceI==I);
            if(Audit)
            {
                for(int32 J=0;J<Geometry.ProcIndexBuffer.Num();++J)
                {
                    ++AuditedCorners;
                    const auto& P=Geometry.ProcVertexBuffer[Geometry.ProcIndexBuffer[J]];
                    if(!P.Position.Equals(B.Vertices[B.Indices[I0+J]],.0001))++BadCorners;
                }
            }
            Body->SetProcMeshSection(0,Geometry);
            State.Dirty=false;
        }
        check(V==B.Vertices.Num()&&I==B.Indices.Num());
    }

    void PublishChanged()
    {
        struct FJob
        {
            FBatch* Batch;
            UE::Tasks::TTask<UCantonShardStream::FPacket> Pending;
        };
        TArray<FJob,TInlineAllocator<32>> Jobs;
        auto Queue=[&](FBatch& B)
        {
            if(!B.Dirty)return;
            // The worker owns this batch until its task is joined. Cover
            // arrays are read-only and may be consumed by Chaos concurrently.
            auto PreparePacket=[this,Group=&B]()
            {
                auto& Data=*Group;
                if(Data.Rebuild)
                {
                    Data.Vertices.Reset();Data.Normals.Reset();Data.Indices.Reset();Data.UV.Reset();Data.Colors.Reset();
                    for(const auto& Part:Data.Resting)Add(Data,Part);
                }
                for(int32 Index:Data.Flying)Add(Data,Mobile[Index]);
                return UCantonShardStream::Pack(Data.Vertices,Data.Normals,Data.UV,Data.Colors,Data.Indices);
            };
            Jobs.Add(FJob{&B,UE::Tasks::Launch(UE_SOURCE_LOCATION,MoveTemp(PreparePacket))});
        };
        for(auto& B:Live)Queue(B);
        for(auto& Entry:Settled)Queue(Entry.Value);
        for(auto& Job:Jobs)
        {
            auto& B=*Job.Batch;
            if(!B.Cover)continue;
            TRACE_CPUPROFILER_EVENT_SCOPE(CantonSlabCollider);
            if(B.Rebuild)Job.Pending.Wait();
            PublishCover(B);
        }
        for(auto& Job:Jobs)
        {
            auto& B=*Job.Batch;
            B.Mesh->Publish(Job.Pending.GetResult());
            B.Dirty=B.Rebuild=false;
        }
    }

    int32 CountVisible(const FBatch& Batch) const
    {
        return Batch.Mesh.IsValid()?Batch.Mesh->PieceCount(Batch.Mesh->GetMaterial(0)==Live[Asphalt].Mesh->GetMaterial(0)):0;
    }

    static FCollisionObjectQueryParams Supports()
    {
        FCollisionObjectQueryParams Query(ECC_WorldStatic);
        Query.AddObjectTypesToQuery(ECC_WorldDynamic);
        return Query;
    }

    void Paving(const FRing& Outline,const FSectionArea& Section,const FVector& TopOrigin,
                const FQuat& Q,double Thickness,FVector V,FVector Spin,FVector UVOrigin)
    {
        const FVector Center=TopOrigin+Q.RotateVector(Section.Center);
        const FVector Half(0.,0.,Thickness*.5);
        FShard Part{Center-Q.GetAxisZ()*Half.Z,Half,V,Spin,Q,Asphalt};
        Part.MineralSeed=uint8(GetTypeHash(UVOrigin+Section.Center));
        Part.Road=MakeShared<FPrism>();
        Part.Road->UVOrigin=UVOrigin+Section.Center;
        Part.Road->Area=Section.Area;
        Part.Road->Corner.Reserve(Outline.Num());
        for(const FVector& Corner:Outline)
        {
            const FVector L=Corner-Section.Center;
            Part.Road->Corner.Add(L);
            Part.Half.X=FMath::Max(Part.Half.X,FMath::Abs(L.X));
            Part.Half.Y=FMath::Max(Part.Half.Y,FMath::Abs(L.Y));
        }
        Part.Cover=Part.Half.X*Part.Half.Y>=2850.;
        Mobile.Add(MoveTemp(Part));
        ++Sent;Fresh=true;
    }

    bool Supported(FShard& Part)
    {
        ++Checks;
        if(Part.SupportId!=0)
        {
            if(PileIds.Contains(Part.SupportId))return true;
            Part.SupportId=0;
            ++StackLoss;
        }
        const auto* City=Cast<ACantonPlaza>(&Owner);
        // Excavations append to Voids. A positive bedrock/soil witness
        // persists until the next edit. Never reuse moving supports.
        if(City&&Part.GroundCut==City->CutCount()){++SoilReused;return true;}
        const auto Query=Supports();
        const auto* World=Owner.GetWorld();
        const FVector Up=FVector::UpVector;
        auto Probe=[&](const FVector& P,bool Centre=false)
        {
            const FVector From=P+Up*8.,To=P-Up*10.;
            if(World->LineTraceTestByObjectType(From,To,Query))return true;
            if(!City||To.Z>2400.||CantonArena::Margin(P)<0.)return false;
            FVector Ground,Normal;
            if(!CantonCave::SweepSoil(*City,From,To,Ground,Normal)||Normal.Z<=.55)return false;
            if(Centre)Part.GroundCut=City->CutCount();
            ++SoilConfirmed;
            return true;
        };
        const FVector LocalUp=Part.Q.UnrotateVector(Up);
        const int K=BearingAxis(Part,LocalUp);
        const double Direction=Part.Seat?(Part.Seat<0?-1.:1.):(LocalUp[K]>=0.?-1.:1.);
        FVector Offset(0.);
        Offset[K]=Direction*Part.Half[K];
        const FVector Center=Part.Seat?Part.Contact:Part.P+Part.Q.RotateVector(Offset);
        if(Probe(Center,true))return true;
        if(!Part.Cover)return false;
        // A road plate bridges an opening only if both ends of a
        // through-centroid chord still touch ground. Intersect the actual
        // perimeter rather than aiming probes at empty bounding corners.
        if(Part.Road)
        {
            const auto& V=Part.Road->Corner;
            for(int Axis=0;Axis<2;++Axis)
            {
                const int Other=1-Axis;
                double Lo=0.,Hi=0.;
                FVector A=V.Last();
                for(const auto& B:V)
                {
                    if((A[Other]<0.)!=(B[Other]<0.))
                    {
                        const double X=FMath::Lerp(A[Axis],B[Axis],A[Other]/(A[Other]-B[Other]));
                        Lo=FMath::Min(Lo,X);Hi=FMath::Max(Hi,X);
                    }
                    A=B;
                }
                const FVector Arm=(Axis?Part.Q.GetAxisY():Part.Q.GetAxisX())*.82;
                if(Lo<0.&&Hi>0.&&Probe(Center+Arm*Lo)&&Probe(Center+Arm*Hi))return true;
            }
            return false;
        }
        const FTop Base=BearingFace(Part,K,Direction);
        const auto& V=Base.Rim;
        auto Bridge=[&](FVector A,FVector B)
        {
            return Probe(FMath::Lerp(Center,A,.82))&&Probe(FMath::Lerp(Center,B,.82));
        };
        return Bridge((V[0]+V[1])*.5,(V[2]+V[3])*.5)||
               Bridge((V[1]+V[2])*.5,(V[3]+V[0])*.5);
    }

    void Refresh(FBatch& Batch)
    {
        // At most one rebuild even if several supports disappear this tick.
        Batch.Dirty=Batch.Rebuild=true;
        Fresh=true;
    }

    void CheckSupports(double Dt)
    {
        if(!Sleeping)return;
        SupportClock+=Dt;
        if(SupportClock<.04)return;
        SupportClock=0.;
        // Revisit after the asynchronous terrain cook as well as immediately
        // after a blast. Dynamic support can also fall away without a shot.
        ProbeGroup=(ProbeGroup+1)%10;
        for(auto& Entry:Settled)
        {
            auto& Batch=Entry.Value;
            bool Changed=false;
            for(int I=Batch.Resting.Num()-1;I>=0;--I)
            {
                auto& Part=Batch.Resting[I];
                if(Part.CheckGroup!=ProbeGroup||Supported(Part))continue;
                Unregister(Part);
                Part.V=Part.W=FVector::ZeroVector;
                Part.Bounces=0;
                Mobile.Add(Part);
                Batch.Lift(I);
                --Sleeping;
                ++Unsupported;
                Changed=true;
            }
            if(Changed)Refresh(Batch);
        }
    }

    void Disturb(FVector At,double Radius)
    {
        if(Radius<=0.)return;
        // Fracture wakes existing debris before ejecting the new surface.
        // Traverse backwards so the two children of a split are only hit
        // by a subsequent blast, including another one in this frame.
        auto Push=[&](FShard& Part)
        {
            const FVector D=Part.P-At;
            FVector Bound=Part.Half;
            if(Part.Split!=INDEX_NONE)
                Bound[Part.Split]*=1.+FMath::Max(FMath::Abs(Part.CutA),FMath::Abs(Part.CutB));
            if(D.SizeSquared()>FMath::Square(Radius+Bound.Size()))return 0.;
            const FVector Nearest=Part.Q.RotateVector(ClosestLocal(Part,Part.Q.UnrotateVector(-D)));
            const double Load=1.-(D+Nearest).Size()/Radius;
            if(Load<=0.)return 0.;
            const double MassScale=FMath::Clamp(FMath::Sqrt(14./FMath::Max(2.,Part.Half.GetMin())),.48,1.9);
            const FVector Delta=(D.GetSafeNormal()+FVector::UpVector*.62)*FMath::Sqrt(Radius*980.)*
                                  (.32+.62*Load)*Load*MassScale;
            Part.V+=Delta;
            Part.W+=(Nearest.Cross(Delta)*(2.4/(Part.Half.SizeSquared()+1.))).GetClampedToMaxSize(12.);
            Part.Bounces=0;
            return Load;
        };
        FShapeCounts Children;
        double RecutAreaError=0.;
        auto BreakPlate=[&](const FShard& Part,double Load)
        {
            if(!Part.Road||Load<.31||Part.Half.GetMax()<63.)return false;
            const auto& V=Part.Road->Corner;
            // Across the long span, biased towards the contact point.
            // Both children keep the parent's thickness and orientation.
            FVector Span=V[1]-V[0];
            for(int I=0;I<V.Num();++I)for(int J=I+1;J<V.Num();++J)
                if((V[J]-V[I]).SizeSquared()>Span.SizeSquared())Span=V[J]-V[I];
            FVector Contact=Part.Q.UnrotateVector(At-Part.P);
            Contact.Z=0.;
            const FVector Axis=Span.GetSafeNormal();
            const FVector Normal=(Axis+Contact.GetSafeNormal()*.29).GetSafeNormal();
            const double Offset=FMath::Clamp(Contact.Dot(Normal)*.18,-Span.Size()*.11,Span.Size()*.11);
            FRing First=V,Second;
            Slice(First,Normal,Offset,&Second);
            CleanRing(First);CleanRing(Second);
            const FSectionArea A(First),B(Second);
            if(A.Area<1.||B.Area<1.)return false;
            const double Error=FMath::Abs(A.Area+B.Area-Part.Road->Area);
            if(!ensureMsgf(Error<.01,TEXT("Canton paving recut lost %.6f cm2"),Error))return false;
            RecutAreaError+=Error;
            const FVector Top=Part.P+Part.Q.GetAxisZ()*Part.Half.Z;
            const double Rate=Load*236./(A.Center-B.Center).Size();
            auto Child=[&](const FRing& Ring,const FSectionArea& Section)
            {
                const FVector Arm=Part.Q.RotateVector(Section.Center);
                // Mass-weighted arms sum to zero. Their radial separation
                // conserves linear and angular momentum; W x r preserves
                // the velocity field of the parent before the cut.
                Paving(Ring,Section,Top,Part.Q,Part.Half.Z*2.,Part.V+Part.W.Cross(Arm)+Arm*Rate,
                    Part.W,Part.Road->UVOrigin);
                Children.Add(Ring.Num());
            };
            Child(First,A);Child(Second,B);
            ++Recuts;--Sent;
            return true;
        };
        const int PreviousHits=AirHits,PreviousRest=Revived,PreviousCuts=Recuts;
        for(int I=Mobile.Num()-1;I>=0;--I)
        {
            const double Load=Push(Mobile[I]);
            if(Load<=0.)continue;
            ++AirHits;Fresh=true;
            if(Mobile[I].Road)
            {
                const FShard Prior=Mobile[I];
                if(BreakPlate(Prior,Load))Mobile.RemoveAtSwap(I,EAllowShrinking::No);
            }
        }
        for(auto& Entry:Settled)
        {
            auto& Batch=Entry.Value;
            if(Batch.Resting.IsEmpty()||(!Batch.Dirty&&
               Batch.Mesh->Bounds.GetBox().ComputeSquaredDistanceToPoint(At)>Radius*Radius))continue;
            bool Changed=false;
            for(int I=Batch.Resting.Num()-1;I>=0;--I)
            {
                FShard& Part=Batch.Resting[I];
                const double Load=Push(Part);
                if(Load<=0.)continue;
                Unregister(Part);
                if(!BreakPlate(Part,Load))Mobile.Add(Part);
                Batch.Lift(I);
                Changed=Fresh=true;
                ++Revived;--Sleeping;
            }
            if(Changed)Refresh(Batch);
        }
        if(AirHits!=PreviousHits||Revived!=PreviousRest)
            UE_LOG(LogTemp,Display,TEXT("Canton rubble pulse airborne=%d resting=%d recut=%d radius=%.1f childTri=%d childQuad=%d childPent=%d childHex=%d childSevenPlus=%d childMaxSides=%d recutErrorCm2=%.6f"),
                AirHits-PreviousHits,Revived-PreviousRest,Recuts-PreviousCuts,Radius,
                Children.Tri,Children.Quad,Children.Pent,Children.Hex,Children.SevenPlus,Children.MaxSides,RecutAreaError);
    }

    void Rest(const FShard& Part)
    {
        // Exclude thin trim and slivers from the opaque shadow casters.
        // A slab's collision and visible surface remain in the same batch.
        const bool Heavy=Part.Road.IsValid()||(Part.Finish==Stone&&Part.Half.GetMin()>=8.&&Part.Half.GetMax()>=35.);
        // Cooking a growing district of collision triangles for every
        // settling plate made late bounces cost more than the initial hit.
        // Keep full cover collision but invalidate only its local cluster.
        const double Tile=Part.Cover?(Part.Road?1080.:1800.):Heavy?3600.:9600.;
        const FIntVector Key(FMath::FloorToInt(Part.P.X/Tile),FMath::FloorToInt(Part.P.Y/Tile),
                             Part.Finish+FinishCount*(Part.Cover?1:Heavy?2:0));
        auto& Group=Settled.FindOrAdd(Key);
        if(!Group.Mesh.IsValid())InitBatch(Group,Live[Part.Finish].Mesh->GetMaterial(0),Part.Cover,Heavy);
        if(Group.Cover)Group.Touch(Group.Resting.Num());
        Group.Resting.Add(Part);
        Group.Resting.Last().CheckGroup=Sequence++%10;
        RegisterSurface(Group.Resting.Last());
        if(!Group.Rebuild)Add(Group,Part);
        ++Sleeping;
    }

    // No world collision exists at the magma plane. Keep a partially
    // immersed shard until its highest actual vertex has gone under.
    static bool UnderLava(const FShard& Part)
    {
        return Part.P.Z<CantonArena::Lava&&Part.P.Z+Extent(Part,FVector::UpVector)<CantonArena::Lava;
    }

    void Throw(const FTransform& Pose,const FVector& Size,int32 Finish,FVector V,FVector W,bool Asleep=false,
               bool Cover=false,bool Broken=false)
    {
        FShard Part{Pose.GetLocation(),Size*Pose.GetScale3D().GetAbs()*.5,V,W,Pose.GetRotation(),Finish};
        Part.MineralSeed=uint8(GetTypeHash(Part.P));
        Part.Cover=Cover;
        if(Broken)
        {
            // Retired Chaos children retain their measured final pose.
            // Vary the exposed broken edges of the low-cost resting mesh.
            FRandomStream Edge(GetTypeHash(Part.P));
            Part.Split=Part.Half.X>Part.Half.Y?0:1;
            if(Part.Half.Z>Part.Half[Part.Split])Part.Split=2;
            const int A=(Part.Split+1)%3,B=(Part.Split+2)%3;
            Part.Across=Part.Half[A]>Part.Half[B]?A:B;
            Part.CutA=Edge.FRandRange(-.47f,.47f);
            Part.CutB=Edge.FRandRange(-.47f,.47f);
        }
        if(Asleep&&UnderLava(Part)){++Submerged;return;}
        if(Asleep)Rest(Part);
        else Mobile.Add(Part);
        ++Sent;
        Fresh=true;
    }

    void Fragment(const FTransform& Pose,FVector Size,int32 Finish,FVector V,FVector W,int Segments,bool Cover=false)
    {
        int Axis=Size.X>Size.Y?0:1;
        if(Size.Z>Size[Axis])Axis=2;
        const int A=(Axis+1)%3,B=(Axis+2)%3;
        int Across=Size[A]>Size[B]?A:B;
        FRandomStream Edges(GetTypeHash(Pose.GetLocation()));
        if(Size[Across]>.68*Size[Axis]&&Edges.FRand()<.45f)Swap(Axis,Across);
        // Split a broad plate in both directions before cutting the
        // remaining widths. Each seam belongs to both new pieces.
        if(Segments>=4&&Size[Across]>80.)
        {
            const double Split=Size[Axis]*Edges.FRandRange(.33f,.67f);
            for(int I=0;I<2;++I)
            {
                FVector Slab=Size,Offset(0.);
                Slab[Axis]=I?Size[Axis]-Split:Split;
                Offset[Axis]=(I?Split:Split-Size[Axis])*.5;
                FTransform Sub=Pose;
                const FVector Arm=Pose.TransformVector(Offset);
                Sub.AddToTranslation(Arm);
                Fragment(Sub,Slab,Finish,V+FVector::CrossProduct(W,Arm)+Arm.GetSafeNormal()*58.,W,2,Cover);
            }
            return;
        }
        const double Pitch=Size[Axis]/Segments;
        double Start=-.5*Size[Axis],StartCut=0.;
        const FVector Blast=V.GetSafeNormal();
        for(int I=0;I<Segments;++I)
        {
            FVector Local(0.);
            const double End=I==Segments-1?Size[Axis]*.5:
                (I+1+Edges.FRandRange(-.19f,.19f))*Pitch-Size[Axis]*.5;
            const double EndCut=I==Segments-1?0.:Pitch*Edges.FRandRange(-.28f,.28f);
            FVector Chunk=Size;
            Chunk[Axis]=End-Start;
            Local[Axis]=(End+Start)*.5;
            const FVector Offset=Pose.TransformVector(Local);
            const FVector AxisW=FVector::CrossProduct(Offset.GetSafeNormal(),Blast);
            FTransform Sub=Pose;
            Sub.AddToTranslation(Offset);
            Throw(Sub,Chunk,Finish,V+Offset.GetSafeNormal()*114.+FVector::CrossProduct(W,Offset),
                W+AxisW*2.5,false,Cover);
            if(Segments>1)
            {
                // Adjacent shards share the same oblique cut in source
                // space, preserving the two outer faces of the member.
                auto& Part=Mobile.Last();
                Part.Split=Axis;
                Part.Across=Across;
                Part.CutA=2.*StartCut/Chunk[Axis];
                Part.CutB=2.*EndCut/Chunk[Axis];
                Start=End;
                StartCut=EndCut;
            }
        }
    }

    void Launch(const FTransform& Pose,const FVector& Size,FVector Velocity,FVector Spin)
    {
        ++Counts.Requested;
        const double Range=Distance(Pose.GetLocation());
        const int Slots=Range<32000.?Counts.Slots:Range<65000.?12:4;
        if(Counts.Active<Slots)
        {
            FPlate* Idle=Pool.FindByPredicate([](const auto& P){return !P.Active;});
            if(!Idle)Idle=&Pool.AddDefaulted_GetRef();
            auto* Body=Idle->Mesh.Get();
            const bool Reuse=Body!=nullptr;
            if(!Body)
            {
                Body=NewObject<UStaticMeshComponent>(&Owner);
                Body->SetMobility(EComponentMobility::Movable);
                Body->SetCanEverAffectNavigation(false);
                Body->SetGenerateOverlapEvents(false);
                Body->SetStaticMesh(LoadObject<UStaticMesh>(nullptr,TEXT("/Engine/BasicShapes/Cube.Cube")));
                Body->SetMaterial(0,Live[Stone].Mesh->GetMaterial(0));
                Body->SetCollisionEnabled(ECollisionEnabled::NoCollision);
                Body->RegisterComponent();
                Idle->Mesh=Body;
            }
            Body->SetWorldTransform(FTransform(Pose.GetRotation(),Pose.GetLocation(),Size*.01),false,nullptr,ETeleportType::TeleportPhysics);
            Body->SetCollisionProfileName(TEXT("PhysicsActor"));
            Body->SetCollisionEnabled(ECollisionEnabled::QueryAndPhysics);
            Body->SetCollisionResponseToChannel(ECC_PhysicsBody,ECR_Ignore);
            Body->SetCollisionResponseToChannel(ECC_Visibility,ECR_Block);
            Body->SetSimulatePhysics(true);
            if(Body->IsSimulatingPhysics())
            {
                Body->SetVisibility(true);
                Body->SetUseCCD(true);
                Body->SetAngularDamping(1.2f);
                Body->SetMaxDepenetrationVelocity(NAME_None,180.f);
                Body->SetPhysicsLinearVelocity(Velocity);
                Body->SetPhysicsAngularVelocityInRadians(Spin);
                Idle->Age=Idle->Still=0.;
                Idle->Active=true;
                ++Counts.Active;
                ++Counts.Physical;
                if(Reuse)++Counts.Reused;
                return;
            }
            Body->SetCollisionEnabled(ECollisionEnabled::NoCollision);
            Body->SetVisibility(false);
        }
        ++Counts.Proxy;
        Throw(Pose,Size,Stone,Velocity,Spin,false,true);
    }

    void StepPlates(double Dt)
    {
        for(auto& P:Pool)if(P.Active)
        {
            auto* Body=P.Mesh.Get();
            P.Age+=Dt;
            const FVector V=Body->GetPhysicsLinearVelocity();
            const FVector W=Body->GetPhysicsAngularVelocityInRadians();
            P.Still=V.SizeSquared()<625.&&W.SizeSquared()<.04?P.Still+Dt:0.;
            if(Body->Bounds.GetBox().Max.Z<CantonArena::Lava)++Submerged;
            else
            {
                if(P.Still<.48&&P.Age<6.&&Body->IsAnyRigidBodyAwake())continue;
                Throw(Body->GetComponentTransform(),FVector(100.),Stone,V,W,P.Still>=.48||!Body->IsAnyRigidBodyAwake(),true);
            }
            Body->SetSimulatePhysics(false);
            Body->SetCollisionEnabled(ECollisionEnabled::NoCollision);
            Body->SetVisibility(false);
            P.Active=false;
            ++Counts.Retired;
            --Counts.Active;
        }
    }

    // All traces in a physics step see the same scene. The game thread waits
    // for these read-only queries before registering any new support or cover.
    // The resting pile itself must be resolved serially in landing order.
    struct FFlight
    {
        FVector From,To,N;
        bool Hit=false;
    };
    TArray<FFlight> Flights;
    int64 Traced=0,Audited=0,Disagreed=0;
    bool Audit=FParse::Param(FCommandLine::Get(),TEXT("AuditRubble"));
    static void TraceFlight(const UWorld& World,const FShard& Part,FFlight& Path)
    {
        FHitResult Hit;
        Path.To=Part.P-FVector(0,0,Part.V.Z<0.?Extent(Part,-FVector::UpVector):0.);
        Path.Hit=World.LineTraceSingleByObjectType(Hit,Path.From,Path.To,Supports());
        if(Path.Hit)Path.To=Hit.ImpactPoint;
        Path.N=Path.Hit?Hit.ImpactNormal.GetSafeNormal():FVector::UpVector;
    }
    void Fly(double Dt)
    {
        TRACE_CPUPROFILER_EVENT_SCOPE(CantonFlight);
        const auto* World=Owner.GetWorld();
        const double Gravity=World->GetGravityZ();
        const int32 Count=Mobile.Num();
        Traced+=Count;
        Flights.SetNum(Count,EAllowShrinking::No);
        ParallelFor(TEXT("CantonFlightSweep"),Count,48,[this,Dt,World,Gravity](int32 I)
        {
            auto& Part=Mobile[I];
            auto& Path=Flights[I];
            Path.From=Part.P;
            Part.V.Z+=Gravity*Dt;
            Part.P+=Part.V*Dt;
            const double Speed=Part.W.Size();
            if(Speed>.001)Part.Q=(FQuat(Part.W/Speed,Speed*Dt)*Part.Q).GetNormalized();
            TraceFlight(*World,Part,Path);
        });
        if(Audit)
        {
            for(int32 I=0;I<Count;++I)
            {
                const auto& P=Flights[I];
                FFlight Serial;
                Serial.From=P.From;
                TraceFlight(*World,Mobile[I],Serial);
                ++Audited;
                if(P.Hit!=Serial.Hit||!P.To.Equals(Serial.To,.001)||!P.N.Equals(Serial.N,.0001))++Disagreed;
            }
        }
    }
    bool Land(FShard& Part,const FFlight& Path)
    {
        const FVector Before=Path.From,End=Path.To;
        const bool WorldHit=Path.Hit;
        FVector Landing=End,N=Path.N;
        // The collision tile may still be cooking when an ejected fragment
        // reaches the new crater. Query the same continuous solid as weapon
        // flight rather than letting it fall through to the magma plane.
        bool SoilHit=false;
        if(!WorldHit&&End.Z<Before.Z&&End.Z<120.&&CantonArena::Margin(End)>=0.)
            if(const auto* City=Cast<ACantonPlaza>(&Owner))
            {
                SoilHit=CantonCave::SweepSoil(*City,Before,End,Landing,N);
                if(SoilHit)++SoilContacts;
            }
        const int Parent=FindLanding(Before,Landing,Landing,N);
        if(!WorldHit&&!SoilHit&&!Parent)return false;
        const double Closing=-N.Dot(Part.V);
        if(Closing<=0.)return false;
        if(!Part.Bounces&&Closing>155.&&Part.Finish!=Glass)
        {
            auto& Sound=Impacts[Part.Finish==Metal?1:0];
            const double K=Closing*Closing*(Part.Road?Part.Road->Area*.25:Part.Half.X*Part.Half.Y)*Part.Half.Z;
            if(K>Sound.Energy)Sound={Landing,K};
            if(Part.Road)++RoadImpacts;
        }
        Part.P=Landing+N*(Extent(Part,-N)+1.);
        Part.V=(Part.V+N*Closing)*.49+N*(Closing*.105);
        Part.W*=.35;
        if(N.Z<=.55)return false;
        if(++Part.Bounces<3&&Part.V.SizeSquared()>=80.*80.)return false;
        // Seat the broad face on the bearing plane. Leaving a residual tilt
        // can put a long beam's centre far above its only contact point.
        const int Axis=Part.Road||Part.Half.Z<=FMath::Min(Part.Half.X,Part.Half.Y)?2:
                       (Part.Half.X<Part.Half.Y?0:1);
        const double Sign=Part.Q.UnrotateVector(N)[Axis]>=0.?-1.:1.;
        const FVector Down=Part.Road?Part.Q.GetAxisZ()*Sign:BearingFace(Part,Axis,Sign).N;
        if(!Down.IsNearlyZero())
            Part.Q=(FQuat::FindBetweenNormals(Down,-N)*Part.Q).GetNormalized();
        Part.P=Landing+N*(Extent(Part,-N)+.6);
        Part.Seat=0;
        if(BearingAxis(Part,Part.Q.UnrotateVector(FVector::UpVector))!=Axis)++SlopeSeats;
        Part.Seat=Sign<0.?-(Axis+1):Axis+1;
        Part.Contact=Landing;
        Part.GroundCut=SoilHit&&!Parent?CastChecked<ACantonPlaza>(&Owner)->CutCount():INDEX_NONE;
        if(Parent)++Stacked;
        Part.SupportId=Parent;
        Part.V=Part.W=FVector::ZeroVector;
        return true;
    }

    void Tick(double Dt)
    {
        StepPlates(Dt);
        {TRACE_CPUPROFILER_EVENT_SCOPE(CantonRestingSupport);CheckSupports(Dt);}
        if(Mobile.IsEmpty()&&!Fresh)return;
        Elapsed+=Dt;
        if(Elapsed<1./30.&&!Fresh)return;
        const double Begin=FPlatformTime::Seconds();
        const double Step=FMath::Min(Elapsed,.10);
        PeakMoving=FMath::Max(PeakMoving,Mobile.Num());
        for(auto& Batch:Live)
        {
            Batch.Flying.Reset();
            Batch.Dirty=!Batch.Vertices.IsEmpty();
            Batch.Vertices.Reset();Batch.Normals.Reset();Batch.Indices.Reset();Batch.UV.Reset();Batch.Colors.Reset();
        }
        Fly(Step);
        for(int I=Mobile.Num()-1;I>=0;--I)
        {
            auto& Part=Mobile[I];
            const bool Landed=Land(Part,Flights[I]);
            if(UnderLava(Part))
            {
                ++Submerged;
                --Sent;
                Mobile.RemoveAtSwap(I,EAllowShrinking::No);
            }
            else if(Landed)
            {
                Rest(Part);
                Mobile.RemoveAtSwap(I,EAllowShrinking::No);
            }
        }
        // RemoveAtSwap has finished. Only these final indices can be
        // referenced by a worker, including newly unsupported fragments.
        for(int32 I=0;I<Mobile.Num();++I)
        {
            auto& B=Live[Mobile[I].Finish];
            B.Dirty=true;
            B.Flying.Add(I);
        }
        if(auto* City=Cast<ACantonPlaza>(&Owner))
        {
            for(int K=0;K<2;++K)
            {
                auto& Pulse=Impacts[K];
                if(Pulse.Energy>1.e8)
                {
                    const float Strength=float(FMath::Clamp(FMath::Loge(Pulse.Energy/1.e8)/9.,.04,1.));
                    City->OnShardHit.Broadcast(Pulse.P,Strength,K==1);
                    if(!K&&Strength>.48f)
                        UCantonCollapseFX::Impact(Owner,Pulse.P,FVector::UpVector,FVector(0,0,-Strength*1450.),
                            FMath::Sqrt(Pulse.Energy)*2.5,ECantonImpact::Ground);
                }
                Pulse=FPulse{};
            }
        }
        TRACE_CPUPROFILER_EVENT_SCOPE(CantonRubblePublish);
        Published=0;
        PublishChanged();
        for(auto& Batch:Live)Published+=CountVisible(Batch);
        Covers=0;
        for(auto& Entry:Settled)
        {
            auto& Batch=Entry.Value;
            Published+=CountVisible(Batch);
            if(!Batch.Cover||Batch.Resting.IsEmpty())continue;
            for(int32 I=0;I<Batch.Resting.Num();I+=FBatch::PageSize)
            {
                auto* Body=Batch.Pages[I/FBatch::PageSize].Body.Get();
                const auto* Section=Body->GetProcMeshSection(0);
                if(Section&&Section->bEnableCollision&&Body->IsPhysicsStateCreated()&&
                   Body->GetCollisionResponseToChannel(ECC_Visibility)==ECR_Block&&
                   Body->GetCollisionResponseToChannel(ECC_PhysicsBody)==ECR_Block)
                    Covers+=FMath::Min(FBatch::PageSize,Batch.Resting.Num()-I);
            }
        }
        ++Updates;
        PeakMs=FMath::Max(PeakMs,(FPlatformTime::Seconds()-Begin)*1000.);
        Elapsed=0.;
        Fresh=false;
    }
};
