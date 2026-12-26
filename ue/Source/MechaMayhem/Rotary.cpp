#include "CantonBattle.h"
#include "Components/StaticMeshComponent.h"
#include "ProceduralMeshComponent.h"
#include "Materials/MaterialInterface.h"

// Converted from the web rig's six-barrel torso mount. Local X runs down the bore.
namespace
{
    constexpr double UnitScale=864.;
    struct FTurnedPart
    {
        TArray<FVector> Points,Normals;
        TArray<FColor> Colors;
        TArray<int32> Faces;
        void Ring(double X0,double X1,double R0,double R1,FColor Tint,double Y=0,double Z=0)
        {
            constexpr int32 Sides=24;
            for(int32 i=0;i<Sides;++i)
            {
                const double A=2*PI*i/Sides,B=2*PI*(i+1)/Sides;
                const FVector U(0,FMath::Cos(A),FMath::Sin(A)),V(0,FMath::Cos(B),FMath::Sin(B));
                const FVector L(X0,Y,Z),R(X1,Y,Z);
                const int32 N=Points.Num();
                for(FVector P:{L+U*R0,R+U*R1,R+V*R1,L+V*R0})
                {
                    Points.Add(P*UnitScale);
                    Colors.Add(Tint);
                }
                for(FVector Dir:{U,U,V,V})Normals.Add((FVector(R0-R1,0,0)+Dir*(X1-X0)).GetSafeNormal());
                Faces.Append({N,N+1,N+2,N,N+2,N+3});
            }
        }
        void Sleeve(double X0,double X1,double R,FColor Tint,double Y=0,double Z=0)
        {
            Ring(X0,X1,R,R,Tint,Y,Z);
            Ring(X0,X0,0,R,Tint,Y,Z);
            Ring(X1,X1,R,0,Tint,Y,Z);
        }
        UProceduralMeshComponent* Install(AActor* Owner,UMaterialInterface* Finish)
        {
            auto* Part=NewObject<UProceduralMeshComponent>(Owner);
            Part->SetCollisionEnabled(ECollisionEnabled::NoCollision);
            Part->RegisterComponent();
            Part->CreateMeshSection(0,Points,Faces,Normals,{},Colors,{},false);
            Part->SetMaterial(0,Finish);
            return Part;
        }
    };
}
void UMechArmament::BuildRotary()
{
    auto* Finish=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/Finish/Materials/M_Fittings.M_Fittings"));
    const FColor Steel(119,135,146),Carbon(25,34,43),Rim(167,169,157),Paint(182,76,31);
    FTurnedPart Base,Pack;
    Base.Sleeve(-.23,.32,.38,Carbon);
    Base.Sleeve(.19,.26,.392,Steel);
    Base.Sleeve(.32,.45,.33,Steel);
    Base.Sleeve(.40,.48,.302,Carbon);
    Base.Sleeve(.33,.36,.34,Paint);
    for(int32 i=0;i<6;++i)
    {
        const double A=i*PI/3,Y=.168*FMath::Cos(A),Z=.168*FMath::Sin(A);
        Pack.Sleeve(.33,1.48,.067,Steel,Y,Z);
        Pack.Sleeve(1.37,1.565,.080,Carbon,Y,Z);
        Pack.Ring(1.56,1.59,.078,.072,Rim,Y,Z);
        Pack.Ring(1.59,1.59,.072,.052,Steel,Y,Z);
        Pack.Ring(1.59,1.49,.052,.052,Carbon,Y,Z);
        Pack.Sleeve(1.48,1.49,.052,FColor(3,4,5),Y,Z);
    }
    for(double X:{.61,1.23,1.31})Pack.Sleeve(X-.036,X+.036,.255,X==1.23?Paint:Carbon);
    Receiver=Base.Install(GetOwner(),Finish);
    Rotor=Pack.Install(GetOwner(),Finish);
}
FVector UMechArmament::BarrelTip() const
{
    return Rotor->GetComponentTransform().TransformPosition(FVector(1.59,.168,0)*UnitScale);
}
void UMechArmament::AimRotary(FVector Target,float Dt,bool Fire)
{
    auto& F=CastChecked<AMechPawn>(GetOwner())->Frame();
    const auto& Body=F.Parts.FindChecked("Body").Mesh->GetComponentTransform();
    const FVector Pivot=Body.TransformPosition(FVector(-.86,1.11,5.62)*UnitScale);
    const FQuat Forward=Body.GetRotation()*FRotator(0,90,0).Quaternion();
    const FQuat Look=Target.IsNearlyZero()?Forward:(Target-Pivot).Rotation().Quaternion();
    if(Fire)
    {
        ++RoundsFired;
        RotorAngle=FMath::Fmod(RotorAngle+30.f,360.f);
        Slide=1;
    }
    else Slide=FMath::Max(0.f,Slide-9.f*Dt);
    const FVector Back=Look.RotateVector(FVector(-Slide*116*F.Scale,0,0));
    Receiver->SetWorldTransform(FTransform(Look,Pivot,FVector(F.Scale)));
    Rotor->SetWorldTransform(FTransform(Look*FRotator(0,0,RotorAngle).Quaternion(),Pivot+Back,FVector(F.Scale)));
    if(Fire)UE_LOG(LogTemp,Display,TEXT("Rotary fired count=%d angle=%.0f stroke=%.0f"),RoundsFired,RotorAngle,Back.Size());
}
