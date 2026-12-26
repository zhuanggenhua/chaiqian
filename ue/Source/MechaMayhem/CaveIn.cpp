#include "CantonBattle.h"
#include "CantonArena.h"
#include "CantonCrater.h"
#include "CantonSoilSweep.h"
#include "CantonBreakField.h"
#include "Components/StaticMeshComponent.h"
#include "Engine/World.h"
#include "Materials/MaterialInterface.h"
#include "ProceduralMeshComponent.h"
#include "Presentation/CollapseFX.h"

namespace CantonCave
{
    struct FInterval { double Begin,End; };
    using FPassages=TArray<FInterval,TInlineAllocator<16>>;

    // Exact line/sphere intervals, including overlap chains. Terrain jobs may still
    // be cooking, so a stale collision mesh cannot settle a roof or admit a blast.
    void Passages(TConstArrayView<FVector4> Holes,FVector Origin,FVector Axis,double Length,FPassages& Air)
    {
        Air.Reset();
        for(const auto& Hole:Holes)
        {
            const FVector Delta=FVector(Hole)-Origin;
            const double D=Delta.Dot(Axis);
            if(D+Hole.W<=0||D-Hole.W>=Length)continue;
            const double H2=Hole.W*Hole.W-Delta.SizeSquared()+D*D;
            if(H2<=0)continue;
            const double H=FMath::Sqrt(H2);
            if(D+H>0&&D-H<Length)Air.Add({FMath::Max(0.,D-H),FMath::Min(Length,D+H)});
        }
        Air.Sort([](const FInterval& A,const FInterval& B){return A.Begin<B.Begin;});
        int32 Write=0;
        for(const auto I:Air)
        {
            if(Write&&I.Begin<=Air[Write-1].End)
                Air[Write-1].End=FMath::Max(Air[Write-1].End,I.End);
            else Air[Write++]=I;
        }
        Air.SetNum(Write,EAllowShrinking::No);
    }

    // A rim near the strike can still carry the slab. Measure clear span on
    // both sides in four directions in the *existing* cavity below it.
    double Span(TConstArrayView<FVector4> Holes,FVector Below)
    {
        FPassages Air;
        double Reach=4400.;
        for(int I=0;I<8;++I)
        {
            Passages(Holes,Below,FVector::ForwardVector.RotateAngleAxis(I*45.,FVector::UpVector),Reach,Air);
            if(Air.IsEmpty()||Air[0].Begin>0)return 0;
            Reach=Air[0].End;
        }
        return 2.*Reach;
    }

    // Small faceted chunks use the same cut-rock material as the exposed shaft.
    // A swept sphere per moving chunk is the contact proxy, never the blast area.
    UProceduralMeshComponent* MakeChunk(ACantonPlaza* Owner,UMaterialInterface* Surface,FVector Origin,double Radius,int Seed)
    {
        auto* Mesh=NewObject<UProceduralMeshComponent>(Owner);
        Mesh->SetCollisionEnabled(ECollisionEnabled::NoCollision);
        Mesh->SetGenerateOverlapEvents(false);
        Mesh->SetVisibility(false);
        Mesh->RegisterComponent();
        Mesh->SetWorldLocation(Origin);
        TArray<FVector> V,N;
        TArray<int32> Triangles;
        TArray<FVector2D> UV;
        auto Face=[&](FVector A,FVector B,FVector C)
        {
            FVector Normal=FVector::CrossProduct(C-A,B-A).GetSafeNormal();
            if(Normal.Dot(A)<0){Swap(B,C);Normal=-Normal;}
            for(const auto& P:{A,B,C})
            {
                Triangles.Add(V.Add(P));
                N.Add(Normal);
                UV.Emplace((P.X+P.Z)*.001,(P.Y-P.Z)*.001);
            }
        };
        FRandomStream Rng(7919+Seed*31);
        constexpr int Sides=7;
        FVector Hi[Sides],Lo[Sides];
        for(int I=0;I<Sides;++I)
        {
            const FVector Out=FVector::ForwardVector.RotateAngleAxis(I*360./Sides,FVector::UpVector);
            Hi[I]=(Out*Rng.FRandRange(.70f,.99f)+FVector::UpVector*Rng.FRandRange(.29f,.62f))*Radius;
            Lo[I]=(Out*Rng.FRandRange(.69f,.96f)-FVector::UpVector*Rng.FRandRange(.31f,.68f))*Radius;
        }
        for(int I=0;I<Sides;++I)
        {
            const int J=(I+1)%Sides;
            Face(Hi[I],Hi[J],Lo[I]);Face(Hi[J],Lo[J],Lo[I]);
            Face(Hi[I],Hi[J],FVector(.16,-.13,.91)*Radius);
            Face(Lo[I],Lo[J],FVector(-.12,.08,-.96)*Radius);
        }
        Mesh->CreateMeshSection(0,V,Triangles,N,UV,{},{},false);
        Mesh->SetMaterial(0,Surface);
        return Mesh;
    }
}

// Clip each rock interval separately. An opening may cross several
// overlapping tunnel cuts, with a thin solid sill between two tunnels.
static bool FirstSolid(const ACantonPlaza& Plaza,TConstArrayView<FVector4> Voids,
    FVector From,FVector Dir,double Length,double Pad,double& Distance)
{
    using namespace CantonCave;
    FPassages Air;
    Passages(Voids,From,Dir,Length,Air);
    auto Inside=[&](double T)
    {
        const FVector P=From+Dir*T;
        return CantonArena::Inside(P)&&P.Z<Plaza.Grade(P)-(Pad>0?.1:0.);
    };
    auto Buried=[&](double A,double B)
    {
        if(B<=A)return false;
        const int32 Steps=FMath::Max(1,FMath::CeilToInt((B-A)/50.));
        double Lo=A;
        for(int I=0;I<=Steps;++I)
        {
            double Hi=A+(B-A)*I/Steps;
            if(!Inside(Hi)){Lo=Hi;continue;}
            // Occlusion only needs a yes/no answer. Flight needs the first
            // surface along the chord, even on a tile seam or between cooks.
            if(Pad==0)while(Hi-Lo>.001)
            {
                const double Mid=.5*(Lo+Hi);
                if(Inside(Mid))Hi=Mid;else Lo=Mid;
            }
            Distance=Hi;
            return true;
        }
        return false;
    };
    double Next=Pad;
    for(const auto& I:Air)
    {
        if(Buried(Next,FMath::Min(I.Begin,Length-Pad)))return true;
        Next=FMath::Max(Next,I.End);
        if(Next>=Length-Pad)return false;
    }
    return Buried(Next,Length-Pad);
}

bool ACantonPlaza::SoilBlocks(FVector From,FVector To) const
{
    const double Length=FVector::Distance(From,To);
    if(Length<1)return false;
    double Distance;
    // Half-cell tolerance at a blast or a target. Never pad internal cuts.
    return FirstSolid(*this,Voids,From,(To-From)/Length,Length,FMath::Min(110.,Length*.45),Distance);
}

bool CantonCave::SweepSoil(const ACantonPlaza& City,const FVector& From,const FVector& To,
                           FVector& Point,FVector& Normal)
{
    const double Limit=FVector::Distance(From,To);
    if(Limit<.001)return false;
    const FVector Dir=(To-From)/Limit;
    const auto Voids=City.CutsSince(0);
    // Grade is nonpositive before sculpting. SurfaceHeight allows +24 m.
    if(FMath::Min(From.Z,To.Z)>2400.||FMath::Max(From.Z,To.Z)<=CantonArena::Lava)return false;
    double Distance;
    if(!FirstSolid(City,Voids,From,Dir,Limit,0.,Distance))return false;

    Point=From+Dir*Distance;
    const FVector DX(1,0,0),DY(0,1,0);
    Normal=FVector(City.Grade(Point-DX)-City.Grade(Point+DX),City.Grade(Point-DY)-City.Grade(Point+DY),2).GetSafeNormal();
    for(const auto& Cut:Voids)
    {
        const FVector In=FVector(Cut)-Point;
        if(FMath::Abs(In.Size()-Cut.W)<.01){Normal=In.GetSafeNormal();break;}
    }
    return true;
}

bool ACantonPlaza::TraceWeapon(FHitResult& Hit,FVector From,FVector To,FCollisionQueryParams& Query)
{
    // Keep the nearest physical shield, armor, building or debris hit.
    // Use the same live volume as excavation for the terrain itself.
    bool Object=false;
    while(GetWorld()->LineTraceSingleByChannel(Hit,From,To,ECC_Visibility,Query))
    {
        auto* Mesh=Hit.GetComponent();
        if(!Mesh||!Mesh->ComponentHasTag(TEXT("CantonSoil"))){Object=true;break;}
        Query.AddIgnoredComponent(Mesh);
    }
    const double Travel=FVector::Distance(From,To);
    const double Limit=Object?Travel*Hit.Time:Travel;
    if(Limit<.001)return Object;
    const FVector Dir=(To-From)/Travel;
    const FVector End=From+Dir*Limit;
    FVector Point,Normal;
    if(!CantonCave::SweepSoil(*this,From,End,Point,Normal))return Object;
    const double Distance=FVector::Distance(From,Point);
    if(Object&&Distance>=Limit-.01)return true;
    Hit=FHitResult(this,nullptr,Point,Normal);
    Hit.bBlockingHit=true;
    Hit.TraceStart=From;
    Hit.TraceEnd=To;
    Hit.Distance=Distance;
    Hit.Time=Distance/Travel;
    return true;
}

void ACantonPlaza::Excavate(FVector At,float Radius)
{
    const int32 Previous=Voids.Num();
    ExcavateRaw(At,Radius);
    if(!bConfigured||Previous==Voids.Num())return;
    ResolveSupport(At,Radius,Previous,false);
    CheckStreetSupport(At,Radius);
}

void ACantonPlaza::StrikeSurface(FVector Contact,float ImpulseRadius,FVector Incoming,float Radius,float Lift)
{
    const FVector At=Contact+FVector(0,0,Lift);
    const int32 Previous=Voids.Num();
    const int32 OldMounds=Sculpt.Num();
    // The bearing solver needs this hit's voids before it checks the pads.
    // Wake earlier debris exactly once, before emitting the new paving.
    const bool Dig=bConfigured&&Radius>0.f&&At.Z+Radius>CantonArena::Lava&&CantonArena::Margin(At)>=-Radius;
    const float Reach=Dig?CantonCrater::BreakGround(*this,At,Radius,Incoming):0.f;
    Fracture(Contact,ImpulseRadius);
    if(Previous==Voids.Num())return;
    const auto Delta=MakeArrayView(Voids).RightChop(Previous);
    if(FMath::Abs(At.Z-Grade(At))<Radius+2400.)
        UCantonBreakField::EjectPaving(*this,At,Radius,Incoming,int32(CantonCrater::SiteSeed(At,Radius)),
            MakeArrayView(Voids).Left(Previous),Delta,MakeArrayView(Sculpt).Left(OldMounds));
    ResolveSupport(At,Reach,Previous,true);
    CheckStreetSupport(At,Reach);
}

void ACantonPlaza::ResolveSupport(FVector At,float Radius,int32 Previous,bool Strike)
{
    using namespace CantonCave;
    // Examine the final *union*, not the nominal blast sphere. Only the
    // connected void below a remaining slab contributes to its free span.
    // An isolated cut beneath a still-intact road can now cause failure too.
    TArray<FVector4,TInlineAllocator<32>> Nearby;
    for(const auto& V:Voids)
        if(FVector::DistSquared2D(At,FVector(V))<=FMath::Square(Radius+4400.+V.W))Nearby.Add(V);
    const int32 Last=Voids.Num();
    FPassages Air;
    double Worst=1.,Thickness=0.,Width=0.,Priority=0.;
    FVector Center=FVector::ZeroVector;
    auto Probe=[&](const FVector& P)
    {
        if(CantonArena::Margin(P)<300.)return;
        const double Surface=Grade(P);
        Passages(Nearby,FVector(P.X,P.Y,Surface),-FVector::UpVector,Surface-CantonArena::Lava,Air);
        double Upper=Surface;
        for(const auto& Void:Air)
        {
            const double Low=Surface-Void.Begin;
            const double High=Upper;
            Upper=Surface-Void.End;
            const double Depth=High-Low;
            if(Depth<=1.||Depth*14400.>=8800.*8800.)continue;
            bool Fresh=false;
            for(int32 I=Previous;I<Last&&!Fresh;++I)
            {
                const auto& V=Voids[I];
                const double D=V.W*V.W-FVector::DistSquared2D(P,FVector(V));
                if(D<=0.)continue;
                const double Half=FMath::Sqrt(D);
                Fresh=FMath::Abs(V.Z+Half-Low)<.1||FMath::Abs(V.Z-Half-High)<.1;
            }
            if(!Fresh)continue;
            const double Under=Low-FMath::Min(1600.,(Void.End-Void.Begin)*.4);
            const double Clear=FMath::Min(CantonArena::Margin(P)*2.,Span(Nearby,FVector(P.X,P.Y,Under)));
            // Self-weight bending demand scales as span squared / thickness.
            // 144 m is the tuned strength-to-weight length of this rock.
            const double Demand=Clear*Clear/(14400.*Depth);
            if(Clear<600.||Demand<=1.)continue;
            // Prioritise the area that can fail together: a paper-thin
            // flake at the lip must not mask a collapsing tunnel ceiling.
            const double Score=Clear*Clear*FMath::Min(2.,Demand);
            if(Score<=Priority)continue;
            Priority=Score;
            Worst=Demand;
            Width=Clear;
            Thickness=Depth;
            Center=FVector(P.X,P.Y,.5*(High+Low));
        }
    };
    Probe(At);
    for(int32 I=0;I<8;++I)
    {
        const FVector Dir=FVector::ForwardVector.RotateAngleAxis(I*45.,FVector::UpVector);
        Probe(At+Dir*(Radius*.42));
        Probe(At+Dir*(Radius*.77));
    }
    // Offset scars and their tips can cut the last ligament away well off-axis.
    if(Strike)for(int32 I=Previous+1;I<Last;++I)Probe(FVector(Voids[I]));
    if(Worst<=1.)return;

    const double Opening=FMath::Min3(1340.,.21*Width,.66*Radius);
    const double Spall=FMath::Sqrt(.25*Thickness*Thickness+Opening*Opening);
    // Every fragment starts inside remaining solid, not in the impact void.
    // Store source positions before adding another cut (which may move Voids).
    TArray<FVector,TInlineAllocator<7>> Sites;
    double Chunk=FMath::Min(.31*Opening,.42*Thickness);
    for(const auto& V:Nearby)
        Chunk=FMath::Min(Chunk,.87*(FVector::Dist(Center,FVector(V))-V.W));
    if(Chunk<=0.)return;
    FRandomStream Breaks{int32(CantonCrater::SiteSeed(Center,float(Opening)))};
    for(int I=0;I<7;++I)
    {
        const double Radial=Breaks.FRandRange(.61f,.73f)*Opening;
        const FVector P=I==0?Center:Center+FVector(Radial,0,0)
            .RotateAngleAxis((I-1)*60.+Breaks.FRandRange(-9.f,9.f),FVector::UpVector);
        if(CantonArena::Margin(P)<Chunk||P.Z+Chunk>Grade(P))continue;
        if(Voids.ContainsByPredicate([&](const FVector4& Cut)
            {return FVector::DistSquared(P,FVector(Cut))<FMath::Square(Cut.W+Chunk);}))continue;
        Sites.Add(P);
    }
    if(Sites.IsEmpty())return;
    const int32 BeforeRelease=Voids.Num();
    ExcavateRaw(Center,float(Spall));
    if(Voids.Num()==BeforeRelease)return;
    for(int32 I=0;I<3;++I)
    {
        const FVector Offset=FVector(Opening*.83,0.,0.).RotateAngleAxis(
            I*120.+Breaks.FRandRange(-35.f,35.f),FVector::UpVector);
        ExcavateRaw(Center+Offset,float(FMath::Sqrt(.25*Thickness*Thickness+
            FMath::Square(Opening*Breaks.FRandRange(.32f,.64f)))));
    }
    for(int I=0;I<Sites.Num();++I)
    {
        const float R=float(Chunk*(1.-.055*(I%3)));
        auto* Mesh=MakeChunk(this,Rock,Sites[I],R,I);
        FallingRocks.Add(FCantonFallingRock{Mesh,Sites[I],R,0,Voids.Num()});
    }
    OnRubbleImpact.Broadcast(Center);
    UE_LOG(LogTemp,Display,TEXT("CaveIn release at=%s thickness=%.1f span=%.1f demand=%.2f pieces=%d"),
        *Center.ToCompactString(),Thickness,Width,Worst,Sites.Num());
}

void ACantonPlaza::FallRocks(float Dt)
{
    const double Gravity=-GetWorld()->GetGravityZ();
    for(int I=FallingRocks.Num()-1;I>=0;--I)
    {
        auto& Piece=FallingRocks[I];
        if(Piece.ReleaseCut)continue;
        auto* Mesh=Piece.Mesh.Get();
        if(!Mesh){FallingRocks.RemoveAtSwap(I);continue;}
        const FVector Start=Mesh->GetComponentLocation();
        Piece.Age+=Dt;
        FVector End=Piece.Origin-FVector::UpVector*(.5*Gravity*Piece.Age*Piece.Age);
        const double Radius=Piece.Radius*.94;
        // Only the connected interval under this rock can be traversed.
        const double Floor=FloorBelow(Start)+Radius;
        const bool Grounded=End.Z<=Floor;
        if(Grounded)End.Z=Floor;
        FCollisionQueryParams Query(SCENE_QUERY_STAT(CaveRock),true);
        FHitResult Hit;
        bool Block=false;
        while(GetWorld()->SweepSingleByChannel(Hit,Start,End,FQuat::Identity,ECC_Visibility,
            FCollisionShape::MakeSphere(float(Radius)),Query))
        {
            auto* C=Hit.GetComponent();
            if(!C||!C->ComponentHasTag(TEXT("CantonSoil"))){Block=true;break;}
            // Ignore only stale tile collision; the exact floor was clipped above.
            Query.AddIgnoredComponent(C);
        }
        Mesh->SetWorldLocationAndRotation(Block?Hit.Location:End,FRotator(Piece.Age*31,Piece.Age*19,Piece.Age*43));
        if(!Block&&!Grounded)continue;
        const FVector At=Block?Hit.ImpactPoint:End-FVector::UpVector*Radius;
        const double Fall=FMath::Max(0.,Piece.Origin.Z-(Block?Hit.Location.Z:End.Z));
        const float Speed=float(FMath::Sqrt(2.*Gravity*Fall));
        auto* Unit=Block?Cast<AMechPawn>(Hit.GetActor()):nullptr;
        auto* Contact=Hit.GetComponent();
        if(Unit&&Contact&&Contact->ComponentTags.Num()&&Speed>0)
        {
            const FName Joint=Contact->ComponentTags[0];
            const auto* Part=Unit->Frame().Parts.Find(Joint);
            if(Part&&!Part->Detached&&!SoilBlocks(Start,At))
            {
                UE_LOG(LogTemp,Display,TEXT("CaveIn contact at=%s part=%s time=%.3f speed=%.1f"),
                    *At.ToCompactString(),*Joint.ToString(),Piece.Age,Speed);
                OnRockHit.Broadcast(Unit,Joint,At,Speed);
            }
        }
        OnRubbleImpact.Broadcast(At);
        UCantonCollapseFX::Impact(*this,At,Block?Hit.ImpactNormal:FVector::UpVector,-FVector::UpVector*Speed,
            4.19*FMath::Pow(Radius*.01,3.)*2400.*Speed,Unit?ECantonImpact::Steel:ECantonImpact::Ground);
        Mesh->DestroyComponent();
        FallingRocks.RemoveAtSwap(I);
    }
}
