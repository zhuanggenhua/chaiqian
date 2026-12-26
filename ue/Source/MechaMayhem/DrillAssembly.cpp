#include "DrillAssembly.h"
#include "ProceduralMeshComponent.h"
#include "Materials/MaterialInterface.h"

namespace CantonDrill
{
    constexpr double Unit = FDrillAssembly::CmPerMetre;
    constexpr double Turn = 2. * UE_DOUBLE_PI;
    constexpr double Lead = .89;
    constexpr int32 Sides = 80;
    constexpr int32 FirstSlide = 2;
    struct FSeat { double Back,Front,Bore; };
    constexpr FSeat Seats[]={{.615,1.78,.722},{1.924,3.085,.408}};

    // Fittings.ush uses the second UV set to distinguish seals, paint and cut steel.
    struct FMetal { FColor Tint; double Finish; };
    const FMetal Seal{{23,29,36},1.}, Shell{{61,73,86},1.70}, Flank{{82,94,107},1.89};
    const FMetal Bevel{{135,151,164},2.}, Edge{{206,211,211},2.}, Oxide{{158,64,35},1.48};
    const FMetal RingLight{{37,213,233},1.5};

    struct FSurface
    {
        TArray<FVector> Positions, Normals;
        TArray<FVector2D> UV, Material;
        TArray<FColor> Colors;
        TArray<int32> Indices;

        void Vertex(FVector P, FVector Normal, FVector2D Coord, FMetal Metal)
        {
            Positions.Add(P * Unit);
            Normals.Add(Normal);
            UV.Add(Coord);
            Material.Emplace(Metal.Finish,1.);
            Colors.Add(Metal.Tint);
        }

        // A profile wound back toward the socket forms the inside of the bearing.
        void Lathe(double X0,double R0,double X1,double R1,FMetal Metal,
                   double Start=0.,double Sweep=Turn,int32 Count=Sides)
        {
            for(int32 I=0;I<=Count;++I)
            {
                const double A=Start+Sweep*I/Count;
                const FVector Radial(0.,FMath::Cos(A),FMath::Sin(A));
                const FVector Normal=(FVector(R0-R1,0,0)+Radial*(X1-X0)).GetSafeNormal();
                Vertex(FVector(X0,0,0)+Radial*R0,Normal,{X0*1.6,A*.75},Metal);
                Vertex(FVector(X1,0,0)+Radial*R1,Normal,{X1*1.6,A*.75},Metal);
                if(!I)continue;
                const int32 N=Positions.Num()-4;
                if(R1>0.)Indices.Append({N,N+1,N+3});
                if(R0>0.)Indices.Append({N,N+3,N+2});
            }
        }

        // Each strip is one flat of the asymmetric cutting profile. The flute
        // sweeps around the same helical axis on all three rigid castings.
        template<typename Radius>
        void Flight(double Start,double End,double Width,double Height,Radius Body)
        {
            constexpr double Section[][2]={{-.51,-.07},{-.36,.57},{-.24,.9},
                {-.14,1.},{.20,1.},{.36,.86},{.48,.13},{.52,-.07}};
            const FMetal Faces[]={Flank,Bevel,Edge,Bevel,Edge,Flank,Seal};
            static_assert(UE_ARRAY_COUNT(Section)==UE_ARRAY_COUNT(Faces)+1);
            const int32 Count=FMath::CeilToInt((End-Start)*Sides/Lead);
            const auto Point=[&](int32 J,double X)
            {
                const double Runout=FMath::SmoothStep(0.,.088,FMath::Min(X-Start,End-X));
                const double Axial=X+Section[J][0]*Width*Runout;
                const double R=Body(Axial)+Height*(Section[J][1]*Runout-.012);
                const double A=Turn*X/Lead;
                return FVector(Axial,FMath::Cos(A)*R,FMath::Sin(A)*R);
            };
            for(int32 J=0;J<int32(UE_ARRAY_COUNT(Faces));++J)
            {
                for(int32 I=0;I<=Count;++I)
                {
                    const double X=Start+(End-Start)*I/Count;
                    // At the closed runouts the two vertices coincide. Sample
                    // the tangent on the neighbouring shoulder, not a zero edge.
                    const double At=FMath::Clamp(X,Start+.002,End-.002);
                    const FVector Cross=Point(J+1,At)-Point(J,At);
                    for(int32 K:{J,J+1})
                    {
                        const FVector Along=Point(K,At+.0005)-Point(K,At-.0005);
                        const auto Normal=FVector::CrossProduct(Along,Cross).GetSafeNormal(1.e-24);
                        Vertex(Point(K,X),Normal,{X*5.7,K*.05},Faces[J]);
                    }
                    if(!I)continue;
                    const int32 N=Positions.Num()-4;
                    if(I>1)Indices.Append({N,N+1,N+3});
                    if(I<Count)Indices.Append({N,N+3,N+2});
                }
            }
        }

        void Install(UProceduralMeshComponent& Mesh,int32 Id,UMaterialInterface* Finish) const
        {
            Mesh.CreateMeshSection(Id,Positions,Indices,Normals,UV,Material,{},{},Colors,{},false);
            Mesh.SetMaterial(Id,Finish);
        }
    };

    void Bearing(FSurface& Outer,FSurface& Lamps)
    {
        Outer.Lathe(-.14,0.,-.14,.79,Seal);
        Outer.Lathe(-.14,.79,-.083,.843,Bevel);
        Outer.Lathe(-.083,.843,.006,.843,Flank);
        Outer.Lathe(.006,.843,.04,1.04,Seal);
        Outer.Lathe(.04,1.04,.084,1.11,Bevel);
        Outer.Lathe(.084,1.11,.136,1.11,Flank);
        Outer.Lathe(.136,1.11,.15,1.058,Edge);
        Outer.Lathe(.15,1.058,.297,1.058,Seal);
        Outer.Lathe(.297,1.058,.311,1.11,Bevel);
        Outer.Lathe(.311,1.11,.366,1.11,Flank);
        Outer.Lathe(.366,1.11,.389,1.092,Edge);
        Outer.Lathe(.389,1.092,.42,.976,Seal);
        for(int32 I=0;I<16;++I)
        {
            const double A=I*Turn/16.;
            Lamps.Lathe(.180,1.055,.187,1.066,RingLight,A+.017,Turn/16.-.034,5);
            Lamps.Lathe(.187,1.066,.238,1.066,RingLight,A+.017,Turn/16.-.034,5);
            Lamps.Lathe(.238,1.066,.245,1.055,RingLight,A+.017,Turn/16.-.034,5);
            const auto Marker=I%4==0?Oxide:Bevel;
            Outer.Lathe(.25,1.055,.258,1.066,Marker,A+.045,Turn/16.-.09,5);
            Outer.Lathe(.258,1.066,.279,1.066,Marker,A+.045,Turn/16.-.09,5);
            Outer.Lathe(.279,1.066,.287,1.055,Marker,A+.045,Turn/16.-.09,5);
        }
    }

    // The two sockets have actual hollow barrels. Each tail retains 11 cm
    // or more overlap at full travel. Closed cutting edges remain below the
    // preceding bore even at maximum runout.
    void Barrel(FSurface& Part,FSeat Seat,double Outer)
    {
        const double X=Seat.Front,Bore=Seat.Bore,Back=Seat.Back;
        Part.Lathe(X-.048,Outer,X-.028,Outer+.021,Flank);
        Part.Lathe(X-.028,Outer+.021,X-.009,Outer+.021,Bevel);
        Part.Lathe(X-.009,Outer+.021,X,Outer+.009,Edge);
        Part.Lathe(X,Outer+.009,X,Bore+.012,Flank);
        Part.Lathe(X,Bore+.012,X-.012,Bore,Bevel);
        Part.Lathe(X-.012,Bore,Back,Bore,Seal);
        Part.Lathe(Back,Bore,Back,0.,Seal);
    }
}

void FDrillAssembly::Build(UProceduralMeshComponent& Mesh,UMaterialInterface* Finish,UMaterialInterface* Bright)
{
    using namespace CantonDrill;
    Mesh.ClearAllMeshSections();
    Deployment=0;
    FSurface Base,Lamps,Middle,Bit;
    Bearing(Base,Lamps);
    const auto ShellRadius=[](double X){return FMath::Lerp(.976,.769,(X-.42)/(1.732-.42));};
    Base.Lathe(.42,.976,1.732,.769,Shell);
    Base.Flight(.437,1.707,.146,.139,ShellRadius);
    Barrel(Base,Seats[0],.769);

    const auto MiddleRadius=[](double X){return FMath::Lerp(.599,.456,FMath::Max(0.,X-1.809)/(3.037-1.809));};
    Middle.Lathe(.665,0.,.665,.558,Seal);
    Middle.Lathe(.665,.558,.707,.599,Bevel);
    Middle.Lathe(.707,.599,1.809,.599,Flank);
    Middle.Lathe(1.809,.599,3.037,.456,Shell);
    Middle.Flight(.751,3.013,.133,.111,MiddleRadius);
    Barrel(Middle,Seats[1],.456);

    const auto BitRadius=[](double X){return FMath::Lerp(.319,.037,FMath::Max(0.,X-3.112)/(4.369-3.112));};
    Bit.Lathe(1.975,0.,1.975,.279,Seal);
    Bit.Lathe(1.975,.279,2.012,.319,Bevel);
    Bit.Lathe(2.012,.319,3.112,.319,Flank);
    Bit.Lathe(3.112,.319,4.369,.037,Shell);
    Bit.Flight(2.06,4.305,.087,.076,BitRadius);
    Bit.Lathe(4.369,.037,4.388,.035,Edge);
    Bit.Lathe(4.388,.035,Stowed,0.,Bevel);
    Base.Install(Mesh,0,Finish);
    Lamps.Install(Mesh,1,Bright);
    Middle.Install(Mesh,FirstSlide,Finish);
    Bit.Install(Mesh,FirstSlide+1,Finish);
    Sections[0]={MoveTemp(Base.Positions),MoveTemp(Base.Normals)};
    Sections[1]={MoveTemp(Lamps.Positions),MoveTemp(Lamps.Normals)};
    Sections[2]={MoveTemp(Middle.Positions),MoveTemp(Middle.Normals)};
    Sections[3]={MoveTemp(Bit.Positions),MoveTemp(Bit.Normals)};
}

void FDrillAssembly::Deploy(UProceduralMeshComponent& Mesh,float Progress)
{
    const float Next=FMath::Clamp(Progress,0.f,1.f);
    if(Deployment==Next)return;
    Deployment=Next;
    for(int32 I=0;I<4;++I)
    {
        const FSleeve& Part=Sections[I];
        Positions.SetNumUninitialized(Part.Rest.Num(),EAllowShrinking::No);
        Directions.SetNumUninitialized(Part.Rest.Num(),EAllowShrinking::No);
        for(int32 V=0;V<Part.Rest.Num();++V)
        {
            // Match Bore.blend's Flare target. Input distances there are battle metres.
            const FVector P=Part.Rest[V],N=Part.Normals[V];
            const double U=FMath::Clamp((P.X+50.)/350.,0.,1.);
            const double K=1.+.8*Deployment*U*U*(3.-2.*U);
            const double Slope=.8*Deployment*6.*U*(1.-U)/350.;
            Positions[V]=FVector(P.X,P.Y*K,P.Z*K);
            // Inverse transpose of the variable-radius deformation.
            Directions[V]=FVector(N.X*K-Slope*(P.Y*N.Y+P.Z*N.Z),N.Y,N.Z).GetSafeNormal();
        }
        Mesh.UpdateMeshSection(I,Positions,Directions,{},{},{});
    }
}
