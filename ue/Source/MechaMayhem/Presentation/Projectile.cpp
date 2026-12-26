#include "../CantonBattle.h"
#include "ProjectileProfile.h"
#include "Materials/MaterialInstanceDynamic.h"
#include "ProceduralMeshComponent.h"

namespace CantonProjectile
{
    // The flight solver tracks the nose at X=0. The casing, fins and
    // luminous propellant all extend BEHIND the first-hit sweep.
    struct FSkin
    {
        TArray<FVector> Points,Normals;
        TArray<int32> Indices;
        TArray<FColor> Colors;

        void Quad(FVector A,FVector B,FVector C,FVector D,FVector N,FVector M,FColor Color)
        {
            const int32 I=Points.Num();
            Points.Append({A,B,C,D});
            Normals.Append({N,N,M,M});
            Colors.Append({Color,Color,Color,Color});
            if(!A.Equals(D))Indices.Append({I,I+2,I+3});
            if(!B.Equals(C))Indices.Append({I,I+1,I+2});
        }
        void Jacket(double X0,double R0,double X1,double R1,FColor Color)
        {
            const FVector A(X0,0,0),B(X1,0,0);
            for(int32 I=0;I<20;++I)
            {
                const double U=UE_TWO_PI*I/20.,V=UE_TWO_PI*(I+1)/20.;
                const FVector N(0,FMath::Cos(U),FMath::Sin(U)),M(0,FMath::Cos(V),FMath::Sin(V));
                const FVector Tilt(R0-R1,0,0);
                Quad(A+N*R0,B+N*R1,B+M*R1,A+M*R0,
                    (Tilt+N*(X1-X0)).GetSafeNormal(),(Tilt+M*(X1-X0)).GetSafeNormal(),Color);
            }
        }
        void Fin(double Angle)
        {
            const FVector Out(0,FMath::Cos(Angle),FMath::Sin(Angle));
            const FVector Side=FVector::ForwardVector.Cross(Out);
            const FVector Edge[]={FVector(-477,0,0)+Out*48.,FVector(-356,0,0)+Out*48.,
                                  FVector(-459,0,0)+Out*111.,FVector(-517,0,0)+Out*111.};
            const FVector Half=Side*3.5;
            const FColor Dark(59,69,77),Rim(165,164,149);
            Quad(Edge[0]+Half,Edge[3]+Half,Edge[2]+Half,Edge[1]+Half,Side,Side,Dark);
            Quad(Edge[0]-Half,Edge[1]-Half,Edge[2]-Half,Edge[3]-Half,-Side,-Side,Dark);
            for(int32 I=0;I<4;++I)
            {
                const FVector A=Edge[I],B=Edge[(I+1)%4];
                const FVector N=(B-A).Cross(Side).GetSafeNormal();
                Quad(A-Half,B-Half,B+Half,A+Half,N,N,I==2?Rim:Dark);
            }
        }
        void Apply(UProceduralMeshComponent& Mesh,int32 Slot,UMaterialInterface* Material) const
        {
            Mesh.CreateMeshSection(Slot,Points,Indices,Normals,{},Colors,{},false);
            Mesh.SetMaterial(Slot,Material);
        }
    };
}

void ACantonPilot::SetupProjectiles()
{
    auto* Finish=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/Finish/Materials/M_Fittings.M_Fittings"));
    check(Finish&&ArcSurface);
    const FColor Paint(183,183,157),Steel(79,92,103),Alloy(121,128,127),Band(209,77,22),Nozzle(25,30,37);
    // Three simultaneous salvo lanes and one ballistic gun projectile.
    for(int32 Slot=0;Slot<4;++Slot)
    {
        const bool Shell=Slot==3;
        auto* Mesh=NewObject<UProceduralMeshComponent>(this);
        Mesh->SetCollisionEnabled(ECollisionEnabled::NoCollision);
        Mesh->SetGenerateOverlapEvents(false);
        Mesh->SetCanEverAffectNavigation(false);
        Mesh->SetVisibility(false);
        Mesh->RegisterComponent();
        CantonProjectile::FSkin Body,Motor;
        if(Shell)
        {
            Body.Jacket(-239,0,-239,32,Nozzle);
            Body.Jacket(-239,32,-217,38,Steel);
            Body.Jacket(-217,38,-197,38,Band);
            Body.Jacket(-197,38,-89,38,Steel);
            Body.Jacket(-89,38,-51,32,Alloy);
            Body.Jacket(-51,32,0,0,Alloy);
            Motor.Jacket(-317,0,-239,24,FColor::White);
        }
        else
        {
            Body.Jacket(-CantonProjectile::Nozzle,0,-CantonProjectile::Nozzle,42,Nozzle);
            Body.Jacket(-CantonProjectile::Nozzle,42,-498,37,Steel);
            Body.Jacket(-498,37,-475,54,Alloy);
            Body.Jacket(-475,54,-337,54,Steel);
            Body.Jacket(-337,54,-317,54,Band);
            Body.Jacket(-317,54,-182,54,Paint);
            Body.Jacket(-182,54,-162,54,Steel);
            Body.Jacket(-162,54,-134,54,Band);
            Body.Jacket(-134,54,-78,48,Paint);
            Body.Jacket(-78,48,-23,28,Paint);
            Body.Jacket(-23,28,0,0,Steel);
            for(int32 I=0;I<4;++I)Body.Fin(UE_PI*.25+I*UE_HALF_PI);
            Motor.Jacket(-CantonProjectile::FlameTip,0,-585,26,FColor::White);
            Motor.Jacket(-585,26,-CantonProjectile::Nozzle,32,FColor::White);
        }
        Body.Apply(*Mesh,0,Finish);
        auto* Jet=UMaterialInstanceDynamic::Create(ArcSurface,this);
        Jet->SetVectorParameterValue(TEXT("Spark"),Shell?FLinearColor(6.f,.82f,.09f):FLinearColor(9.7f,2.29f,.31f));
        Motor.Apply(*Mesh,1,Jet);
        Projectiles.Add(Mesh);
    }
}

void ACantonPilot::TrackProjectile(const FFlight& Flight,bool InFlight)
{
    auto* Mesh=Projectiles[Flight.Slot].Get();
    if(InFlight)
    {
        const FVector Axis=(Flight.Last-Flight.Position(FMath::Max(0.,double(Flight.T)-.003))).GetSafeNormal();
        const FQuat Attitude=Axis.Rotation().Quaternion()*FQuat(FVector::ForwardVector,Flight.T*(Flight.Shell?24.:1.3));
        Mesh->SetWorldLocationAndRotation(Flight.Last,Attitude);
    }
    if(InFlight!=Mesh->IsVisible())Mesh->SetVisibility(InFlight);
}
