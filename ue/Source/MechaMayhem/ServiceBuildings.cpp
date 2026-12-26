#include "DebrisShadow.h"
#include "CantonBattle.h"
#include "CantonBreakField.h"
#include "CantonStreetLots.h"
#include "Presentation/CollapseFX.h"
#include "Engine/World.h"
#include "KismetProceduralMeshLibrary.h"
#include "Materials/MaterialInterface.h"
#include "Materials/MaterialInstanceDynamic.h"
#include "ProceduralMeshComponent.h"
#include "PhysicsEngine/PhysicsConstraintComponent.h"
#include "Async/Async.h"
#include "PhysicsEngine/BodySetup.h"
#include "UObject/StrongObjectPtr.h"
#include "ProfilingDebugging/CpuProfilerTrace.h"

// 西侧两栋楼与三维原型共用 4×4 开间和 3.6 米层高。坐标相对于各自台基。
struct FCantonServiceBuilding
{
    enum class EPart : uint8 { Column, Deck, Envelope };
    struct FMember
    {
        FBox Box;
        EPart Kind;
        int32 Finish;
        float HP;
        double Rise;
        CantonStreet::EDetail Detail;
        // First vertex in this member's current static or moving section.
        // Geometry is immutable in foundation space. Only HP and ownership vary.
        int32 RenderVertex=INDEX_NONE;
    };
    struct FBay
    {
        TArray<FMember> Parts;
        FBox Bounds{ForceInit};
        bool Detailed=false;
        // 前两个承重件分别为柱、板，其余围护构件不可传递竖向荷载。
        float Column() const {return Parts[0].HP/142.f;}
        float Deck() const {return Parts[1].HP/105.f;}
        bool Alive() const {return Parts.ContainsByPredicate([](const auto& P){return P.HP>0;});}
        double Mass() const
        {
            double M=0;
            for(const auto& P:Parts)if(P.HP>0)
            {
                // Thin fins and handrails must not overload a bay just
                // because the facade has a large number of separate parts.
                const FVector Size=P.Box.GetSize();
                M+=P.Kind==EPart::Column?2.:P.Kind==EPart::Deck?7.:!Detailed?.18:
                    FMath::Min(.18,Size.X*Size.Y*Size.Z*.00000036);
            }
            return M;
        }
    };
    // Section properties of one surviving floor-to-floor joint. The
    // table is derived from live members when the connectivity/HP changes.
    // It costs O(floors) per solve, independent of facade complexity.
    struct FSectionLoad
    {
        int Level;
        double Links,ReducedMass,Span;
        FVector Local;
        double Damage=0.;
    };
    struct FCluster
    {
        TArray<int32> Cells;
        TWeakObjectPtr<UProceduralMeshComponent> Mesh,Shadow;
        FVector LastV=FVector::ZeroVector,LastW=FVector::ZeroVector;
        double Age=0.;
        int Generation=0;
        TWeakObjectPtr<UPhysicsConstraintComponent> Pin;
        int Seat=INDEX_NONE;
        FVector Pivot=FVector::ZeroVector;
        double TearAngle=0.,SeatStrength=0.,Yielded=0.;
        TArray<FSectionLoad> Sections;
        double SupportG=0.;
    };
    TArray<FBay> Bays;
    FVector2D HalfBay;
    FCluster Fixed;
    // Fixed.Cells alone decides what is bearing load. A draw/collision page
    // is just a spatial subset. Structural links still cross page boundaries.
    // A prediction owns no gameplay state. A finished cook is used only if
    // its exact ordered list of surviving members matches the resolved page.
    struct FStandingCook
    {
        TArray<const FMember*> Order;
        TWeakObjectPtr<UBodySetup> Finished;
        TStrongObjectPtr<UBodySetup> InFlight;
    };
    struct FStoreys
    {
        FCluster Draw;
        int32 LiveMembers=0;
        TSharedPtr<FStandingCook> Cook;
    };
    TArray<FStoreys> Storeys;
    TSet<TWeakObjectPtr<UPrimitiveComponent>> Receivers;
    TArray<FCluster> Loose;
    TWeakObjectPtr<UMaterialInstanceDynamic> Unpowered[4];
    // Reactions are resolved after each physics solve. The next transfer
    // can only start once the failed span has lost its load path.
    double Redistribution=0.,DustCooldown=0.;
    // Slabs can hold up a cracked pier briefly, but never resurrect a released cell.
    double SettleIn=0.;
    FVector PendingHit=FVector::ZeroVector;
    bool PendingBlast=false;
    struct FFoot
    {
        FVector Center=FVector::ZeroVector;
        double Cover=0.,Capacity=0.;
    };

    // BreakGround appends cuts and their rim displacement together. A pad
    // depends on that terrain edit, not on how many load paths query it.
    mutable FFoot PadSample[16];
    mutable int32 PadVersion[16]={};
    FFoot Foot(int I) const
    {
        const int32 Version=Owner.CutCount();
        if(Version==0)return SampleFoot(I);
        if(PadVersion[I]!=Version)
        {
            PadSample[I]=SampleFoot(I);
            PadVersion[I]=Version;
        }
        return PadSample[I];
    }

    FFoot SampleFoot(int I) const
    {
        // Integrate the footprint under the actual (possibly offset) pier.
        // Use the same live cuts as UpdatePlinth even before it is remeshed.
        const FBox& Box=Bays[I].Parts[0].Box;
        FVector Base=Foundation.TransformPosition(Box.GetCenter());
        Base.Z=Foundation.GetLocation().Z;
        if(!Owner.CutCount())return {Base,1.,1.};
        const FVector Half=Box.GetExtent();
        constexpr int Grid=9;
        int Wet=0;
        FVector Sum=FVector::ZeroVector;
        for(int Y=0;Y<Grid;++Y)for(int X=0;X<Grid;++X)
        {
            const FVector Offset(Half.X*((2.*X+1.)/Grid-1.),Half.Y*((2.*Y+1.)/Grid-1.),0.);
            if(SupportedAt(Base+Offset)){++Wet;Sum+=Offset;}
        }
        if(!Wet)return {Base,0.,0.};
        const FVector Eccentric=Sum/Wet;
        const double Fraction=double(Wet)/(Grid*Grid);
        // A narrow edge under the pier has less bearing capacity than the
        // same area centred on it. All quantities here are in centimetres.
        const double Ratio=FMath::Max(FMath::Abs(Eccentric.X)/Half.X,FMath::Abs(Eccentric.Y)/Half.Y);
        return {Base+Eccentric,Fraction,Fraction/(1.+1.5*Ratio)};
    }
    FVector LastLoss=FVector::ZeroVector;
    FTransform Foundation;
    TWeakObjectPtr<UProceduralMeshComponent> Plinth;
    TBitArray<> PlinthMask;

    const CantonStreet::FLot* Lot=nullptr;
    FBox Footprint=FBox(ForceInit);
    float MapDamage[16]={};

    bool SupportedAt(const FVector& P) const
    {
        return Owner.HasFooting(P)&&(!Lot||Owner.Ground(P)>=Owner.Grade(P)-1.);
    }

    void UpdateMap()
    {
        double Integrity[16]={};
        for(int I:Fixed.Cells)Integrity[I%16]+=.5*(Bays[I].Column()+Bays[I].Deck());
        for(int I=0;I<16;++I)
        {
            const int Levels=Lot?Lot->Height(I%4,I/4):Bays.Num()/16;
            MapDamage[I]=float(FMath::Clamp(1.-Integrity[I]/Levels,0.,1.));
        }
    }

    // Rebuild only when a cut changes this half-metre footprint. Join the
    // surviving tiles with a real inner reveal all the way to the soil.
    void UpdatePlinth()
    {
        const FVector Center=Foundation.GetLocation();
        constexpr int Cell=50;
        const int NX=FMath::RoundToInt((8*HalfBay.X+(Lot?100:400))/Cell);
        const int NY=FMath::RoundToInt((8*HalfBay.Y+(Lot?100:300))/Cell);
        const FVector Origin=Center-FVector(NX,NY,0)*(Cell*.5);
        const FVector Right(Cell,0,0),Forward(0,Cell,0);
        const FVector Far=Origin+Right*NX+Forward*NY;
        const double Low=FMath::Min(Owner.Grade(Origin),Owner.Grade(Far));
        const double High=FMath::Max(Owner.Grade(Origin),Owner.Grade(Far));
        Footprint=FBox(FVector(Origin.X,Origin.Y,Low-104),FVector(Far.X,Far.Y,High));
        const FVector Down(0,0,Lot?Low-Center.Z-26.:-205.);
        TBitArray<> Mask(false,NX*NY);
        if(Owner.CutCount()==0)Mask.Init(true,NX*NY);
        else for(int j=0;j<NY;++j)for(int i=0;i<NX;++i)
        {
            const FVector P=Origin+Right*(i+.5)+Forward*(j+.5);
            Mask[i+j*NX]=SupportedAt(P);
        }
        if(Mask==PlinthMask)return;
        PlinthMask=MoveTemp(Mask);
        auto* Body=Plinth.Get();
        if(!Body)
        {
            Body=NewObject<UProceduralMeshComponent>(&Owner);
            Body->SetCollisionProfileName(TEXT("BlockAllDynamic"));
            Body->bUseComplexAsSimpleCollision=true;
            Body->RegisterComponent();
            Body->SetMaterial(0,Finishes[0]);
            Plinth=Body;
        }
        TArray<FVector> V,N;
        TArray<int32> Id;
        TArray<FVector2D> UV,Span;
        auto Quad=[&](FVector A,FVector B,FVector C,FVector D)
        {
            const int32 K=V.Num();
            const FVector Normal=FVector::CrossProduct(C-A,B-A).GetSafeNormal();
            const bool Flat=FMath::Abs(Normal.Z)>.5;
            for(FVector P:{A,B,C,D})
            {
                V.Add(P);N.Add(Normal);
                UV.Emplace(FMath::Abs(Normal.X)>.5?P.Y/400.:P.X/400.,Flat?P.Y/400.:P.Z/400.);
                Span.Emplace(4,0);
            }
            Id.Append({K,K+1,K+2,K+2,K+3,K});
        };
        if(Lot&&PlinthMask.CountSetBits()==NX*NY)
        {
            // Intact plinths do not need thousands of coplanar triangles.
            const FVector A=Origin,B=Origin+Forward*NY,C=Far,D=Origin+Right*NX;
            Quad(A,B,C,D);
            Quad(A,A+Down,B+Down,B);Quad(B,B+Down,C+Down,C);
            Quad(C,C+Down,D+Down,D);Quad(D,D+Down,A+Down,A);
        }
        else for(int j=0;j<NY;++j)for(int i=0;i<NX;++i)
        {
            const int Index=i+j*NX;
            if(!PlinthMask[Index])continue;
            const FVector A=Origin+Right*i+Forward*j,B=A+Forward,C=B+Right,D=A+Right;
            Quad(A,B,C,D);
            if(i==0||!PlinthMask[Index-1])Quad(A,A+Down,B+Down,B);
            if(j+1==NY||!PlinthMask[Index+NX])Quad(B,B+Down,C+Down,C);
            if(i+1==NX||!PlinthMask[Index+1])Quad(C,C+Down,D+Down,D);
            if(j==0||!PlinthMask[Index-NX])Quad(D,D+Down,A+Down,A);
        }
        if(Id.IsEmpty())Body->ClearAllMeshSections();
        else Body->CreateMeshSection(0,V,Id,N,UV,Span,{}, {}, {}, {},true);
        UE_LOG(LogTemp,Display,TEXT("Canton plinth x=%.0f covered=%d open=%d"),Center.X,
            PlinthMask.CountSetBits(),NX*NY-PlinthMask.CountSetBits());
    }
    ACantonPlaza& Owner;
    const TArray<TObjectPtr<UMaterialInterface>>& Finishes;

    FCantonServiceBuilding(ACantonPlaza& Plaza,const TArray<TObjectPtr<UMaterialInterface>>& Materials,
        FVector Base,int32 Floors,double DX,double DY,const CantonStreet::FLot* Site=nullptr)
        :HalfBay(DX*.5,DY*.5),Foundation(Base),Lot(Site),Owner(Plaza),Finishes(Materials)
    {
        Bays.Reserve(Floors*16);
        Fixed.Cells.Reserve(Floors*16);
        for(int K=0;K<Floors;++K)for(int J=0;J<4;++J)for(int I=0;I<4;++I)
        {
            FBay& Bay=Bays.AddDefaulted_GetRef();
            if(Lot&&K>=Lot->Height(I,J))continue;
            Fixed.Cells.Add(Bays.Num()-1);
            const FVector Center((I-1.5)*DX,(J-1.5)*DY,K*360.);
            auto Add=[&](FVector Offset,FVector Size,CantonStreet::FSurface Mat,float HP,EPart Kind=EPart::Envelope,double Rise=0.)
            {
                const FBox Box=FBox::BuildAABB(Center+Offset,Size*.5);
                Bay.Parts.Add({Box,Kind,Mat.Slot,HP,Rise,Mat.Detail});
                Bay.Bounds+=Box.ExpandBy(FVector(0,0,FMath::Abs(Rise)*.5));
            };
            // Keep the entrance clear. Offset the entire pier stack, not
            // just the shop floor, so upper columns retain a direct path.
            const bool DoorBay=Lot&&I==1&&J==(Lot->Facing<0?0:3);
            Add({DoorBay?127.:0.,0,163},{69,69,326},0,142,EPart::Column);
            Add({0,0,343},{DX-2,DY-2,34},0,105,EPart::Deck);
            if(Lot&&K+1==Lot->Height(I,J))Bay.Parts.Last().Detail=CantonStreet::EDetail::RoofMembrane;
            if(Lot)
            {
                Bay.Detailed=true;
                CantonStreet::FitOut(*Lot,I,J,K,DX,DY,Add);
                if(DoorBay&&K==0)
                {
                    const FVector Door=Base+Center+FVector(0,Lot->Facing*(DY*.5+50.),0);
                    const double Fall=FMath::Max(0.,Base.Z-Owner.Grade(Door));
                    const int Steps=FMath::CeilToInt(Fall/17.);
                    for(int N=1;N<Steps;++N)
                    {
                        const double Top=-Fall*N/Steps;
                        const double Bottom=-Fall-18.;
                        Add({0,Lot->Facing*(DY*.5+36.+N*28.),(Top+Bottom)*.5},
                            {208,28,Top-Bottom},0,55);
                    }
                }
                continue;
            }
            if((I==1||I==2)&&J==1)Add({0,-DY*.43,163},{DX,12,326},0,46);
            for(int Axis=0;Axis<2;++Axis)
            {
                const int Edge=Axis?J:I;
                if(Edge!=0&&Edge!=3)continue;
                const double S=Edge?1.:-1.;
                const double Width=Axis?DX:DY;
                const FVector Out=Axis?FVector(0,S,0):FVector(S,0,0);
                const FVector Along=Axis?FVector::ForwardVector:FVector::RightVector;
                const FVector Side=Out*((Axis?DY:DX)*.5-11);
                auto Strip=[&](double U,double H,double W,double Depth,double Height,int Mat,float HP)
                {
                    Add(Side+Along*U+FVector(0,0,H),Axis?FVector(W,Depth,Height):FVector(Depth,W,Height),Mat,HP);
                };
                Strip(0,43,Width,20,86,0,75);
                Strip(0,206,Width-6,8,240,Floors==1?1:2,22);
                for(int M=-1;M<=1;++M)Strip(M*(Width*.5-5),206,9,22,240,3,44);
                Strip(0,306,Width,22,26,3,44);
            }
            if(Floors==1)
            {
                Add({0,0,456},{DX, DY-2,14},3,52,EPart::Envelope,165);
                Add({DX*.5-6,0,451},{12,DY-2,182},1,44);
                Add({DX*.5-6,0,543},{24,DY-2,12},0,35);
            }
        }
        UpdatePlinth();
        RebuildFixed();
    }

    static bool Touch(int A,int B)
    {
        return FMath::Abs(A%4-B%4)+FMath::Abs((A/4)%4-(B/4)%4)+FMath::Abs(A/16-B/16)==1;
    }

    // 先由基础向上认定连续的柱，再从屋面向下递推反力。板仅能跨过一格缺柱。
    using FLostMask=TArray<uint8,TInlineAllocator<256>>;
    TArray<int32> Unsupported(double& Worst,bool& Bearing,FLostMask& Removed) const
    {
        TRACE_CPUPROFILER_EVENT_SCOPE(CantonServiceSupport);
        TArray<int32> Lost;
        Removed.Reset();
        Removed.SetNumZeroed(Bays.Num());
        auto Lose=[&](int I)
        {
            if(!Removed[I]){Removed[I]=1;Lost.Add(I);}
        };
        Worst=1.;
        Bearing=false;
        const double Full=(Bays.Num()/16+1)*1.47;
        double BearingFactor[16]={};
        TArray<uint8,TInlineAllocator<256>> Supported;
        TArray<double,TInlineAllocator<256>> Weight;
        Supported.SetNumZeroed(Bays.Num());
        Weight.SetNumZeroed(Bays.Num());
        for(int I:Fixed.Cells)
        {
            const auto& B=Bays[I];
            Weight[I]=B.Mass()/9.;
            if(I<16)
            {
                const auto Pad=Foot(I);
                BearingFactor[I]=Pad.Capacity;
                if(Lot&&Pad.Cover>0.&&Pad.Cover<1.)
                    UE_LOG(LogTemp,Display,TEXT("Canton pad site=%d pier=%d cover=%.4f bearing=%.4f centroid=%s"),
                        Lot->X,I,Pad.Cover,Pad.Capacity,*Pad.Center.ToString());
                // If even the local storey overloads this footing, any
                // vertical load must already be carried through neighbours.
                Supported[I]=Full*B.Column()*Pad.Capacity>=Weight[I]&&B.Column()>0.;
                Bearing|=Supported[I]!=0;
            }
            else Supported[I]=B.Column()>0&&Supported[I-16]&&Bays[I-16].Deck()>0;
        }
        // Construction and stable RemoveAll keep cells in storey order.
        // Walk each range once, preserving the order of weight additions.
        int32 End=Fixed.Cells.Num();
        while(End>0)
        {
            const int Layer=Fixed.Cells[End-1]/16;
            int32 Begin=End-1;
            while(Begin>0&&Fixed.Cells[Begin-1]/16==Layer)--Begin;
            const TConstArrayView<int32> Floor(Fixed.Cells.GetData()+Begin,End-Begin);
            for(int I:Floor)if(!Supported[I])
            {
                TArray<int32,TInlineAllocator<4>> Neighbors;
                for(int J:{I-4,I-1,I+1,I+4})
                    if(Bays.IsValidIndex(J)&&J/16==Layer&&Supported[J]&&Bays[J].Deck()>0&&Touch(I,J))
                        Neighbors.Add(J);
                const double Limit=Neighbors.Num()*.57*Bays[I].Deck();
                if(!Limit||Weight[I]>Limit)
                {
                    Lose(I);
                    if(Limit>0.)Worst=FMath::Max(Worst,Weight[I]/Limit);
                }
                else for(int J:Neighbors)Weight[J]+=1.35*Weight[I]/Neighbors.Num();
            }
            for(int I:Floor)if(Supported[I])
            {
                const double Limit=Full*Bays[I].Column()*(I<16?BearingFactor[I]:1.);
                if(Weight[I]>Limit)
                {
                    Worst=FMath::Max(Worst,Weight[I]/Limit);
                    Lose(I);
                }
                else if(I>=16)Weight[I-16]+=Weight[I];
            }
            End=Begin;
        }
        for(int I:Fixed.Cells)if(I>=16&&Removed[I-16])Lose(I);
        return Lost;
    }

    // Snapshot exactly the triangle stream a later CompactStanding would
    // submit. Geometry, finish slots and per-member topology never change.
    // The authoritative footprint, HP, render proxy and physics state remain
    // untouched. Predictions can miss or expire without delaying gameplay.
    void PrepareStanding(TFunctionRef<bool(int32,const FMember&)> WillLeave)
    {
        TRACE_CPUPROFILER_EVENT_SCOPE(CantonServicePrepareCook);
        check(IsInGameThread());
        for(auto& Batch:Storeys)
        {
            auto* Mesh=Batch.Draw.Mesh.Get();
            if(!Mesh)continue;
            TArray<const FMember*> Order;
            Order.Reserve(Batch.LiveMembers);
            int32 Counts[4]={};
            for(int32 I:Batch.Draw.Cells)for(const auto& Part:Bays[I].Parts)
            {
                if(Part.HP<=0.f||WillLeave(I,Part))continue;
                Order.Add(&Part);
                ++Counts[Part.Finish];
            }
            if(Order.IsEmpty()||Order.Num()==Batch.LiveMembers)continue;
            if(Batch.Cook&&Batch.Cook->Order==Order&&
                (Batch.Cook->InFlight.IsValid()||Batch.Cook->Finished.IsValid()))continue;

            auto Work=MakeShared<FStandingCook>();
            Batch.Cook=Work;
            Work->Order=MoveTemp(Order);
            auto* Setup=NewObject<UBodySetup>(Mesh);
            Work->InFlight.Reset(Setup);
            // Mirror UProceduralMeshComponent::CreateBodySetupHelper for a
            // non-template component. Keep the real collision data provider
            // as Outer even if this setup is installed on a later frame.
            Setup->BodySetupGuid=FGuid::NewGuid();
            Setup->bGenerateMirroredCollision=false;
            Setup->bDoubleSidedGeometry=true;
            Setup->CollisionTraceFlag=CTF_UseComplexAsSimple;
            const int32 Slots=Mesh->GetNumSections();
            TArray<FProcMeshSection,TInlineAllocator<4>> Snapshot;
            Snapshot.SetNum(Slots);
            for(int32 Mat=0;Mat<Slots;++Mat)
            {
                auto& Target=Snapshot[Mat];
                const auto& Source=*Mesh->GetProcMeshSection(Mat);
                Target.bEnableCollision=Source.bEnableCollision;
                if(!Counts[Mat])continue;
                Target.ProcVertexBuffer.Reserve(Counts[Mat]*24);
                check(Counts[Mat]*36<=Source.ProcIndexBuffer.Num());
                Target.ProcIndexBuffer.Append(Source.ProcIndexBuffer.GetData(),Counts[Mat]*36);
                for(const FMember* Part:Work->Order)if(Part->Finish==Mat)
                {
                    const int32 Src=Part->RenderVertex;
                    check(Src>=0&&Src+24<=Source.ProcVertexBuffer.Num());
                    Target.ProcVertexBuffer.Append(Source.ProcVertexBuffer.GetData()+Src,24);
                }
            }
            // UE 5.9 copies the collision provider synchronously in
            // FCookHelper::FCookHelper, then cooks its private copy on a
            // worker. Expose the snapshot only for that copy on the game
            // thread, without ever calling a mesh setter or publishing it.
            auto Exchange=[&]()
            {
                for(int32 Mat=0;Mat<Slots;++Mat)Swap(*Mesh->GetProcMeshSection(Mat),Snapshot[Mat]);
            };
            Exchange();
            Setup->CreatePhysicsMeshesAsync(FOnAsyncPhysicsCookFinished::CreateLambda([Work](bool Success)
            {
                check(IsInGameThread());
                auto* Body=Work->InFlight.Get();
                if(Success&&Body&&Body->bCreatedPhysicsMeshes&&!Body->bFailedToCreatePhysicsMeshes&&
                    !Body->TriMeshGeometries.IsEmpty())Work->Finished=Body;
                // Weak after completion: an abandoned launch must never
                // retain a level. GC before impact is an ordinary cache miss.
                Work->InFlight.Reset();
            }));
            Exchange();
        }
    }

    UBodySetup* TakeStandingCook(FStoreys& Batch,int32 Count) const
    {
        auto Candidate=MoveTemp(Batch.Cook);
        if(!Candidate||Candidate->Order.Num()!=Count)return nullptr;
        auto* Setup=Candidate->Finished.Get();
        if(!Setup||Setup->GetOuter()!=Batch.Draw.Mesh.Get())return nullptr;
        int32 Index=0;
        for(int32 I:Batch.Draw.Cells)for(const auto& Part:Bays[I].Parts)
            if(Part.HP>0.f&&Candidate->Order[Index++]!=&Part)return nullptr;
        return Setup;
    }

    void RebuildFixed()
    {
        // A glancing blast used to recook all four facades of each affected
        // four-storey band, including the far side of neighbouring buildings.
        // Keep each 2 x 2 bay quadrant independent on detailed street lots.
        // The two low-detail western buildings retain a single page per band.
        constexpr int32 BandSize=4*16;
        const int32 Pages=Lot?4:1;
        const int32 Bands=FMath::DivideAndRoundUp(Bays.Num(),BandSize);
        const bool Initial=Storeys.IsEmpty();
        if(Initial)Storeys.SetNum(Bands*Pages);
        for(auto& Batch:Storeys)Batch.Draw.Cells.Reset();
        for(int32 I:Fixed.Cells)
        {
            const int32 Quadrant=Lot?(I%4)/2+2*((I%16)/8):0;
            Storeys[(I/BandSize)*Pages+Quadrant].Draw.Cells.Add(I);
        }
        const double Start=FPlatformTime::Seconds();
        int32 Changed=0,Cooked=0,WholeBands=0,Reused=0,Prepared=0;
        for(int32 Band=0;Band<Bands;++Band)
        {
            const int32 Before=Changed;
            int32 Remaining=0;
            for(int32 Page=0;Page<Pages;++Page)
            {
                auto& Batch=Storeys[Band*Pages+Page];
                int32 Count=0;
                for(int32 I:Batch.Draw.Cells)
                    for(const auto& Part:Bays[I].Parts)Count+=Part.HP>0.f;
                Remaining+=Count;
                // Fixed members only disappear. No transform, finish or
                // membership can change while the live count stays equal.
                if(Count==Batch.LiveMembers)continue;
                checkSlow(Initial||Count<Batch.LiveMembers);
                Batch.LiveMembers=Count;
                auto* BeforeMesh=Batch.Draw.Mesh.Get();
                auto* Cook=TakeStandingCook(Batch,Count);
                if(Cook)Prepared+=Count;
                if(BeforeMesh&&!Count)Receivers.Remove(TWeakObjectPtr<UPrimitiveComponent>(BeforeMesh));
                Reused+=Rebuild(Batch.Draw,Foundation,false,nullptr,Cook);
                if(!BeforeMesh&&Count)Receivers.Add(TWeakObjectPtr<UPrimitiveComponent>(Batch.Draw.Mesh.Get()));
                ++Changed;
                Cooked+=Count;
            }
            // Count the work a full-band recook would do on this exact hit.
            if(Changed!=Before)WholeBands+=Remaining;
        }
        if(!Initial&&Changed)
            UE_LOG(LogTemp,Display,TEXT("Canton service standing site=%d rebuilt=%d/%d triangles=%d ms=%.2f sameBandTriangles=%d spared=%d reusedMembers=%d preparedTriangles=%d"),
                Lot?Lot->X:0,Changed,Storeys.Num(),Cooked*12,(FPlatformTime::Seconds()-Start)*1000.,
                WholeBands*12,(WholeBands-Cooked)*12,Reused,Prepared*12);
    }

    // Fixed cells keep their original order and can only lose members. Keep
    // the component and its buffers, shift survivors forward once, then use
    // one commit for bounds, triangle collision and rendering.
    int32 CompactStanding(FCluster& Group,UProceduralMeshComponent& Mesh,UBodySetup* Cook)
    {
        TRACE_CPUPROFILER_EVENT_SCOPE(CantonServiceCompact);
        int32 Reused=0,Commit=INDEX_NONE,Faces=MAX_int32;
        bool Sides[2]={};
        for(int32 Mat=0;Mat<Mesh.GetNumSections();++Mat)
        {
            auto& Section=*Mesh.GetProcMeshSection(Mat);
            auto& Vertices=Section.ProcVertexBuffer;
            if(Vertices.IsEmpty())continue;
            int32 Dest=0;
            Section.SectionLocalBox=FBox(ForceInit);
            for(int32 I:Group.Cells)for(auto& Part:Bays[I].Parts)
            {
                if(Part.Finish!=Mat||Part.HP<=0.f)continue;
                const int32 Src=Part.RenderVertex;
                check(Src>=Dest&&Src+24<=Vertices.Num());
                if(Src!=Dest)for(int K=0;K<24;++K)Vertices[Dest+K]=Vertices[Src+K];
                Part.RenderVertex=Dest;
                Dest+=24;
                Section.SectionLocalBox+=Part.Box.ExpandBy(FVector(0,0,FMath::Abs(Part.Rise)*.5));
                ++Reused;
            }
            Vertices.SetNum(Dest,EAllowShrinking::No);
            // Identical box topology makes the existing prefix exact.
            Section.ProcIndexBuffer.SetNum(Dest/24*36,EAllowShrinking::No);
            if(Dest>0)Sides[Finishes[Mat]->IsTwoSided()?1:0]=true;
            if(Dest<Faces){Commit=Mat;Faces=Dest;}
        }
        check(Commit!=INDEX_NONE&&Reused>0);
        auto& Section=*Mesh.GetProcMeshSection(Commit);
        if(Cook)
        {
            // The real topology is now compacted, so request a full render
            // proxy replacement. UpdateMeshSection recomputes LocalBounds
            // without issuing an incompatible vertex-only proxy update or
            // refitting the old body. The fresh collision is live this tick.
            Mesh.MarkRenderStateDirty();
            TArray<FVector> Positions;
            Positions.Reserve(Section.ProcVertexBuffer.Num());
            for(const auto& V:Section.ProcVertexBuffer)Positions.Add(V.Position);
            const bool WasEnabled=Section.bEnableCollision;
            Section.bEnableCollision=false;
            Mesh.UpdateMeshSection(Commit,Positions,{}, {}, {}, {});
            Section.bEnableCollision=WasEnabled;
            Mesh.ProcMeshBodySetup=Cook;
            Mesh.RecreatePhysicsState();
        }
        else
        {
            auto Refresh=MoveTemp(Section);
            Mesh.SetProcMeshSection(Commit,Refresh);
        }
        // The depth merger reuses existing sections. A removed culling mode
        // must not leave a ghost depth batch on the retained shadow proxy.
        if(auto* Shadow=Group.Shadow.Get();Shadow&&Shadow->GetNumSections()>int(Sides[0])+int(Sides[1]))
        {
            Shadow->DestroyComponent();
            Group.Shadow.Reset();
        }
        BatchDebrisShadow(&Mesh,&Group.Shadow);
        return Reused;
    }

    int32 Rebuild(FCluster& Group,const FTransform& Transform,bool Simulate,UProceduralMeshComponent* Parent=nullptr,UBodySetup* Cook=nullptr)
    {
        auto* Previous=Group.Mesh.Get();
        if(Group.Cells.IsEmpty())
        {
            if(Group.Shadow.IsValid())Group.Shadow->DestroyComponent();
            if(Previous)Previous->DestroyComponent();
            Group.Mesh.Reset();
            return 0;
        }
        if(Previous&&!Simulate)return CompactStanding(Group,*Previous,Cook);
        check(!Previous);
        auto* Mesh=NewObject<UProceduralMeshComponent>(&Owner);
        Group.Mesh=Mesh;
        // Intact sections retain the Stone / Glass / Office / Steel slot order.
        // A detached convex hull has no reliable triangle-to-section mapping.
        if(!Simulate)Mesh->ComponentTags.Add(TEXT("CantonServiceFacade"));
        if(Lot)Mesh->ComponentTags.Add(TEXT("CantonAvenue"));
        Mesh->SetGenerateOverlapEvents(false);
        Mesh->bUseComplexAsSimpleCollision=!Simulate;
        Mesh->SetWorldTransform(Transform);
        TArray<TArray<FVector>> Hulls;
        struct FUnitBox
        {
            TArray<FVector> Points,Normals;
            TArray<int32> Indices;
            TArray<int32,TInlineAllocator<8>> Corners;
            FUnitBox()
            {
                TArray<FVector2D> UVs;
                TArray<FProcMeshTangent> Tangents;
                UKismetProceduralMeshLibrary::GenerateBoxMesh(FVector(1.),Points,Indices,Normals,UVs,Tangents);
                for(int32 I=0;I<Points.Num();++I)
                    if(Points.Find(Points[I])==I)Corners.Add(I);
                check(Corners.Num()==8&&Points.Num()==24&&Indices.Num()==36);
            }
        };
        static const FUnitBox TemplateBox;
        const auto& Unit=TemplateBox.Points;
        const auto& Normals=TemplateBox.Normals;
        const auto& Indices=TemplateBox.Indices;
        int32 Reused=0;
        double Mass=0;
        int32 Counts[4]={};
        check(Finishes.Num()==int32(UE_ARRAY_COUNT(Counts)));
        for(int I:Group.Cells)
        {
            const auto& Bay=Bays[I];
            if(Simulate)Mass+=Bay.Mass();
            for(const auto& P:Bay.Parts)if(P.HP>0.f)++Counts[P.Finish];
        }
        // SetProcMeshSection recooks every collision-enabled section on each
        // call. Allocate the slots while empty and fill them before registering.
        // Commit the smallest section last to refresh bounds and cook the full
        // mesh once. No stale collision is exposed to the next trace/solve.
        int32 Last=INDEX_NONE,Commit=INDEX_NONE;
        for(int Mat=0;Mat<Finishes.Num();++Mat)if(Counts[Mat])
        {
            Last=Mat;
            if(Commit==INDEX_NONE||Counts[Mat]<Counts[Commit])Commit=Mat;
        }
        check(Last!=INDEX_NONE);
        Mesh->SetProcMeshSection(Last,FProcMeshSection());
        FProcMeshSection FinalSection;
        const int Address=Lot?FMath::Abs(Lot->X/100)*43:0;
        const int Palette=Lot?CantonStreet::FacadeCode(*Lot)*16:0;
        for(int Mat=0;Mat<=Last;++Mat)
        {
            if(!Counts[Mat])continue;
            auto& Section=Mat==Commit?FinalSection:*Mesh->GetProcMeshSection(Mat);
            Section.bEnableCollision=!Simulate;
            auto& Vertices=Section.ProcVertexBuffer;
            auto& Id=Section.ProcIndexBuffer;
            Vertices.Reserve(Counts[Mat]*Unit.Num());
            Id.Reserve(Counts[Mat]*Indices.Num());
            // Reuse the already baked render page, without keeping a second
            // copy of it. Every box has identical index topology, so the
            // old index prefix addresses the compacted output exactly.
            const auto* Source=Parent?Parent->GetProcMeshSection(Mat):nullptr;
            check(!Parent||Source);
            if(Source)
            {
                const int32 IndexCount=Counts[Mat]*Indices.Num();
                check(IndexCount<=Source->ProcIndexBuffer.Num());
                Id.Append(Source->ProcIndexBuffer.GetData(),IndexCount);
            }
            for(int I:Group.Cells)for(FMember& P:Bays[I].Parts)if(P.HP>0&&P.Finish==Mat)
            {
                const int32 Offset=Vertices.Num();
                const FVector E=P.Box.GetExtent();
                // Re-evaluate contact for the new child size even when its
                // material, normals and room coordinates are inherited.
                const bool SolidPiece=Simulate&&(!Lot||Group.Cells.Num()<=10)&&
                    (!Lot||P.Kind!=EPart::Envelope||(E.Z>48.&&FMath::Max(E.X,E.Y)>65.));
                auto AddHull=[&]()
                {
                    TArray<FVector>& Hull=Hulls.AddDefaulted_GetRef();
                    Hull.Reserve(8);
                    for(int K:TemplateBox.Corners)Hull.Add(Vertices[Offset+K].Position);
                };
                if(Source)
                {
                    check(P.RenderVertex>=0&&P.RenderVertex+Unit.Num()<=Source->ProcVertexBuffer.Num());
                    Vertices.Append(Source->ProcVertexBuffer.GetData()+P.RenderVertex,Unit.Num());
                    Section.SectionLocalBox+=P.Box.ExpandBy(FVector(0,0,FMath::Abs(P.Rise)*.5));
                    P.RenderVertex=Offset;
                    if(SolidPiece)AddHull();
                    ++Reused;
                    continue;
                }
                P.RenderVertex=Offset;
                const FVector C=P.Box.GetCenter();
                const double Gradient=P.Rise/(2.*E.X);
                for(int Index:Indices)Id.Add(Index+Offset);
                // Keep the facade attached to each physical panel, including after release.
                // UV0 is the full face, UV1 is the span in metres and a stable room key.
                const double Room=FMath::Fmod(double(Address+I*37+P.Finish*13+(C.Y<0?29:17)+(C.X<0?59:7)),97.)/97.;
                for(int K=0;K<Unit.Num();++K)
                {
                    FProcMeshVertex& Vertex=Vertices.AddDefaulted_GetRef();
                    const FVector Local=Unit[K]*E;
                    const FVector Face=Normals[K];
                    const bool Top=FMath::Abs(Face.Z)>.5;
                    const bool Side=FMath::Abs(Face.X)>.5;
                    const double Span=(Side?E.Y:E.X)*.02;
                    const double U=Top?Unit[K].X:(Side?Unit[K].Y*Face.X:-Unit[K].X*Face.Y);
                    Vertex.UV0=FVector2D(.5+.5*U,.5+.5*(Top?Unit[K].Y:Unit[K].Z));
                    const bool Header=Mat==3&&E.Z==13.&&!Top&&Span>1.;
                    Vertex.UV1=FVector2D(Span,Header?2.+Room:Room);
                    const double FaceHeight=(Top?E.Y:E.Z)*.02;
                    Vertex.UV2=FVector2D(FaceHeight,Palette+int(P.Detail));
                    const FVector Pos=C+Local+FVector(0,0,Gradient*Local.X);
                    Vertex.Position=Pos;
                    Vertex.Normal=P.Rise==0.?Face:(Face-FVector(Gradient*Face.Z,0,0)).GetSafeNormal();
                    Section.SectionLocalBox+=Pos;
                }
                if(SolidPiece)AddHull();
            }
            if(Simulate&&Mat!=0)
            {
                auto* Detached=Unpowered[Mat].Get();
                if(!Detached)
                {
                    Detached=UMaterialInstanceDynamic::Create(Finishes[Mat],&Owner);
                    Detached->SetScalarParameterValue(TEXT("Power"),0.f);
                    Unpowered[Mat]=Detached;
                }
                Mesh->SetMaterial(Mat,Detached);
            }
            else Mesh->SetMaterial(Mat,Finishes[Mat]);
        }
        Mesh->SetProcMeshSection(Commit,FinalSection);
        if(Simulate&&Lot&&Group.Cells.Num()>10)
        {
            // Lumping a deck and the column underneath into a single
            // convex fills the entire storey. Those invisible walls brace
            // the cantilever against the remaining facade. Keep voids open.
            auto AddBox=[&](const FBox& Box)
            {
                TArray<FVector> Hull;
                Hull.Reserve(8);
                for(int K=0;K<8;++K)Hull.Emplace((K&1)?Box.Max.X:Box.Min.X,
                    (K&2)?Box.Max.Y:Box.Min.Y,(K&4)?Box.Max.Z:Box.Min.Z);
                Hulls.Add(MoveTemp(Hull));
            };
            TBitArray<> Present(false,Bays.Num());
            for(int I:Group.Cells)Present[I]=true;
            for(int I:Group.Cells)
            {
                // Merge only collinear piers, through the intervening 34 cm
                // slab. Each row of intact adjoining panels has its own slab.
                const auto& Bay=Bays[I];
                if(Bay.Column()&&!(I>=16&&Present[I-16]&&Bays[I-16].Column()&&Bays[I-16].Deck()))
                {
                    FBox Pier=Bay.Parts[0].Box;
                    for(int J=I+16;J<Present.Num()&&Present[J]&&Bays[J].Column()&&Bays[J-16].Deck();J+=16)
                        Pier+=Bays[J].Parts[0].Box;
                    AddBox(Pier);
                }
                if(Bay.Deck()&&!(I%4&&Present[I-1]&&Bays[I-1].Deck()))
                {
                    FBox Slab=Bay.Parts[1].Box;
                    for(int J=I+1;J%4&&Present[J]&&Bays[J].Deck();++J)Slab+=Bays[J].Parts[1].Box;
                    AddBox(Slab);
                }
            }
        }
        if(Simulate&&Hulls.IsEmpty())
        {
            for(int I:Group.Cells)
            {
                FBox Remainder(ForceInit);
                for(const auto& P:Bays[I].Parts)if(P.HP>0)Remainder+=P.Box;
                if(!Remainder.IsValid)continue;
                TArray<FVector> Hull;
                for(int K=0;K<8;++K)
                    Hull.Emplace((K&1)?Remainder.Max.X:Remainder.Min.X,
                        (K&2)?Remainder.Max.Y:Remainder.Min.Y,(K&4)?Remainder.Max.Z:Remainder.Min.Z);
                Hulls.Add(MoveTemp(Hull));
            }
        }
        if(Simulate)Mesh->SetCollisionConvexMeshes(Hulls);
        Mesh->SetCollisionProfileName(Simulate?TEXT("PhysicsActor"):TEXT("BlockAllDynamic"));
        Mesh->SetCollisionEnabled(ECollisionEnabled::QueryAndPhysics);
        Mesh->SetCollisionResponseToChannel(ECC_Visibility,ECR_Block);
        Mesh->RegisterComponent();
        BatchDebrisShadow(Mesh,&Group.Shadow);
        if(Simulate)
        {
            Mesh->SetMassOverrideInKg(NAME_None,float(Mass*1000),true);
            Mesh->SetSimulatePhysics(true);
            if(Lot)
            {
                Mesh->SetAngularDamping(.35f);
                Mesh->SetMaxDepenetrationVelocity(NAME_None,155.f);
                UCantonBreakField::Prepare(Owner)->WatchService(Mesh);
            }
        }
        return Reused;
    }

    // A torn slab can still turn on its last intact seam. The lever must
    // point out of the fixed side. Only consider a real neighbouring deck
    // at the same elevation, or a real bearing under a surviving column.
    void MakePivot(FCluster& Group,const FVector& Center)
    {
        if(Group.Cells.Num()<2||!Lot)return;
        TBitArray<> Standing(false,Bays.Num());
        for(int J:Fixed.Cells)Standing[J]=true;
        FVector Axis=FVector::ZeroVector;
        double Best=0.;
        const FVector Base=Foundation.GetLocation();
        auto TryEdge=[&](int Seat,FVector At,const FVector& Out,double Span,double Strength)
        {
            const double Arm=(Center-At).Dot(Out);
            if(Arm<50.||At.Z>Center.Z+50.||Strength<.04)return;
            const double Height=FMath::Max(0.,At.Z-Base.Z);
            const double Score=Strength*Span*Arm/(Arm+Span)/(1.+Height/360.);
            if(Score<=Best)return;
            Best=Score;
            Axis=FVector::CrossProduct(FVector::UpVector,Out).GetSafeNormal();
            Group.Seat=Seat;
            Group.SeatStrength=Strength;
            Group.Pivot=At;
            // Rotation opens the torn seam across the remaining depth.
            // Wider spans and weakened concrete exhaust that depth sooner.
            Group.TearAngle=FMath::Atan2(34.*Strength,FMath::Max(90.,Span*.28));
        };
        for(int I:Group.Cells)
        {
            if(Bays[I].Deck())for(int J:{I-4,I-1,I+1,I+4})
            {
                if(!Bays.IsValidIndex(J)||!Standing[J]||I/16!=J/16||!Touch(I,J)||!Bays[J].Deck())continue;
                const FVector A=Bays[I].Parts[1].Box.GetCenter(),B=Bays[J].Parts[1].Box.GetCenter();
                const FVector Out=(A-B).GetSafeNormal2D();
                TryEdge(J,Base+(A+B)*.5,Out,FMath::Abs(Out.X)>.5?HalfBay.Y*2.:HalfBay.X*2.,
                    FMath::Min(Bays[I].Deck(),Bays[J].Deck()));
            }
            if(!Bays[I].Column())continue;
            FVector At=Base+Bays[I].Parts[0].Box.GetCenter();
            At.Z=Base.Z+(I/16)*360.;
            double Strength=Bays[I].Column();
            if(I<16)
            {
                const FFoot Pad=Foot(I);
                At=Pad.Center;
                Strength*=Pad.Capacity;
            }
            else if(!Standing[I-16]||!Bays[I-16].Deck())continue;
            else Strength*=Bays[I-16].Deck();
            const FVector Out=(Center-At).GetSafeNormal2D();
            TryEdge(I-16,At,Out,69.,Strength);
        }
        if(Best<=0.)return;
        auto* Joint=NewObject<UPhysicsConstraintComponent>(&Owner);
        Joint->RegisterComponent();
        Joint->SetWorldLocationAndRotation(Group.Pivot,Axis.Rotation());
        Joint->SetProjectionEnabled(false);
        Joint->SetAngularSwing1Limit(ACM_Locked,0.f);
        Joint->SetAngularSwing2Limit(ACM_Locked,0.f);
        Joint->SetAngularTwistLimit(ACM_Free,0.f);
        Joint->SetConstrainedComponents(Group.Mesh.Get(),NAME_None,nullptr,NAME_None);
        Group.Pin=Joint;
        UE_LOG(LogTemp,Display,TEXT("Canton seam bind site=%d body=%s seat=%d point=%s axis=%s yield=%.2f bays=%d"),
            Lot->X,*Group.Mesh->GetName(),Group.Seat,*Group.Pivot.ToString(),*Axis.ToString(),
            FMath::RadiansToDegrees(Group.TearAngle),Group.Cells.Num());
    }

    void Unpin(FCluster& Group,const TCHAR* Reason)
    {
        auto* Joint=Group.Pin.Get();
        if(!Joint)return;
        auto* Body=Group.Mesh.Get();
        UE_LOG(LogTemp,Display,TEXT("Canton seam release site=%d body=%s reason=%s age=%.3f tilt=%.2f speed=%.1f"),
            Lot->X,*GetNameSafe(Body),Reason,Group.Age,
            Body?FMath::RadiansToDegrees(Body->GetComponentQuat().GetAngle()):0.,
            Body?Body->GetPhysicsLinearVelocity().Size():0.);
        Joint->BreakConstraint();
        Joint->DestroyComponent();
        Group.Pin.Reset();
        if(Body)Body->WakeAllRigidBodies();
    }

    void TestPivot(FCluster& Group,UPrimitiveComponent& Body,float Dt)
    {
        if(!Group.Pin.IsValid())return;
        double Capacity=0.;
        if(Group.Seat<0)
        {
            const auto Pad=Foot(Group.Seat+16);
            const FVector Axis=Group.Pin->GetForwardVector();
            const double Drift=FVector::CrossProduct(Pad.Center-Group.Pivot,Axis).Size();
            if(Drift<=Bays[Group.Seat+16].Parts[0].Box.GetExtent().X)
                Capacity=Pad.Capacity*Bays[Group.Seat+16].Column();
        }
        else if(Fixed.Cells.Contains(Group.Seat))Capacity=Bays[Group.Seat].Deck();
        const double Reserve=FMath::Min(1.,Capacity/Group.SeatStrength);
        // A blocked hinge still carries reaction even when its angle is
        // almost zero. Accumulate irreversible slip only above its rating.
        // Do not use age to tear a hinge that actually has enough support.
        FVector Force(0.),Torque(0.);
        Group.Pin->GetConstraintForce(Force,Torque);
        const double Arm=FMath::Max(69.,FMath::Min(HalfBay.X,HalfBay.Y));
        const double Load=FMath::Max(Force.Size(),Torque.Size()/Arm);
        const double Rating=(Group.Seat<0?145.:42.)*1000.*FMath::Abs(Owner.GetWorld()->GetGravityZ())*Capacity;
        const double Ratio=Load/FMath::Max(1.,Rating);
        Group.Yielded+=Dt*FMath::Clamp(Ratio-1.,0.,3.)*1.8;
        if(Capacity<.04)Unpin(Group,TEXT("seat"));
        else if(Group.Yielded>=1.)
        {
            UE_LOG(LogTemp,Display,TEXT("Canton joint overload site=%d seat=%d ratio=%.2f slip=%.3f"),
                Lot->X,Group.Seat,Ratio,Group.Yielded);
            Unpin(Group,TEXT("reaction"));
        }
        else if(Body.GetComponentQuat().AngularDistance(Foundation.GetRotation())>=Group.TearAngle*Reserve)
            Unpin(Group,TEXT("bend"));
    }

    void DiscardMissing(int Index)
    {
        auto& Group=Loose[Index];
        Unpin(Group,TEXT("removed"));
        if(Group.Shadow.IsValid())Group.Shadow->DestroyComponent();
        Loose.RemoveAtSwap(Index);
    }

    void RefreshSections(FCluster& Group) const
    {
        if(!Lot||Group.Cells.Num()<3)return;
        struct FLevel
        {
            double Mass=0.,Moment=0.,Links=0.;
            FVector First=FVector::ZeroVector;
        };
        TArray<FLevel,TInlineAllocator<16>> Floors;
        Floors.SetNum(Bays.Num()/16);
        TBitArray<> Present(false,Bays.Num());
        for(int I:Group.Cells)Present[I]=true;
        double Total=0.,First=0.;
        for(int I:Group.Cells)
        {
            const auto& Bay=Bays[I];
            auto& F=Floors[I/16];
            const double M=Bay.Mass();
            const double Z=Bay.Parts[1].Box.GetCenter().Z;
            F.Mass+=M;
            F.Moment+=M*Z;
            Total+=M;
            First+=M*Z;
            if(I<16||!Present[I-16])continue;
            const double Bond=FMath::Min(Bay.Column(),Bays[I-16].Deck());
            F.Links+=Bond;
            F.First+=Bay.Parts[0].Box.GetCenter()*Bond;
        }
        double Lower=0.,Moment=0.;
        int Next=0;
        for(int K=1;K<Floors.Num();++K)
        {
            Lower+=Floors[K-1].Mass;
            Moment+=Floors[K-1].Moment;
            const double Upper=Total-Lower;
            const auto& F=Floors[K];
            if(F.Links<=0.||Lower<=0.||Upper<=0.)continue;
            const double Gap=(First-Moment)/Upper-Moment/Lower;
            const double Cracks=Group.Sections.IsValidIndex(Next)&&Group.Sections[Next].Level==K?
                Group.Sections[Next].Damage:0.;
            FSectionLoad Joint{K,F.Links,Lower*Upper/Total,Gap,F.First/F.Links,Cracks};
            if(Group.Sections.IsValidIndex(Next))Group.Sections[Next]=Joint;
            else Group.Sections.Add(Joint);
            ++Next;
        }
        Group.Sections.SetNum(Next,EAllowShrinking::No);
    }

    void Release(TArray<int32> Lost,const FTransform& Basis,FVector Hit,FVector Velocity,FVector Spin,FVector PriorCenter,
                 bool GravityOnly=false,int Generation=0,UProceduralMeshComponent* Parent=nullptr)
    {
        if(Lost.IsEmpty())return;
        // Split using only the six neighbouring grid slots. No quadratic
        // searches through unassigned members during cascading failures.
        TBitArray<> Pending(false,Bays.Num());
        for(int I:Lost)Pending[I]=Bays[I].Alive();
        while(!Lost.IsEmpty())
        {
            const int Root=Lost.Pop(EAllowShrinking::No);
            if(!Pending[Root])continue;
            Pending[Root]=false;
            FCluster Group;
            Group.Generation=Generation;
            Group.Cells.Add(Root);
            for(int K=0;K<Group.Cells.Num();++K)
            {
                const int I=Group.Cells[K];
                for(int Other:{I+16,I+4,I+1,I-1,I-4,I-16})
                {
                    if(!Bays.IsValidIndex(Other)||!Pending[Other]||!Touch(I,Other))continue;
                    // Both a contact and a bending failure remove the actual
                    // connecting piers before the connectivity pass.
                    const bool Join=I/16==Other/16?Bays[I].Deck()&&Bays[Other].Deck():
                        Bays[FMath::Min(I,Other)].Deck()&&Bays[FMath::Max(I,Other)].Column();
                    if(Join){Group.Cells.Add(Other);Pending[Other]=false;}
                }
            }
            RefreshSections(Group);
            const int Inherited=Rebuild(Group,Basis,true,Parent);
            auto* Mesh=Group.Mesh.Get();
            const FVector COM=Mesh->GetCenterOfMass();
            const double Response=GravityOnly?0.:Lot?1./FMath::Sqrt(double(Group.Cells.Num())):1.;
            const FVector Arm=COM-Hit;
            Group.LastV=Velocity+FVector::CrossProduct(Spin,COM-PriorCenter)+Arm.GetSafeNormal()*(165.*Response);
            Group.LastW=Spin+FVector::CrossProduct(FVector::UpVector,Arm.GetSafeNormal())*(.8*Response);
            if(!Generation&&Basis.Equals(Foundation))MakePivot(Group,COM);
            Mesh->SetPhysicsLinearVelocity(Group.LastV);
            Mesh->SetPhysicsAngularVelocityInRadians(Group.LastW);
            UE_LOG(LogTemp,Display,TEXT("Canton service release bays=%d physics=%d site=%d phase=%d t=%.3f spin=%.3f body=%s parent=%s inherited=%d"),
                Group.Cells.Num(),Mesh->IsSimulatingPhysics(),Lot?Lot->X:0,Generation,Owner.GetWorld()->GetTimeSeconds(),Group.LastW.Size(),
                *Mesh->GetName(),*GetNameSafe(Parent),Inherited);
            Loose.Add(MoveTemp(Group));
        }
    }

    void Emit(TArray<FMember*>& Detached,FVector At,const FTransform& Basis,FVector V,FVector W,
              FVector Center,const TCHAR* Failure=nullptr)
    {
            // Weapon breaks are counted by the plaza. Report every internally
            // crushed member here, before Emit drains the list.
            const bool Crush=Failure!=nullptr;
            if(Crush&&!Detached.IsEmpty())
                UE_LOG(LogTemp,Display,TEXT("Breach 0 faces at %s service members=%d cause=%s"),
                    *At.ToCompactString(),Detached.Num(),Failure);
            // Prioritize the members right at the actual strike when a
            // single blast releases more concrete than Chaos can run live.
            const FVector Local=Basis.InverseTransformPosition(At);
            Detached.Sort([&](const FMember& A,const FMember& B)
            {
                return A.Box.ComputeSquaredDistanceToPoint(Local)<B.Box.ComputeSquaredDistanceToPoint(Local);
            });
            if(Detached.ContainsByPredicate([](const FMember* P){return P->Finish==1||P->Finish==2;}))
                Owner.OnGlassBreak.Broadcast(At);
            for(const FMember* P:Detached)
            {
                const FTransform World=FTransform(P->Box.GetCenter())*Basis;
                const FVector Inherited=V+FVector::CrossProduct(W,World.GetLocation()-Center);
                if(P->Kind==EPart::Envelope)
                {
                    UCantonBreakField::ReleaseCladding(Owner,World,P->Box.GetSize(),P->Finish,At,Inherited,W,Crush);
                    continue;
                }
                const auto Kind=P->Kind==EPart::Column?ECantonMember::Pier:
                    HalfBay.X<250.?ECantonMember::DeckSmall:ECantonMember::DeckLarge;
                UCantonBreakField::Release(Owner,Kind,World,At,Inherited,W,Crush);
            }
            Detached.Reset();
    }

    // Snapshot of static geometry only. Cover and predicted loss are independent of
    // HP above zero. Never pass components or a building into worker tasks.
    struct FProbe
    {
        int Cell,Part;
        FBox Box;
        float Scale;
    };
    struct FPrepared
    {
        struct FRange { int Cell,Part; double Cover; float Loss; };
        FVector Goal;
        double Radius;
        TBitArray<> Slabs;
        TArray<int> Cells;
        TArray<FRange> Ranges;
    };
    TFuture<FPrepared> Preview;
    bool PreparePreview=false;

    void PrepareForecast()
    {
        if(!PreparePreview||!Preview.IsValid()||!Preview.IsReady())return;
        PreparePreview=false;
        const FPrepared& Result=Preview.Get();
        if(Result.Cells!=Fixed.Cells||Result.Slabs!=Shielding(Fixed.Cells))return;
        TSet<const FMember*> Broken;
        for(const auto& Range:Result.Ranges)
        {
            const auto& P=Bays[Range.Cell].Parts[Range.Part];
            if(P.HP>0.f&&Range.Loss>=6.f&&Range.Loss>=P.HP)Broken.Add(&P);
        }
        if(!Broken.IsEmpty())PrepareStanding([&](int32,const FMember& Part){return Broken.Contains(&Part);});
    }

    TBitArray<> Shielding(const TArray<int>& Cells) const
    {
        TBitArray<> Slabs(false,Bays.Num());
        for(int I:Cells)Slabs[I]=Bays[I].Deck()>0.f;
        return Slabs;
    }

    static double CoverPath(const TBitArray<>& Slabs,int I,int Index,int From)
    {
        double Depth=0.;
        for(int K=FMath::Min(From,I/16);K<FMath::Max(From,I/16);++K)
        {
            const int J=K*16+I%16;
            if(Slabs[J]&&(J!=I||Index!=1))Depth+=185.;
        }
        return Depth;
    }

    static double RangeTo(const FBox& Box,const FVector& At,bool Detailed)
    {
        const FVector D=Box.GetClosestPointTo(At)-At;
        return D.Size()+(Detailed?.17*FMath::Abs(D.Y):0.);
    }

    void Forecast(FVector Goal,double Radius)
    {
        if(!Lot||!Storeys.ContainsByPredicate([&](const FStoreys& Batch)
        {
            auto* M=Batch.Draw.Mesh.Get();
            return M&&M->Bounds.GetBox().ComputeSquaredDistanceToPoint(Goal)<=FMath::Square(Radius+1.);
        }))return;
        FPrepared P;
        P.Goal=Foundation.InverseTransformPosition(Goal);
        P.Radius=Radius;
        P.Cells=Fixed.Cells;
        P.Slabs=Shielding(P.Cells);
        TArray<FProbe> Checks;
        for(int I:P.Cells)
        {
            const auto& Parts=Bays[I].Parts;
            for(int J=0;J<Parts.Num();++J)if(Parts[J].HP>0.)
            {
                const auto& Part=Parts[J];
                Checks.Add({I,J,Part.Box.ExpandBy(FVector(0,0,Part.Rise*.5)),Part.Kind==EPart::Deck?179.f:335.f});
            }
        }
        PreparePreview=true;
        Preview=Async(EAsyncExecution::ThreadPool,[Data=MoveTemp(P),Inputs=MoveTemp(Checks)]() mutable
        {
            const int From=FMath::Clamp(FMath::FloorToInt(Data.Goal.Z/360.),0,Data.Slabs.Num()/16-1);
            for(const auto& Q:Inputs)
            {
                const double Distance=RangeTo(Q.Box,Data.Goal,true);
                if(Distance>Data.Radius+2.)continue;
                const double Cover=CoverPath(Data.Slabs,Q.Cell,Q.Part,From);
                // One centimetre of position error changes the range by
                // at most 1.17 cm. Keep two cm of guard even at grazing hits.
                if(Distance+Cover<=Data.Radius*(1.-6./Q.Scale)+2.)
                    Data.Ranges.Add({Q.Cell,Q.Part,Cover,float(Q.Scale*(1.-(Distance+Cover)/Data.Radius))});
            }
            return MoveTemp(Data);
        });
    }

    int Strike(FVector At,float Radius)
    {
        int Broken=0;
        TArray<FMember*> Detached;
        FVector PressurePoint=FVector::ZeroVector;
        double Pressure=0.;
        auto Affect=[&](FCluster& Group,const FVector& Origin)
        {
            bool Changed=false;
            Pressure=0.;
            const auto Slabs=Shielding(Group.Cells);
            const int From=FMath::Clamp(FMath::FloorToInt(Origin.Z/360.),0,Bays.Num()/16-1);
            auto Apply=[&](FMember& P,double Depth)
            {
                if(P.HP<=0.f)return;
                const FBox Bounds=P.Box.ExpandBy(FVector(0,0,P.Rise*.5));
                const double Distance=RangeTo(Bounds,Origin,Lot!=nullptr)+Depth;
                const float Loss=(P.Kind==EPart::Deck?179.f:335.f)*(1.-Distance/Radius);
                if(Loss<6.f)return;
                Changed=true;
                if(&Group!=&Fixed)
                {
                    const double Force=1.-Distance/Radius;
                    if(Force>Pressure)
                    {
                        Pressure=Force;
                        PressurePoint=Bounds.GetClosestPointTo(Origin);
                    }
                }
                if(P.HP<=Loss){++Broken;Detached.Add(&P);}
                else P.HP-=Loss;
            };
            bool Ready=false;
            if(&Group==&Fixed&&Preview.IsValid()&&Preview.IsReady())
            {
                const FPrepared& Predicted=Preview.Get();
                Ready=Predicted.Radius==Radius&&Predicted.Cells==Group.Cells&&Predicted.Slabs==Slabs&&
                    FVector::DistSquared(Predicted.Goal,Origin)<=1.&&
                    FMath::Clamp(FMath::FloorToInt(Predicted.Goal.Z/360.),0,Bays.Num()/16-1)==From;
                if(Ready)for(const auto& Q:Predicted.Ranges)Apply(Bays[Q.Cell].Parts[Q.Part],Q.Cover);
                UE_LOG(LogTemp,Display,TEXT("Canton forecast site=%d used=%d candidates=%d delta=%.4f"),Lot->X,
                    Ready,Predicted.Ranges.Num(),FVector::Distance(Predicted.Goal,Origin));
            }
            if(!Ready)for(int I:Group.Cells)
            {
                auto& Parts=Bays[I].Parts;
                for(int J=0;J<Parts.Num();++J)if(Parts[J].HP>0.)
                    Apply(Parts[J],Lot?CoverPath(Slabs,I,J,From):0.);
            }
            // Commit only after all rays have been evaluated against the
            // same building, so shielding doesn't depend on iteration order.
            for(FMember* P:Detached)P->HP=0.f;
            return Changed;
        };
        for(int I=Loose.Num()-1;I>=0;--I)
        {
            auto* M=Loose[I].Mesh.Get();
            if(!M){DiscardMissing(I);continue;}
            if(M->Bounds.GetBox().ComputeSquaredDistanceToPoint(At)>Radius*Radius)continue;
            const FTransform T=M->GetComponentTransform();
            const int Before=Broken;
            if(!Affect(Loose[I],T.InverseTransformPosition(At)))continue;
            if(Broken==Before)
            {
                // Even a glancing shot that does not detach a panel delivers
                // momentum at the exposed surface. Let Chaos compute torque.
                RefreshSections(Loose[I]);
                const FVector Point=T.TransformPosition(PressurePoint);
                const FVector Out=(Point-At).GetSafeNormal();
                const FVector Axis=Out.IsNearlyZero()?(M->GetCenterOfMass()-At).GetSafeNormal():Out;
                const double J=Pressure*FMath::Min(80000.,double(M->GetMass()))*310.;
                M->AddImpulseAtLocation(Axis*J,Point);
                UE_LOG(LogTemp,Display,TEXT("Canton rubble strike site=%d bays=%d impulse=%.0f at=%s"),
                    Lot?Lot->X:0,Loose[I].Cells.Num(),Axis.Size()*J,*Point.ToString());
                continue;
            }
            const FVector V=M->GetPhysicsLinearVelocity(),W=M->GetPhysicsAngularVelocityInRadians(),Center=M->GetCenterOfMass();
            Unpin(Loose[I],TEXT("strike"));
            auto Lost=MoveTemp(Loose[I].Cells);
            const int Generation=Loose[I].Generation+1;
            if(Loose[I].Shadow.IsValid())Loose[I].Shadow->DestroyComponent();
            M->UnregisterComponent();
            Loose.RemoveAtSwap(I);
            Release(MoveTemp(Lost),T,At,V,W,Center,false,Generation,M);
            M->DestroyComponent();
            Emit(Detached,At,T,V,W,Center);
        }
        if(!Storeys.ContainsByPredicate([&](const FStoreys& Batch)
        {
            auto* M=Batch.Draw.Mesh.Get();
            return M&&M->Bounds.GetBox().ComputeSquaredDistanceToPoint(At)<=Radius*Radius;
        }))return Broken;
        const int Before=Broken;
        PreparePreview=false;
        if(!Affect(Fixed,Foundation.InverseTransformPosition(At)))return Broken;
        Rebalance(At,Broken!=Before);
        UpdateMap();
        Emit(Detached,At,Foundation,FVector::ZeroVector,FVector::ZeroVector,At);
        return Broken;
    }

    void Rebalance(FVector At,bool Damage,bool Due=false,bool Contact=false)
    {
        if(Fixed.Cells.IsEmpty())return;
        double Ratio=1.;
        bool Bearing=false;
        FLostMask Removed;
        auto Lost=Unsupported(Ratio,Bearing,Removed);
        if(Lot&&Bearing&&!Due&&!Lost.IsEmpty())
        {
            // Only standing parts can wait for the next load transfer.
            // Blast holes and their query/collision meshes change immediately.
            int Carrying=0;
            for(int I:Lost)if(Bays[I].Alive())++Carrying;
            if(Carrying)
            {
                const bool NewTransfer=SettleIn<=0.||Damage;
                const double Delay=FMath::Clamp(.22/FMath::Sqrt(Ratio),.055,.22);
                if(SettleIn<=0.)
                    Owner.OnStructureStress.Broadcast(At,float(FMath::Clamp(.25+FMath::Loge(Ratio)*.35,.25,1.)));
                if(SettleIn<=0.||Damage)PendingHit=At;
                PendingBlast|=Damage&&!Contact;
                SettleIn=SettleIn>0.?FMath::Min(SettleIn,Delay):Delay;
                if(Damage)
                {
                    Fixed.Cells.RemoveAll([&](int I){return !Bays[I].Alive();});
                    RebuildFixed();
                    UpdateMap();
                }
                // A new hit or seat failure can supersede this prediction.
                // TakeStandingCook validates every live member at release.
                if(NewTransfer)PrepareStanding([&](int32 I,const FMember&){return Removed[I]!=0;});
                UE_LOG(LogTemp,Display,TEXT("Canton load pending site=%d bays=%d delay=%.12f ratio=%.2f"),Lot->X,Carrying,SettleIn,Ratio);
                return;
            }
        }
        const bool Blast=(Damage&&!Contact)||PendingBlast;
        PendingBlast=false;
        SettleIn=0.;
        if(!Damage&&Lost.IsEmpty())return;
        Fixed.Cells.RemoveAll([&](int I){return Removed[I]||!Bays[I].Alive();});
        // Losing an overloaded pier can remove a neighbour's only load path.
        // Each pass removes at least one cell, so no iteration limit is needed.
        while(!Lot&&!Fixed.Cells.IsEmpty())
        {
            auto More=Unsupported(Ratio,Bearing,Removed);
            if(More.IsEmpty())break;
            Fixed.Cells.RemoveAll([&](int I){return Removed[I]!=0;});
            Lost.Append(More);
        }
        RebuildFixed();
        UpdateMap();
        if(!Blast)UE_LOG(LogTemp,Display,TEXT("Canton footing loss location=%s bays=%d"),*Foundation.GetLocation().ToCompactString(),Lost.Num());
        if(Lot&&!Lost.IsEmpty()&&!Fixed.Cells.IsEmpty())
        {
            LastLoss=FVector::ZeroVector;
            for(int I:Lost)LastLoss+=Foundation.TransformPosition(Bays[I].Parts[0].Box.GetCenter());
            LastLoss/=Lost.Num();
            // Reaction transfer follows the changing live span. A fresh
            // weapon or soil change can supersede this check at any time.
            Redistribution=.19*FMath::Sqrt((HalfBay.X+HalfBay.Y)/550.);
        }
        Release(MoveTemp(Lost),Foundation,At,FVector::ZeroVector,FVector::ZeroVector,At,!Blast);
    }

    int Sever(TArray<int32>& Span,const TBitArray<>& Present,int Plane,double Rack,
              TArray<FMember*>& Crushed)
    {
        int Severed=0;
        for(int I:Span)if(I/16==Plane&&Present[I-16]&&Bays[I-16].Deck()&&Bays[I].Column())
        {
            auto& Pier=Bays[I].Parts[0];
            Pier.HP=0.f;
            Crushed.Add(&Pier);
            ++Severed;
            for(auto& P:Bays[I].Parts)if(P.HP>0.f&&(P.Finish==1||P.Finish==2))
            {
                P.HP=FMath::Max(0.f,P.HP-float(32.*Rack));
                if(P.HP<=0.f)Crushed.Add(&P);
            }
        }
        Span.RemoveAll([&](int I){return !Bays[I].Alive();});
        return Severed;
    }

    // Reaction of a tipping, still partly supported stack, measured in the
    // COM frame. Ballistic translation contributes no load. Turning about a
    // horizontal axis also pulls the two halves apart along the columns.
    // Reduced mass vanishes at both ends of the span; capacity comes from
    // surviving connections, so damage can move the buckle off centre.
    bool Flexure(int Index,float Dt,const FVector& V,const FVector& W)
    {
        auto& Group=Loose[Index];
        if(Group.Sections.IsEmpty()||Dt<=0.f)return false;
        auto* Body=Group.Mesh.Get();
        if(!Body->IsAnyRigidBodyAwake()){Group.SupportG=0.;return false;}
        const double G=FMath::Abs(Owner.GetWorld()->GetGravityZ());
        if(G<1.)return false;
        const FVector Up=Body->GetComponentQuat().GetAxisZ();
        const double Reaction=FMath::Clamp(1.+(V.Z-Group.LastV.Z)/(G*Dt),0.,2.);
        Group.SupportG+=(Reaction-Group.SupportG)*(1.-FMath::Exp(-double(Dt)/.08));
        const double Lateral=Group.SupportG*Up.Size2D();
        const double Spin2=FVector::CrossProduct(W,Up).SizeSquared();
        const FSectionLoad* Failed=nullptr;
        const FSectionLoad* Warning=nullptr;
        double Peak=0.;
        for(auto& S:Group.Sections)
        {
            // Game calibration in tonne-force and centimetres. Each pier
            // has lateral capacity over a storey and a weaker tensile joint.
            const double Share=S.ReducedMass/S.Links;
            const double Bending=Share*Lateral*(S.Span*.5)/(15.5*326.);
            const double Opening=Share*Spin2*S.Span/(G*18.);
            const double Ratio=Bending+Opening;
            if(Ratio<=1.)continue;
            const double Before=S.Damage;
            S.Damage+=Dt*FMath::Min(14.,(Ratio-1.)*5.);
            if(Before<.35&&S.Damage>=.35&&(!Warning||S.Damage>Warning->Damage))Warning=&S;
            if(S.Damage>=1.&&Ratio>Peak){Peak=Ratio;Failed=&S;}
        }
        if(!Failed)
        {
            if(Warning)
                Owner.OnStructureStress.Broadcast(Body->GetComponentTransform().TransformPosition(Warning->Local),
                    float(FMath::Clamp(Warning->Damage,.35,.95)));
            return false;
        }
        const FTransform Basis=Body->GetComponentTransform();
        const FVector Center=Body->GetCenterOfMass();
        const FVector At=Basis.TransformPosition(Failed->Local);
        const int Plane=Failed->Level;
        const double LinkStrength=Failed->Links,Mass=Failed->ReducedMass,Span=Failed->Span;
        const int Count=Group.Cells.Num();
        const int Generation=Group.Generation+1;
        const FName ParentBody=Body->GetFName();
        const double Tilt=FMath::RadiansToDegrees(FMath::Acos(FMath::Clamp(Up.Z,-1.,1.)));
        const double Support=Group.SupportG;
        TBitArray<> Present(false,Bays.Num());
        for(int I:Group.Cells)Present[I]=true;
        TArray<FMember*> Crushed;
        const int Piers=Sever(Group.Cells,Present,Plane,FMath::Min(1.,Peak*.7),Crushed);
        check(Piers>0);
        const int Empty=Count-Group.Cells.Num();
        auto Lost=MoveTemp(Group.Cells);
        Unpin(Group,TEXT("flexure"));
        if(Group.Shadow.IsValid())Group.Shadow->DestroyComponent();
        // Retire collision before releasing children. Keep the CPU vertex
        // buffers alive only until every child has copied its own members.
        Body->UnregisterComponent();
        Loose.RemoveAtSwap(Index);
        const int Start=Loose.Num();
        Release(MoveTemp(Lost),Basis,At,V,W,Center,true,Generation,Body);
        Body->DestroyComponent();
        int Remaining=0,Largest=0;
        for(int J=Start;J<Loose.Num();++J)
        {
            Remaining+=Loose[J].Cells.Num();
            Largest=FMath::Max(Largest,Loose[J].Cells.Num());
        }
        ensureAlwaysMsgf(Remaining+Empty==Count&&Largest<Count,TEXT("Invalid flexural separation"));
        UE_LOG(LogTemp,Display,TEXT("Canton flexure site=%d phase=%d t=%.3f level=%d tilt=%.3f supportG=%.5f omega=%.5f demand=%.5f piers=%d bays=%d children=%d largest=%d remaining=%d empty=%d z=%.1f links=%.6f reducedT=%.4f span=%.3f gravity=%.2f body=%s crushed=%d"),
            Lot->X,Generation,Owner.GetWorld()->GetTimeSeconds(),Plane,Tilt,Support,FMath::Sqrt(Spin2),Peak,
            Piers,Count,Loose.Num()-Start,Largest,Remaining,Empty,At.Z,LinkStrength,Mass,Span,G,*ParentBody.ToString(),Crushed.Num());
        Owner.OnStructureTear.Broadcast(At,float(FMath::Min(1.,.2+.075*Piers)));
        Emit(Crushed,At,Basis,V,W,Center,TEXT("flexure"));
        return true;
    }

    // A wall landing on its side carries a transverse impulse across the
    // slab-to-pier joints. Test the net section of each surviving floor.
    // Tonnes * cm/s times 10 gives N*s. The resistance below is a gameplay
    // approximation for one 69 cm pier, scaled by the remaining joint HP.
    void ShearStorey(TArray<int32>& Span,const FTransform& Basis,const FVector& Local,
                       const CantonFracture::FServiceContact& Hit,double BodyMass,TArray<FMember*>& Crushed)
    {
        if(Span.Num()<2)return;
        const FVector LocalN=Basis.InverseTransformVectorNoScale(Hit.Normal);
        const double Transverse=Hit.Impulse*LocalN.Size2D()/FMath::Max(1.,BodyMass);
        if(Transverse<25.)return;
        const int Levels=Bays.Num()/16;
        TBitArray<> Present(false,Bays.Num());
        TArray<double,TInlineAllocator<24>> Mass,Links;
        Mass.SetNumZeroed(Levels);
        Links.SetNumZeroed(Levels);
        double Total=0.;
        for(int I:Span)
        {
            Present[I]=true;
            const double M=Bays[I].Mass();
            Mass[I/16]+=M;
            Total+=M;
        }
        for(int I:Span)if(I>=16&&Present[I-16])
            Links[I/16]+=FMath::Min(Bays[I].Column(),Bays[I-16].Deck());
        double Lower=0.,Peak=1.;
        int Plane=INDEX_NONE;
        for(int K=1;K<Levels;++K)
        {
            Lower+=Mass[K-1];
            if(Links[K]<=0.)continue;
            // The impulse travels from the contact side into the far mass.
            // Only the smaller of the transmitted impulse and the shear
            // sustainable by the two inertial halves can cross this joint.
            const double Far=Local.Z<K*360.?Total-Lower:Lower;
            const double Reduced=Lower*(Total-Lower)/Total;
            const double Demand=10.*Transverse*FMath::Min(Far,2.*Reduced);
            const double Ratio=Demand/(38500.*Links[K]);
            if(Ratio>Peak){Peak=Ratio;Plane=K;}
        }
        if(Plane==INDEX_NONE)return;
        const int Severed=Sever(Span,Present,Plane,FMath::Clamp((Peak-1.)*.65,0.,1.),Crushed);
        FVector Seam=Local;
        Seam.Z=Plane*360.;
        Owner.OnStructureTear.Broadcast(Basis.TransformPosition(Seam),float(FMath::Min(1.,.2+.075*Severed)));
        UE_LOG(LogTemp,Display,TEXT("Canton floor shear site=%d level=%d piers=%d demand=%.3f lateral=%.1f"),
            Lot->X,Plane,Severed,Peak,Transverse);
    }

    // Split in the moving local frame, only at a measured hard contact.
    // A wedge close to the reaction shears away from the remaining shell.
    // Child bodies inherit the velocity at their own new centre of mass.
    bool CrushAt(int Index,const CantonFracture::FServiceContact& Hit,double Closing)
    {
        auto& Group=Loose[Index];
        auto* Body=Group.Mesh.Get();
        const FTransform Basis=Body->GetComponentTransform();
        const FVector Center=Body->GetCenterOfMass();
        const FVector Local=Basis.InverseTransformPosition(Hit.Point);
        const FVector V=Body->GetPhysicsLinearVelocity();
        const FVector W=Body->GetPhysicsAngularVelocityInRadians();
        const FVector Axis=Basis.InverseTransformVectorNoScale((Center-Hit.Point).GetSafeNormal());
        double Lo=DBL_MAX,Hi=-DBL_MAX;
        for(int I:Group.Cells)
        {
            const double D=Axis.Dot(Bays[I].Parts[0].Box.GetCenter()-Local);
            Lo=FMath::Min(Lo,D);Hi=FMath::Max(Hi,D);
        }
        const double Radius=FMath::Clamp(Closing*.39,135.,520.);
        const double Plane=Lo+FMath::Min((Hi-Lo)*.47,FMath::Max(Radius,(Hi-Lo)*.22));
        TArray<int32> Toe,Back;
        TArray<FMember*> Crushed;
        for(int I:Group.Cells)
        {
            const double D=Axis.Dot(Bays[I].Parts[0].Box.GetCenter()-Local);
            auto& Region=D<=Plane?Toe:Back;
            for(FMember& P:Bays[I].Parts)if(P.HP>0.f)
            {
                const double Reach=P.Kind==EPart::Envelope?Radius*1.45:Radius;
                if(P.Box.ComputeSquaredDistanceToPoint(Local)>Reach*Reach)continue;
                P.HP=0.f;
                Crushed.Add(&P);
            }
            if(Bays[I].Alive())Region.Add(I);
        }
        ShearStorey(Back,Basis,Local,Hit,Body->GetMass(),Crushed);
        if(Crushed.IsEmpty()&&(Toe.IsEmpty()||Back.IsEmpty()))return false;
        const int Generation=Group.Generation+1;
        const FName ParentBody=Body->GetFName();
        const int Before=Group.Cells.Num();
        const int Empty=Before-Toe.Num()-Back.Num();
        const double Bottom=Body->Bounds.GetBox().Min.Z;
        const double SpeedZ=V.Z;
        const double Age=Group.Age;
        const double Tilt=FMath::RadiansToDegrees(FMath::Acos(FMath::Clamp(Basis.GetRotation().GetAxisZ().Z,-1.,1.)));
        Unpin(Group,TEXT("contact"));
        if(Group.Shadow.IsValid())Group.Shadow->DestroyComponent();
        // Retire collision before releasing children. Keep the CPU vertex
        // buffers alive only until every child has copied its own members.
        Body->UnregisterComponent();
        Loose.RemoveAtSwap(Index);
        const int Pieces=Loose.Num();
        Release(MoveTemp(Toe),Basis,Hit.Point,V*.68,W*.66,Center,true,Generation,Body);
        Release(MoveTemp(Back),Basis,Hit.Point,V,W,Center,true,Generation,Body);
        Body->DestroyComponent();
        int Remaining=0;
        for(int Child=Pieces;Child<Loose.Num();++Child)Remaining+=Loose[Child].Cells.Num();
        ensureAlwaysMsgf(Remaining+Empty==Before,TEXT("Service impact lost a surviving bay"));
        UE_LOG(LogTemp,Display,TEXT("Canton bearing impact site=%d phase=%d t=%.3f age=%.3f tilt=%.2f speed=%.1f impulse=%.0f bays=%d children=%d crushed=%d remaining=%d empty=%d other=%s surface=%s z=%.1f bottom=%.1f vz=%.1f body=%s"),
            Lot->X,Generation,Owner.GetWorld()->GetTimeSeconds(),Age,Tilt,Closing,Hit.Impulse,Before,Loose.Num()-Pieces,Crushed.Num(),Remaining,Empty,
            *Hit.Struck.ToString(),*Hit.Surface.ToString(),Hit.Point.Z,Bottom,SpeedZ,*ParentBody.ToString());
        if(!Crushed.IsEmpty())Emit(Crushed,Hit.Point,Basis,V*.56,W*.54,Center,TEXT("contact"));
        return true;
    }

    // Receiving decks are evaluated only after every incoming velocity
    // has been sampled. Never modify the scene during a Chaos hit callback.
    void ResolveLoads(float Dt)
    {
        if(Fixed.Cells.IsEmpty()||Dt<=0.f)return;
        TRACE_CPUPROFILER_EVENT_SCOPE(CantonServiceLoads);
        auto* Field=UCantonBreakField::Prepare(Owner);
        struct FDamage
        {
            FMember* Part;
            double Blow,Pressure,Limit;
            FVector Point;
        };
        TArray<FDamage,TInlineAllocator<16>> Damage;
        TMap<FMember*,int32,TInlineSetAllocator<16>> ByPart;
        double MaxEnergy=0.,MaxTonnes=0.;
        for(const auto& Load:Field->Loads)
        {
            if(!Receivers.Contains(Load.Hit.Receiver)||!Load.Hit.Receiver.IsValid())continue;
            const auto& Hit=Load.Hit;
            const FVector Point=Foundation.InverseTransformPosition(Hit.Point);
            // J [kg cm/s] * approach speed [cm/s] -> kJ. During sustained
            // compression estimate the equivalent supported mass instead.
            const double Energy=.5*Hit.Impulse*Load.Closing/1.e7;
            const double Tonnes=Hit.Impulse/(1000.*FMath::Max(1.,double(Dt)*FMath::Abs(Owner.GetWorld()->GetGravityZ())));
            const bool Blow=Load.Closing>85.;
            const double Radius=Blow?FMath::Clamp(36.+FMath::Sqrt(Energy)*3.4,38.,235.):55.;
            MaxEnergy=FMath::Max(MaxEnergy,Energy);
            MaxTonnes=FMath::Max(MaxTonnes,Tonnes);
            // Pages only identify the receiving building. A seam is not a
            // material boundary. Adjacent panels share the same contact load.
            const double Radius2=Radius*Radius;
            for(int I:Fixed.Cells)
            {
                auto& Bay=Bays[I];
                if(Bay.Bounds.ComputeSquaredDistanceToPoint(Point)>Radius2)continue;
                for(auto& P:Bay.Parts)
                {
                    if(P.HP<=0.f)continue;
                    const double D2=P.Box.ComputeSquaredDistanceToPoint(Point);
                    if(D2>Radius2)continue;
                    const double R=FMath::Sqrt(D2);
                    if(R>=Radius)continue;
                    const double Limit=P.Kind==EPart::Deck?42.:P.Kind==EPart::Column?145.:9.;
                    const double Falloff=1.-R/Radius;
                    const double Loss=Blow?FMath::Min(240.,Energy*36./Limit)*Falloff:0.;
                    const double Pressure=Blow?0.:Tonnes*Falloff;
                    if(Loss<.01&&Pressure<=0.)continue;
                    // Look up by member but always emit in first-contact order.
                    int32& Index=ByPart.FindOrAdd(&P,INDEX_NONE);
                    if(Index==INDEX_NONE)Index=Damage.Add({&P,Loss,Pressure,Limit,Hit.Point});
                    else
                    {
                        Damage[Index].Blow+=Loss;
                        Damage[Index].Pressure+=Pressure;
                    }
                }
            }
        }
        if(Damage.IsEmpty())return;
        TArray<FMember*> Crushed;
        FVector At=Damage[0].Point;
        bool Structural=false;
        int Beams=0;
        for(const auto& D:Damage)
        {
            auto& P=*D.Part;
            const double Excess=FMath::Max(0.,D.Pressure/D.Limit-1.);
            const double Loss=D.Blow+FMath::Min(310.,90.*Excess)*Dt;
            if(Loss<.01)continue;
            P.HP=FMath::Max(0.f,P.HP-float(Loss));
            Structural|=P.Kind!=EPart::Envelope;
            if(P.HP>0.f)continue;
            if(P.Kind!=EPart::Envelope)++Beams;
            Crushed.Add(&P);
            At=D.Point;
        }
        if(Structural||!Crushed.IsEmpty())Rebalance(At,!Crushed.IsEmpty(),false,true);
        if(Structural)UpdateMap();
        if(Crushed.IsEmpty())return;
        UE_LOG(LogTemp,Display,TEXT("Canton receiver site=%d at=%s energyKJ=%.2f loadT=%.2f broken=%d structural=%d"),
            Lot->X,*At.ToString(),MaxEnergy,MaxTonnes,Crushed.Num(),Beams);
        Emit(Crushed,At,Foundation,FVector::ZeroVector,FVector::ZeroVector,At,TEXT("contact"));
    }

    void AfterSolve(float Dt)
    {
        DustCooldown=FMath::Max(0.,DustCooldown-Dt);
        if(!Loose.IsEmpty())
        {
            auto* Field=UCantonBreakField::Prepare(Owner);
            for(int I=Loose.Num()-1;I>=0;--I)
            {
                auto& Group=Loose[I];
                auto* Body=Group.Mesh.Get();
                if(!Body){DiscardMissing(I);continue;}
                Group.Age+=Dt;
                TestPivot(Group,*Body,Dt);
#if !UE_BUILD_SHIPPING
                if(Group.Cells.Num()>24&&FMath::FloorToInt(Group.Age*5.)!=FMath::FloorToInt((Group.Age-Dt)*5.))
                {
                    const double Tilt=FMath::RadiansToDegrees(FMath::Acos(FMath::Clamp(Body->GetComponentQuat().GetAxisZ().Z,-1.,1.)));
                    UE_LOG(LogTemp,Display,TEXT("Canton stack site=%d age=%.2f bays=%d height=%.1f tilt=%.2f speed=%.2f awake=%d"),
                        Lot->X,Group.Age,Group.Cells.Num(),Body->GetCenterOfMass().Z,Tilt,Body->GetPhysicsLinearVelocity().Size(),Body->IsAnyRigidBodyAwake());
                }
#endif
                if(Group.Age>.08)for(const auto& Bearing:Field->Bearing(Body))
                {
                    const FVector Incoming=Group.LastV+FVector::CrossProduct(Group.LastW,Bearing.Point-Body->GetCenterOfMass());
                    const double Approach=FMath::Max(0.,(Bearing.Relative-Incoming).Dot(Bearing.Normal));
                    Field->Loads.Add({Bearing,Approach});
                }
                const auto* Hit=Field->Contact(Body);
                if(Hit&&Group.Age>.115)
                {
                    const FVector Incoming=Group.LastV+FVector::CrossProduct(Group.LastW,Hit->Point-Body->GetCenterOfMass());
                    const double Closing=(Hit->Relative-Incoming).Dot(Hit->Normal);
                    const double Delta=Hit->Impulse/FMath::Max(1.,double(Body->GetMass()));
                    if(Closing>170.&&Delta>18.&&DustCooldown<=0.)
                    {
                        DustCooldown=.16;
                        UCantonCollapseFX::Impact(Owner,Hit->Point,Hit->Normal,Incoming-Hit->Relative,Hit->Impulse,ECantonImpact::Concrete);
                        Owner.OnRubbleImpact.Broadcast(Hit->Point);
                    }
                    // Require a fresh energetic blow. Every accepted fracture
                    // destroys material or reduces the size of each child, so
                    // a large stack can still break on hitting the street.
                    // Single bays cannot split into smaller *groups*, but
                    // high-energy impacts still crush the members they hit.
                    const bool Hard=Group.Cells.Num()==1?Closing>740.&&Delta>160.:
                        Closing>255.+FMath::Min(Group.Generation,3)*96.&&Delta>32.;
                    if(Hard&&CrushAt(I,*Hit,Closing))continue;
                }
                const FVector V=Body->GetPhysicsLinearVelocity(),W=Body->GetPhysicsAngularVelocityInRadians();
                if(Flexure(I,Dt,V,W))continue;
                Group.LastV=V;
                Group.LastW=W;
            }
        }
    }

    void Settle(float Dt)
    {
        PrepareForecast();
        if(SettleIn>0.)
        {
            SettleIn-=Dt;
            if(SettleIn<=0.)Rebalance(PendingHit,false,true);
        }
        else if(Redistribution>0.)
        {
            Redistribution-=Dt;
            if(Redistribution<=0.)Rebalance(LastLoss,false);
        }
    }
};

void ACantonPlaza::CheckFootings()
{
    for(auto& Building:ServiceBuildings)
    {
        bool Affected=false;
        for(int I=QueuedCutCount;I<Voids.Num();++I)
        {
            const auto& Cut=Voids[I];
            if(Building->Footprint.ComputeSquaredDistanceToPoint(FVector(Cut))<=FMath::Square(Cut.W))
            {
                Affected=true;
                break;
            }
        }
        if(!Affected)continue;
        Building->UpdatePlinth();
        Building->Rebalance(Building->Foundation.GetLocation(),false);
    }
    if(!TowerDrop)SolveSupports();
}

bool ACantonPlaza::BuildServiceBuildings()
{
    for(const TCHAR* Finish:{TEXT("Stone"),TEXT("Glass"),TEXT("Office"),TEXT("Steel")})
    {
        const FString Path=FString::Printf(TEXT("/Game/Finish/Materials/MI_Service%s.MI_Service%s"),Finish,Finish);
        auto* Mat=LoadObject<UMaterialInterface>(nullptr,*Path);
        if(!Mat){UE_LOG(LogTemp,Error,TEXT("Missing service building finish %s"),*Path);return false;}
        ServiceFinishes.Add(Mat);
    }
    auto Add=[&](int U,int V,int Levels,int Width,int Depth)
    {
        const FVector Base((U-632)*54.925,(V-710)*54.925,-344.5);
        ServiceBuildings.Add(MakeShared<FCantonServiceBuilding>(*this,ServiceFinishes,Base,Levels,Width*25.,Depth*25.));
    };
    Add(432,646,1,16,11);
    Add(417,781,2,26,21);
    for(const auto& Site:CantonStreet::Lots)
    {
        FVector Base(Site.X,Site.Front-Site.Facing*Site.Depth()*.5,0.);
        const FVector Limit(Site.Width()*.5+50.,Site.Depth()*.5+50.,0.);
        Base.Z=FMath::Max(Grade(Base-Limit),Grade(Base+Limit))+24.;
        ServiceBuildings.Add(MakeShared<FCantonServiceBuilding>(*this,ServiceFinishes,
            Base,Site.Floors,Site.Width()*.25,Site.Depth()*.25,&Site));
        auto* Field=UCantonBreakField::Prepare(*this);
        Field->AfterSolve.AddSP(ServiceBuildings.Last().ToSharedRef(),&FCantonServiceBuilding::AfterSolve);
        Field->ResolveLoads.AddSP(ServiceBuildings.Last().ToSharedRef(),&FCantonServiceBuilding::ResolveLoads);
        Field->Settle.AddSP(ServiceBuildings.Last().ToSharedRef(),&FCantonServiceBuilding::Settle);
    }
    UE_LOG(LogTemp,Display,TEXT("Canton south avenue live buildings=%d"),ServiceBuildings.Num()-2);
    return true;
}

void ACantonPlaza::PrepareServiceHit(FVector Goal,float Radius)
{
    for(auto& Building:ServiceBuildings)Building->Forecast(Goal,Radius);
}

// Query the members drawn by the street observer. A large moving group's
// collision hulls intentionally omit the envelope, so a visibility trace
// through those hulls alone can look straight through a fallen facade.
// One bit per finite sightline. Called only when acquiring an impact shot.
uint32 ACantonPlaza::StreetFacadeMask(const FVector& Eye,TConstArrayView<FVector> Ends) const
{
    constexpr int32 MaxRays=9;
    check(Ends.Num()<=MaxRays);
    const uint32 All=(1u<<Ends.Num())-1u;
    uint32 Mask=0;
    FBox Window(ForceInit);
    Window+=Eye;
    for(const FVector& End:Ends)Window+=End;
    auto Crosses=[](const FBox& Box,const FVector& From,const FVector& To)
    {
        return Box.IsInsideOrOn(From)||FMath::LineBoxIntersection(Box,From,To,To-From);
    };
    for(const auto& Building:ServiceBuildings)
    {
        if(!Building->Lot)continue;
        auto TestGroup=[&](const FCantonServiceBuilding::FCluster& Group)
        {
            const auto* Mesh=Group.Mesh.Get();
            if(!Mesh||!Mesh->IsRegistered()||!Mesh->IsVisible()||Mesh->bHiddenInGame)return;
            const FBox WorldBounds=Mesh->Bounds.GetBox();
            if(!Window.Intersect(WorldBounds))return;
            const FTransform& Basis=Mesh->GetComponentTransform();
            const FVector From=Basis.InverseTransformPosition(Eye);
            for(int32 Ray=0;Ray<Ends.Num();++Ray)
            {
                const uint32 Bit=1u<<Ray;
                if((Mask&Bit)||!Crosses(WorldBounds,Eye,Ends[Ray]))continue;
                const FVector To=Basis.InverseTransformPosition(Ends[Ray]);
                for(int32 Index:Group.Cells)
                {
                    const auto& Bay=Building->Bays[Index];
                    if(!Crosses(Bay.Bounds,From,To))continue;
                    for(const auto& Part:Bay.Parts)
                    {
                        if(Part.HP<=0.f)continue;
                        FVector A=From,B=To;
                        if(Part.Rise!=0.)
                        {
                            // Undo the shear used by Rebuild for inclined members.
                            const double X=Part.Box.GetCenter().X;
                            const double Slope=Part.Rise/Part.Box.GetSize().X;
                            A.Z-=(A.X-X)*Slope;
                            B.Z-=(B.X-X)*Slope;
                        }
                        if(!Crosses(Part.Box,A,B))continue;
                        Mask|=Bit;
                        break;
                    }
                    if(Mask&Bit)break;
                }
            }
        };
        for(const auto& Page:Building->Storeys)if(Page.LiveMembers)TestGroup(Page.Draw);
        for(const auto& Group:Building->Loose)TestGroup(Group);
        if(Mask==All)break;
    }
    return Mask;
}

int32 ACantonPlaza::BreakServiceBuildings(FVector At,float Radius)
{
    int32 Broken=0;
    for(auto& Building:ServiceBuildings)Broken+=Building->Strike(At,Radius);
    return Broken;
}

int32 ACantonPlaza::LiveServiceBodies() const
{
    int32 Count=0;
    for(const auto& Building:ServiceBuildings)for(const auto& Group:Building->Loose)
        if(Group.Mesh.IsValid()&&Group.Mesh->IsSimulatingPhysics())++Count;
    return Count;
}

void ACantonPlaza::VisitMapCells(TFunctionRef<void(FVector2D Center,FVector2D Half,float Damage)> Visit) const
{
    for(const auto& Building:ServiceBuildings)
    {
        const auto& B=*Building;
        for(int I=0;I<16;++I)
        {
            const FVector Center=B.Foundation.TransformPosition(B.Bays[I].Parts[1].Box.GetCenter());
            Visit(FVector2D(Center.X,Center.Y),B.HalfBay,B.MapDamage[I]);
        }
    }
}
