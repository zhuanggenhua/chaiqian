#include "ImpactSurface.h"
#include "Components/PointLightComponent.h"

void ACantonPilot::BlastFX(FVector At,float Radius,const FHitResult* Hit,int32 Direct)
{
    const FVector Incoming=Hit?(Hit->TraceEnd-Hit->TraceStart).GetSafeNormal():FVector::ZeroVector;
    const bool ArmorHit=Direct>=0;
    // Range-limited rockets can detonate in open air. The planned salvo
    // endpoint is sometimes exactly on the ground beyond the last sweep.
    const bool Contact=Hit||ArmorHit||FMath::Abs(At.Z-Plaza->Ground(At))<4.;
    FVector N=Hit?FVector(Hit->ImpactNormal):FVector::UpVector;
    if(N.IsNearlyZero())N=Incoming.IsNearlyZero()?FVector::UpVector:-Incoming;
    N.Normalize();
    if(N.Dot(Incoming)>0.)N=-N;
    ECantonImpact Surface=ArmorHit?ECantonImpact::Steel:Hit?CantonPlumes::Surface(*Hit):ECantonImpact::Ground;
    if(Contact)
        Surface=UCantonCollapseFX::Projectile(*Plaza,At,N,Incoming,Radius,Surface);
    const bool Metal=Contact&&Surface==ECantonImpact::Steel;
    const bool Soil=Contact&&Surface==ECantonImpact::Ground;
    const bool Glass=Contact&&Surface==ECantonImpact::Glass;
    const bool Water=Contact&&Surface==ECantonImpact::Water;
    if(Metal&&Drilling!=2)MetalBurst(At,N);
    if(Water)return; // The river-bed impact emitted spray at the free surface.

    const float Size=FMath::Clamp(Radius*.83f,510.f,2250.f);
    const bool Small=Radius<1000.f;
    const bool Compact=Small||bReduced;
    const FVector Slide=Incoming-N*Incoming.Dot(N);
    FVector U,V;
    N.FindBestAxisVectors(U,V);
    // The local random stream must not perturb enemy decisions or physics.
    FRandomStream Random(int32(GetTypeHash(At))^FMath::RoundToInt(Radius));
    auto Range=[&](float A,float B){return Random.FRandRange(A,B);};
    const double Phase=Range(-UE_PI,UE_PI);
    auto Fan=[&](int32 I,int32 Count)
    {
        const double Angle=Phase+UE_TWO_PI*I/Count+Range(-.29f,.29f);
        return U*FMath::Cos(Angle)+V*FMath::Sin(Angle);
    };
    auto Sheet=[&](ECantonPlume Kind,FVector Offset,FVector Velocity,float Delay,float Life,float Width,
                   float Aspect,FVector Axis,FLinearColor Color,float Density)
    {
        const int32 Slot=CantonPlumes::ImpactSlots+BlastCursor;
        BlastCursor=(BlastCursor+1)%CantonPlumes::BlastSlots;
        FPlume Cloud{At+Offset*Size,Velocity*Size,-Delay,Life,Width*Size,Kind};
        Cloud.Roll=Range(-.20f,.20f);
        Cloud.Spin=Range(-.63f,.63f);
        Cloud.Aspect=Aspect;
        Cloud.Axis=Axis.GetSafeNormal();
        SetPlume(Slot,Cloud,Color,Density);
    };

    // Shock light and fire have independent lifetimes. A salvo must not
    // teleport the still-burning centre light to the next rocket's target.
    const int32 Index=BlastLightCursor;
    BlastLightCursor=(BlastLightCursor+1)%BlastLights.Num();
    auto* Light=BlastLights[Index].Get();
    Light->SetWorldLocation(At+N*Size*.28);
    Light->SetAttenuationRadius(Size*1.91f);
    const float Power=(Drilling==2?.18f:bReduced?.32f:1.f)*FMath::Square(Size/1800.f);
    BlastPulses[Index]={0.f,Power*9310000.f};

    // A very short ignition. Each subsequent tongue has its own offset,
    // speed, oxidation time and temperature. Slanted shots bias the fan.
    Sheet(ECantonPlume::Fire,N*.16,N*.44,0.f,.16f,.97f,1.13f,N,
          FLinearColor(18.f,8.7f,2.6f),.94f);
    const int32 Flames=Soil?(Compact?4:7):(Compact?6:12);
    for(int32 I=0;I<Flames;++I)
    {
        const FVector Radial=Fan(I,Flames);
        const bool Lingering=!Soil&&(I%4)==1;
        const FVector Direction=Radial*Range(.46f,1.39f)+N*Range(.16f,1.27f)+Slide*.41+
            FVector::UpVector*(Lingering?1.04:.19);
        const float Delay=Lingering?Range(.14f,.32f):Range(.005f,.091f);
        const float Life=Lingering?Range(.54f,.81f):Range(.27f,.47f)*(Soil?.61f:1.f);
        const float Heat=Range(.76f,1.26f);
        Sheet(ECantonPlume::Fire,N*Range(.08f,.26f)+Radial*Range(.03f,.24f),
              Direction*(Lingering?.84:1.62),Delay,Life,Range(.38f,.83f),
              Lingering?1.64f:Range(1.21f,2.08f),Direction,
              FLinearColor(9.3f*Heat,1.85f*Heat*Heat,.14f*Heat),Range(.71f,1.04f));
    }

    // The leading front picks up loose material only when a face exists.
    // Long, fast streaks of dirt remain separate from the low rolling cloud.
    const FLinearColor Powder=Soil?FLinearColor(.26f,.176f,.111f):
        Glass?FLinearColor(.32f,.37f,.41f):Metal?FLinearColor(.103f,.094f,.081f):FLinearColor(.39f,.354f,.315f);
    const int32 Front=Contact?(Compact?4:Metal||Glass?5:10):0;
    for(int32 I=0;I<Front;++I)
    {
        const FVector Radial=Fan(I,Front);
        const FVector PushDir=Radial*Range(1.88f,3.38f)+Slide*.89+N*Range(.11f,.37f);
        Sheet(ECantonPlume::Dust,N*.083+Radial*Range(.14f,.37f),PushDir,
              Range(.03f,.17f),Range(2.2f,3.56f),Range(1.04f,1.61f),Range(.32f,.61f),N,
              Powder,Metal||Glass?.38f:.78f);
        if(!Metal&&!Glass)
        {
            const FVector Throw=Radial*Range(.93f,2.29f)+N*Range(.43f,1.73f)+Slide*.54;
            Sheet(ECantonPlume::Ejecta,N*.045+Radial*.08,Throw*1.76,
                  Range(.013f,.119f),Range(.68f,1.37f),Range(.19f,.34f),Range(2.1f,3.84f),
                  Throw,Powder*.72f,1.f);
        }
    }
    // Dark soot rises after the leading flame front has partly burnt out.
    // Late pockets catch the same wind as the projectile's exhaust.
    const int32 Soot=Soil?2:(Compact?4:8);
    for(int32 I=0;I<Soot;++I)
    {
        const FVector Radial=Fan(I,Soot);
        const FVector Flow=N*Range(.26f,1.04f)+Radial*Range(.28f,.86f)+Slide*.37;
        const float Shade=Range(.048f,.125f);
        Sheet(ECantonPlume::Soot,N*Range(.12f,.38f)+Radial*Range(.11f,.49f),Flow,
              Range(.135f,.52f),Range(2.93f,4.54f),Range(.93f,1.41f),Range(.89f,1.42f),
              FVector::UpVector,FLinearColor(Shade,Shade*.94f,Shade*.91f),Range(.47f,.72f));
    }
    UE_LOG(LogTemp,Display,TEXT("Canton blast FX face=%s normal=%s flames=%d front=%d soot=%d"),
        !Contact?TEXT("Air"):Soil?TEXT("Soil"):Glass?TEXT("Glass"):Metal?TEXT("Steel"):TEXT("Concrete"),
        *N.ToCompactString(),Flames+1,Front,Soot);
}
