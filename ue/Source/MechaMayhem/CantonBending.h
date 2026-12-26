#pragma once

#include "CantonBattle.h"
#include "CantonTower.h"
#include "PhysicsEngine/PhysicsConstraintComponent.h"
#include "ProceduralMeshComponent.h"

// Residual columns share a compression sample in plan. Track the lowest
// actual underside of the falling shell above each sample, never a timer
// or an authored collapse angle. The back of the support remains intact.
struct FCantonBasePress
{
    struct FCell
    {
        FVector XY;
        double Top=0.,Scale=1.;
    };
    struct FPoint
    {
        int32 Id,Cell;
        double Z;
    };
    TArray<FBox> Sectors;
    TArray<FCell> Cells;
    TMap<int32,TArray<FPoint>> Skin;
    float Next=0.f;
    int32 Preserved=0;
    double MaxDrop=0.;
    bool Touching=true;

    void Bind(const TArray<FCitySurface>& City,const FVector& Bearing,const FVector& Axis)
    {
        TMap<FIntPoint,int32> Lookup;
        for(const auto& Surface:City)if(Surface.Index<19)
        {
            auto& Points=Skin.Add(Surface.Index);
            for(const auto& M:Surface.Members)if(!M.Severed)
                for(int32 I=M.First;I<M.First+M.Count;++I)
                {
                    const FVector& P=Surface.Positions[I];
                    if((P-Bearing).Dot(Axis)<=0.||P.Z<=0.){++Preserved;continue;}
                    const FIntPoint Key(FMath::RoundToInt(P.X/100.),FMath::RoundToInt(P.Y/100.));
                    int32& Id=Lookup.FindOrAdd(Key);
                    if(Id==0)Id=1+Cells.Add(FCell{FVector(Key.X*100.,Key.Y*100.,0.)});
                    Cells[Id-1].Top=FMath::Max(Cells[Id-1].Top,P.Z);
                    Points.Add(FPoint{I,Id-1,P.Z});
                }
        }
    }

    // Intersect vertical rays with the same steel sectors as the moving
    // convexes, before collision margins. Retain a compressed steel mat.
    bool Advance(const FTransform& Pose,bool Final)
    {
        const FVector D=Pose.InverseTransformVectorNoScale(FVector::UpVector);
        bool Changed=false;
        Touching=false;
        for(auto& Cell:Cells)
        {
            const FVector O=Pose.InverseTransformPosition(Cell.XY);
            double Height=Cell.Top;
            for(const FBox& Box:Sectors)
            {
                double Lo=0.,Hi=Cell.Top+100.;
                for(int32 J=0;J<3;++J)
                {
                    if(FMath::Abs(D[J])<1.e-6)
                    {
                        if(O[J]<Box.Min[J]||O[J]>Box.Max[J]){Hi=-1.;break;}
                        continue;
                    }
                    const double A=(Box.Min[J]-O[J])/D[J],B=(Box.Max[J]-O[J])/D[J];
                    Lo=FMath::Max(Lo,FMath::Min(A,B));
                    Hi=FMath::Min(Hi,FMath::Max(A,B));
                    if(Hi<Lo)break;
                }
                if(Hi<Lo)continue;
                Touching=true;
                Height=FMath::Min(Height,Lo);
            }
            const double Scale=FMath::Max(.045,Height/Cell.Top);
            if((Cell.Scale-Scale)*Cell.Top>(Final?.01:36.))
            {
                Cell.Scale=Scale;
                MaxDrop=FMath::Max(MaxDrop,Cell.Top*(1.-Scale));
                Changed=true;
            }
        }
        return Changed;
    }

    TSet<int32> Compress(FCitySurface& S) const
    {
        TSet<int32> Dirty;
        const auto* Points=Skin.Find(S.Index);
        if(!Points)return Dirty;
        for(const auto& Point:*Points)
        {
            const double Height=Point.Z*Cells[Point.Cell].Scale;
            FVector& P=S.Positions[Point.Id];
            if(P.Z<=Height)continue;
            P.Z=Height;
            Dirty.Add(S.Members[S.MemberOf[Point.Id]].PatchId);
        }
        if(Dirty.IsEmpty())return Dirty;
        for(auto& M:S.Members)if(!M.Severed&&Dirty.Contains(M.PatchId))
        {
            FVector Center(0.);
            for(int32 I=M.First;I<M.First+M.Count;++I)Center+=S.Positions[I];
            M.Center=Center/double(M.Count);
        }
        return Dirty;
    }
};

namespace CantonBending
{
// The first two splices carry the reinforced base cage. Grade its
// stiffness up the shaft, without introducing another bearing.
inline float ElasticLimit(int32 Ring)
{
    return Ring==1?.50f:Ring==2?.65f:.85f;
}

// A permanent, finite-strain indentation in the section's local frame.
// Use one field for shared vertices, member hulls and fracture sites.
// Only the inward normal component moves. The derivative along the
// normal stays above zero even at maximum compression (1 - .30 * 1.5).
struct FCrush
{
    FVector Hit,Normal;
    double Depth,Width,Stroke;

    FCrush(const FStoreyBody& Band,const UProceduralMeshComponent& Body)
    {
        Hit=Band.ContactLocal;
        Normal=Body.GetComponentQuat().UnrotateVector(Band.ContactNormal).GetSafeNormal();
        const FVector Extent=Band.Bounds.GetExtent();
        Depth=FMath::Max(1.,FVector::DotProduct(Normal.GetAbs(),Extent));
        Width=FMath::Max(1.,Extent.Size()*.85);
        // Scale with specific impact energy and saturate before folding
        // the section back onto itself. Direct cuts carry no contact speed.
        const double Energy=FMath::Square(Band.ClosingSpeed/2650.);
        Stroke=FMath::Min(760.,Depth*.30)*Energy/(1.+Energy);
    }

    FVector Apply(const FVector& P) const
    {
        const FVector Delta=P-Hit;
        const double Inward=FVector::DotProduct(Delta,Normal);
        const FVector Along=Delta-Normal*Inward;
        const double Side=FMath::Max(0.,1.-Along.SizeSquared()/(Width*Width));
        const double Weight=Side*Side*(1.-FMath::SmoothStep(0.,Depth,Inward));
        return P+Normal*(Weight*Stroke);
    }
};

// The cone itself stores the irreversible extension. No target rotations,
// corrective impulses or pose changes are applied to the live bodies.
inline void UpdateJoints(const TMap<int32,FStoreyBody>& Bands,
    const TMap<int32,TWeakObjectPtr<UPhysicsConstraintComponent>>& Links,
    double Dt,double Gravity,float Time,bool Sample)
{
    double PeakAngle=0.,SumAngle=0.,PeakDemand=0.,PeakReaction=0.;
    float PeakLimit=0.f;
    int32 Count=0;
    for(const auto& Entry:Links)
    {
        const int32 I=Entry.Key;
        if(I<=0)continue; // Separate foundation bearing.
        auto* Link=Entry.Value.Get();
        const auto* Lo=Bands.Find(I-1);
        const auto* Hi=Bands.Find(I);
        if(!Link||!Lo||!Hi||Lo->Impacted||Hi->Impacted)continue;
        auto* A=Lo->Body.Get();
        auto* B=Hi->Body.Get();
        if(!A||!B)continue;

        // Sum the gravity moment of the still-connected upper chain about
        // the moving ring. Normalize by the same mass at full lever arm.
        const FVector Ring=A->GetComponentLocation()+A->GetUpVector()*(CantonTower::SectionHeight*.5);
        double FullMoment=0.;
        FVector Moment=FVector::ZeroVector;
        for(int32 J=I;Links.FindRef(J).IsValid();++J)
        {
            const auto* Band=Bands.Find(J);
            if(!Band||Band->Impacted||!Band->Body.IsValid())break;
            auto* Body=Band->Body.Get();
            const FVector Arm=Body->GetCenterOfMass()-Ring;
            const double Weight=Body->GetMass()*Gravity;
            FullMoment+=Weight*Arm.Size();
            Moment+=FVector::CrossProduct(Arm,FVector(0.,0.,-Weight));
        }
        if(FullMoment<=0.)continue;
        FVector Force(0.),Torque(0.);
        Link->GetConstraintForce(Force,Torque);
        const double Reaction=FMath::Min(1.,Torque.Size()/FullMoment);
        const double Demand=Moment.Size()/FullMoment;
        // Allow the thin waist to yield more than the end rings. A hard
        // contact can increase demand, but cannot snap the cone open.
        const double Radius=Hi->Bounds.GetExtent().Size2D();
        const double Compliance=FMath::Clamp(2350./FMath::Max(1.,Radius),.65,1.);
        const double Plastic=FMath::SmoothStep(.42,.87,Demand+.12*Reaction);
        const double Allowance=I==1?.30:I==2?.55:I==3?1.10:1.55;
        const double Target=ElasticLimit(I)+Allowance*Compliance*Plastic;
        float Limit=Link->ConstraintInstance.GetAngularSwing1Limit();
        if(Target>Limit+.02)
        {
            Limit=float(FMath::Min(Target,Limit+Dt*.82));
            Link->SetAngularSwing1Limit(ACM_Limited,Limit);
            Link->SetAngularSwing2Limit(ACM_Limited,Limit);
        }
        if(!Sample)continue;
        const double Angle=FMath::RadiansToDegrees(FMath::Acos(
            FMath::Clamp(FVector::DotProduct(A->GetUpVector(),B->GetUpVector()),-1.,1.)));
        SumAngle+=Angle;
        PeakAngle=FMath::Max(PeakAngle,Angle);
        PeakLimit=FMath::Max(PeakLimit,Limit);
        PeakDemand=FMath::Max(PeakDemand,Demand);
        PeakReaction=FMath::Max(PeakReaction,Reaction);
        ++Count;
    }
    if(Count)UE_LOG(LogTemp,Display,TEXT("Steel bend t=%.3f joints=%d sumDeg=%.3f peakDeg=%.3f capDeg=%.3f load=%.4f reaction=%.4f"),
        Time,Count,SumAngle,PeakAngle,PeakLimit,PeakDemand,PeakReaction);
}
}
