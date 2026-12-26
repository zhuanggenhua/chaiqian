#pragma once

#include "CantonBattle.h"

namespace CantonCrater
{
    // Distinct impact sites fracture differently. The same shot on a replay
    // must produce the same cuts, independent of effects and frame rate.
    inline uint32 SiteSeed(FVector P,float Radius)
    {
        // Perturb the shoulder by local soil patch, never the contact point.
        // A millimetre of aim jitter should not randomise hundreds of square
        // metres of bearing soil. Use the same 50 cm scale as foundation probes.
        const FIntVector Site(FMath::RoundToInt(P.X/50.),FMath::RoundToInt(P.Y/50.),FMath::RoundToInt(P.Z/50.));
        return HashCombineFast(GetTypeHash(Site),GetTypeHash(FMath::RoundToInt(Radius)));
    }

    // Interpolate the noise across adjoining soil samples; crossing a
    // sample boundary should not switch the whole crater to a new pattern.
    struct FSoilNoise
    {
        FRandomStream Seeds[4];
        float U,V;
        FSoilNoise(FVector At,float Radius)
        {
            const double X=At.X/50.,Y=At.Y/50.;
            const int I=FMath::FloorToInt(X),J=FMath::FloorToInt(Y);
            U=FMath::SmoothStep(0.f,1.f,float(X-I));
            V=FMath::SmoothStep(0.f,1.f,float(Y-J));
            for(int K=0;K<4;++K)
                Seeds[K].Initialize(int32(SiteSeed(FVector((I+(K&1))*50.,(J+(K>>1))*50.,At.Z),Radius)));
        }
        float FRand()
        {
            const float A=FMath::Lerp(Seeds[0].FRand(),Seeds[1].FRand(),U);
            const float B=FMath::Lerp(Seeds[2].FRand(),Seeds[3].FRand(),U);
            return FMath::Lerp(A,B,V);
        }
        float FRandRange(float Min,float Max){return FMath::Lerp(Min,Max,FRand());}
    };

    // All distances are cm. The void union is also used for ray intervals,
    // support, ground height and weapon occlusion, including before cooking.
    inline float BreakGround(ACantonPlaza& Plaza,FVector At,float Radius,FVector Incoming)
    {
        const int32 Before=Plaza.CutCount();
        const double Level=Plaza.Grade(At),R=Radius;
        const double Altitude=At.Z-Level;
        if(Altitude>=R||Altitude<=-.65*R||R<250.)
        {
            Plaza.ExcavateRaw(At,Radius);
            return Radius;
        }
        FSoilNoise Noise(At,Radius);
        FVector Axis=Incoming.GetSafeNormal2D();
        if(Axis.IsNearlyZero())Axis=FVector::ForwardVector.RotateAngleAxis(Noise.FRandRange(0.f,360.f),FVector::UpVector);
        const double Tangent=Incoming.GetSafeNormal().Size2D();
        const double GroundRadius=FMath::Sqrt(R*R-Altitude*Altitude);
        const double Energy=FMath::Clamp((R-Altitude)/R,0.,1.);
        double Reach=R;
        // Preserve the axial penetration depth. The wider shoulders are
        // sheared off in patches rather than swept out by one round bowl.
        const double Shift=R*.14*Energy;
        Plaza.ExcavateRaw(At-FVector(0,0,Shift),float(R-Shift));
        if(GroundRadius<275.||Energy<.12)return Radius;
        struct FLift {FVector Site;float Height,Width;};
        TArray<FLift,TInlineAllocator<12>> Lip;
        const int32 Count=FMath::Clamp(FMath::RoundToInt(GroundRadius/290.),4,11);
        const double Sector=360./Count;
        for(int32 I=0;I<Count;++I)
        {
            const FVector Out=Axis.RotateAngleAxis(Sector*(I+Noise.FRandRange(-.34f,.34f)),FVector::UpVector);
            const double Leading=FMath::Max(0.,Axis.Dot(Out))*Tangent;
            const double Offset=GroundRadius*(Noise.FRandRange(.55f,.82f)+.19*Leading);
            const double Size=FMath::Max(205.,GroundRadius*Noise.FRandRange(.33f,.58f));
            FVector Site=At+Out*Offset;
            Site.Z=Level+Size*(Noise.FRandRange(-.53f,.27f)-.14*Leading);
            Site.Z=FMath::Max(Site.Z,At.Z-R+Size);
            Plaza.ExcavateRaw(Site,float(Size));
            Reach=FMath::Max(Reach,Offset+Size);
            // Uneven ejected wedges of compacted soil. Deposit only on the
            // outside of a new strike, with a wider apron downrange.
            const float Deposit=FMath::SmoothStep(.13f,.29f,Noise.FRand());
            {
                const double Outer=FMath::Max(.93*GroundRadius,Offset+.86*Size);
                const float Width=FMath::Clamp(float(Size*Noise.FRandRange(.67f,1.04f)),340.f,940.f);
                const float Height=float(Energy*FMath::Clamp(R*.078,48.,224.)*
                    Noise.FRandRange(.41f,1.02f)*(1.+.36*Leading));
                if(Deposit>0.f)Lip.Add({At+Out*Outer,Height*Deposit,Width});
            }
        }
        // Scar the floor off-axis, retaining the calibrated penetration at
        // the impact point. These are real lower pockets, not a normal map.
        if(GroundRadius>830.)
        {
            const int32 Furrows=GroundRadius>1700.?3:2;
            for(int32 I=0;I<Furrows;++I)
            {
                const double Size=GroundRadius*Noise.FRandRange(.23f,.32f);
                const double Offset=GroundRadius*Noise.FRandRange(.37f,.57f);
                const FVector Out=Axis.RotateAngleAxis(I*127.+Noise.FRandRange(-28.f,28.f),FVector::UpVector);
                FVector Cut=At+Out*Offset;
                Cut.Z=At.Z-R*Noise.FRandRange(.97f,1.09f)+Size;
                Plaza.ExcavateRaw(Cut,float(Size));
            }
        }
        // Longitudinal joints spall into tapering, discontinuous trenches.
        // The two sides of a joint need not fracture to the same distance.
        const int32 Branches=GroundRadius>1700.?3:GroundRadius>720.?2:1;
        for(int32 Branch=0;Branch<Branches;++Branch)
        {
            const double Bearing=Branch?Branch*124.+Noise.FRandRange(-36.f,36.f):Noise.FRandRange(-18.f,18.f);
            FVector Direction=Axis.RotateAngleAxis(Bearing,FVector::UpVector);
            double Size=FMath::Clamp(.215*GroundRadius,215.,585.);
            FVector Site=At+Direction*(GroundRadius*.86);
            const int32 Segments=GroundRadius>1400.?(Branch?3:4):GroundRadius>750.?2:1;
            for(int32 J=0;J<Segments;++J)
            {
                Direction=Direction.RotateAngleAxis(Noise.FRandRange(-23.f,23.f),FVector::UpVector);
                Site+=Direction*(Size*Noise.FRandRange(.73f,1.15f));
                Site.Z=Plaza.Grade(Site)+Size*Noise.FRandRange(.02f,.39f);
                Plaza.ExcavateRaw(Site,float(Size));
                Reach=FMath::Max(Reach,FVector::Dist2D(At,Site)+Size);
                Size=FMath::Max(190.,Size*.77);
            }
        }
        // Chip short, adjoining wedges out of the actual lip rather than
        // stamping identical lobes along a fixed radius. The boundary found
        // here includes all heavier cuts and any earlier overlapping strikes.
        if(GroundRadius>900.&&Energy>.43)
        {
            const int32 Edges=FMath::Clamp(FMath::RoundToInt(GroundRadius/135.),7,19);
            for(int32 I=0;I<Edges;++I)
            {
                const double Angle=(I+Noise.FRandRange(-.39f,.39f))*360./Edges;
                const FVector Out=Axis.RotateAngleAxis(Angle,FVector::UpVector);
                const FVector Across=FVector::CrossProduct(FVector::UpVector,Out);
                double Dist=.47*GroundRadius;
                while(Dist<GroundRadius*1.46)
                {
                    const FVector Point=At+Dist*Out;
                    if(Plaza.Ground(Point)>Plaza.Grade(Point)-95.)break;
                    Dist+=100.;
                }
                if(Dist>=1.46*GroundRadius)continue;
                const double Width=FMath::Clamp(GroundRadius*Noise.FRandRange(.066f,.164f),137.,341.);
                FVector Chip=At+Out*(Dist-.37*Width);
                const double Slope=Noise.FRandRange(-.85f,.42f);
                for(int32 N=0;N<2;++N)
                {
                    Chip.Z=Plaza.Grade(Chip)-Width*Noise.FRandRange(.18f,.66f);
                    Plaza.ExcavateRaw(Chip,float(Width*(1.-.31*N)));
                    Reach=FMath::Max(Reach,FVector::Dist2D(At,Chip)+Width);
                    Chip+=(Across+Out*Slope)*Width*.92;
                }
            }
        }
        if(Plaza.CutCount()>Before)
            for(const auto& Patch:Lip)
            {
                Plaza.RaiseRim(Patch.Site,Patch.Height,Patch.Width);
                Reach=FMath::Max(Reach,FVector::Dist2D(At,Patch.Site)+Patch.Width);
            }
        return float(Reach);
    }
}
