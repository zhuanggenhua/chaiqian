#include "CantonBattle.h"

#if !UE_BUILD_SHIPPING
#include "CantonBreakField.h"
#include "Camera/CameraComponent.h"
#include "GameFramework/HUD.h"
#include "GameFramework/PlayerController.h"
#include "UnrealClient.h"

void ACantonPilot::FractureTrial(APlayerController* PC,float Old)
{
    // Three independent firing stations. Only placement, camera and the
    // between-shot action budget are staged. Input, ammo, path, collision,
    // blast, structural losses and the Chaos solver use the regular loop.
    struct FStation
    {
        const TCHAR* Name;
        FVector Base,Target,Eye;
        float Fov;
    };
    static const FStation Stations[]={
        {TEXT("West"),{-4060,-3520,0},{-10985,-3515.2,76},{-8385,-4520,2290},54.f},
        {TEXT("South"),{-4610,9530,0},{-11809,3899.675,274},{-9290,6830,1950},57.f},
        {TEXT("Tower"),{-6140,12600,0},{-1198.43,2493.05,4000},{-5240,8290,4850},63.f}
    };
    if(bBay||TestClock<2.24f)return;
    auto At=[&](float T){return Old<T&&TestClock>=T;};
    const int32 Index=TestClock<8.74f?0:TestClock<15.24f?1:2;
    const auto& S=Stations[Index];
    const float Begin=2.24f+6.5f*Index;
    const float Time=TestClock-Begin;
    if(!bFractureCamera||At(Begin))
    {
        bFractureCamera=true;
        if(auto* HUD=PC->GetHUD())HUD->bShowHUD=false;
        if(Index>0)Arms->BeginTurn();
        auto& Unit=Frame();
        Unit.Base=S.Base;
        Unit.Base.Z=Plaza->Ground(Unit.Base);
        Unit.Yaw=Yaw=(S.Target-S.Base).Rotation().Yaw;
        Pitch=Index==2?-10.f:-20.f;
        Lens->NotifyCameraCut();
        UE_LOG(LogTemp,Display,TEXT("Canton fracture station=%s frame=%s shells=%d"),
               S.Name,*Unit.Base.ToCompactString(),Arms->Shells);
    }
    const float Progress=FMath::SmoothStep(0.f,6.f,Time);
    const FVector RadialView=(S.Eye-S.Target).RotateAngleAxis((Index==1?-1:1)*Progress*9.f,FVector::UpVector);
    const FVector Eye=S.Target+RadialView*(1.+.17*Progress);
    const FVector Focus=S.Target-FVector(0,0,(Index==2?625:170)*Progress);
    Lens->SetFieldOfView(S.Fov);
    Lens->SetWorldLocationAndRotation(Eye,(Focus-Eye).Rotation());
    if(At(Begin+1.41f))
    {
        FHitResult Hit;
        const FVector Sight=AimPoint(&Hit);
        UE_LOG(LogTemp,Display,TEXT("Canton fracture sight=%s position=%s actor=%s muzzle=%s"),
               S.Name,*Sight.ToCompactString(),*GetNameSafe(Hit.GetActor()),*Arms->Port(true).ToCompactString());
    }
    if(FParse::Param(FCommandLine::Get(),TEXT("TrialStills")))
    {
        int32 K=0;
        for(float Stamp:{1.16f,1.95f,2.45f,3.15f,4.35f,5.6f})
        {
            if(At(Begin+Stamp))
            {
                const FString File=FString::Printf(TEXT("Break_%s_%d.png"),S.Name,K);
                FScreenshotRequest::RequestScreenshot(FPaths::ProjectSavedDir()/TEXT("Screenshots")/File,false,false);
            }
            ++K;
        }
    }
    if(At(Begin+5.9f))
    {
        UCantonBreakField::Report(*Plaza,Index==2);
        UE_LOG(LogTemp,Display,TEXT("Canton fracture shot=%s shells=%d spent=%d"),S.Name,Arms->Shells,Arms->Shells==2-Index);
    }
    if(At(21.8f))PC->ConsoleCommand(TEXT("quit"));
}
#endif
