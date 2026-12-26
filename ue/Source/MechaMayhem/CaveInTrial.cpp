#include "CantonBattle.h"

#if !UE_BUILD_SHIPPING
#include "Camera/CameraComponent.h"
#include "Components/PointLightComponent.h"
#include "Engine/PointLight.h"
#include "GameFramework/HUD.h"
#include "Misc/CommandLine.h"
#include "Misc/Parse.h"
#include "Misc/Paths.h"
#include "ProceduralMeshComponent.h"
#include "UnrealClient.h"

// Four independent columns in the same live level. Stage the bore, shot
// position and escape path; Blast, terrain rebuilding, sweeps and armor are
// the gameplay implementations. No timer or radius applies test damage.
void ACantonPilot::CaveInTrial(APlayerController* PC,float Old)
{
    auto At=[&](float T){return Old<T&&TestClock>=T;};
    if(At(.35f))Deploy(PC);
    if(bBay||TestClock<.6f)return;
    const int Index=TestClock<3.6f?0:TestClock<6.6f?1:TestClock<13.1f?2:3;
    constexpr float Begin[]={.6f,3.6f,6.6f,13.1f};
    const float Start=Begin[Index];
    const float Time=TestClock-Start;
    const bool Supported=Index==0,Dodge=Index==2;
    constexpr double Rows[]={-5773.,5227.,16227.,28127.};
    const FVector Axis(7037.,Rows[Index],0);
    const FVector Base=Axis-FVector(0,0,Supported?9900.:12400.);
    auto& Enemy=Battle->Rival->Frame();
    auto Loss=[&]()
    {
        float Total=0;
        for(const auto& Section:Enemy.Sections)Total+=Section.Value.Max-Section.Value.HP;
        return Total;
    };
    auto Snap=[&](float T,const TCHAR* Name)
    {
        if(At(Start+T)&&FParse::Param(FCommandLine::Get(),TEXT("TrialStills")))
            FScreenshotRequest::RequestScreenshot(FPaths::ProjectSavedDir()/TEXT("Screenshots")/(FString(Name)+TEXT(".png")),false,false);
    };
    if(At(Start))
    {
        bFractureCamera=true;
        if(auto* HUD=PC->GetHUD())HUD->bShowHUD=false;
        Lens->NotifyCameraCut();
        Battle->Rival->bBoring=true;
        Enemy.Base=Base;
        Enemy.Yaw=180;
        Enemy.bAnchored=false;
        if(Supported)
        {
            // A narrower unsupported span holds even though the exposed
            // upper armor is within the blast's unoccluded damage radius.
            Plaza->Excavate(Axis-FVector(0,0,7700),3050);
            Plaza->Excavate(Axis-FVector(0,0,4580),1900);
        }
        else
        {
            const FVector Tunnel=Base+FVector(0,0,3800);
            for(int I=-3;I<=(Dodge?2:0);++I)Plaza->Excavate(Tunnel+FVector(I*3000.,0,0),3960);
        }
    }
    if(Dodge&&Time>1.15f)
    {
        // Match the 0.68 s underground transit used by the AI. This starts
        // after release; rocks must not follow the target's initial identity.
        Enemy.Base=Base+FVector(5900.*FMath::SmoothStep(1.15f,1.83f,Time),0,0);
    }
    if(At(Start+1.f))
    {
        FVector Point=Index==1?Axis+FVector(6900,0,0):Axis;
        Point.Z=Plaza->Ground(Point);
        if(Supported)Blast(Point,1600);
        else Blast(Point,2800,1.52f);
        if(Index>=2)
        {
            const bool Clear=!Plaza->SoilBlocks(Axis,Base+FVector(0,0,3800));
            UE_LOG(LogTemp,Display,TEXT("CaveIn pending index=%d rocks=%d clear=%d loss=%.1f pass=%d"),
                Index,Plaza->FallingRockCount(),Clear,Loss(),Clear&&Plaza->FallingRockCount()>0&&Loss()==0);
        }
    }

    if(Index<2)
    {
        const FVector Eye=Axis+FVector(-3600,-6700,6600);
        Lens->SetWorldLocationAndRotation(Eye,(Axis-Eye).Rotation());
        Lens->SetFieldOfView(65);
        if(At(Start+2.55f))
        {
            const float Floor=Plaza->Ground(Axis);
            const bool Sealed=Plaza->SoilBlocks(Axis,Base+FVector(0,0,6300));
            const bool Crater=Supported?(Floor<-1300&&Floor>-1500):
                (FMath::Abs(Floor)<1&&Plaza->Ground(Axis+FVector(6900,0,0))<-2250);
            const bool Pass=Crater&&Sealed&&Plaza->FallingRockCount()==0&&Loss()==0;
            UE_LOG(LogTemp,Display,TEXT("CaveIn %s z=%.1f blocked=%d loss=%.1f pass=%d"),
                Supported?TEXT("supported"):TEXT("miss"),Floor,Sealed,Loss(),Pass);
        }
        Snap(2.f,Supported?TEXT("CaveInSupported"):TEXT("CaveInMiss"));
        return;
    }

    // Use the game's rock material and tunnel key light, viewed from an
    // already excavated side gallery rather than a camera inside solid rock.
    const FVector Eye=Axis+FVector(-10800,1510,-7300);
    const FVector Focus=Axis+FVector(0,0,-7090);
    Lens->SetFieldOfView(86);
    Lens->SetWorldLocationAndRotation(Eye,(Focus-Eye).Rotation());
    Flash->SetActorLocation(Axis+FVector(-3620,2430,-5900));
    Flash->GetLightComponent()->SetLightColor(FLinearColor(.68f,.85f,1.f));
    Flash->GetLightComponent()->SetIntensity(3300000.f);
    MuzzleTime=.12f;
    if(Dodge)Snap(2.7f,TEXT("CaveInEscape"));
    else
    {
        Snap(.82f,TEXT("CaveInRoof"));
        Snap(2.67f,TEXT("CaveInFall"));
        Snap(2.85f,TEXT("CaveInStrike"));
        Snap(3.47f,TEXT("CaveInAfter"));
    }
    if(At(Start+5.95f))
    {
        const bool Finished=Plaza->FallingRockCount()==0;
        if(Dodge)
        {
            const double Distance=FVector::Distance(Enemy.Base,Base);
            UE_LOG(LogTemp,Display,TEXT("CaveIn dodge distance=%.1f loss=%.1f settled=%d pass=%d"),
                Distance,Loss(),Finished,Distance>5800&&Loss()==0&&Finished);
        }
        else
        {
            UE_LOG(LogTemp,Display,TEXT("CaveIn hit loss=%.1f settled=%d pass=%d"),Loss(),Finished,Loss()>0&&Finished);
            const float Floor=Plaza->Ground(Axis);
            FCollisionQueryParams Query(SCENE_QUERY_STAT(CaveInFloor),true);
            TInlineComponentArray<UProceduralMeshComponent*> Components(Plaza.Get());
            double First=-MAX_dbl;
            for(auto* Tile:Components)if(Tile->ComponentHasTag(TEXT("CantonSoil")))
            {
                FHitResult Hit;
                if(Tile->LineTraceComponent(Hit,Axis+FVector(0,0,200),Axis-FVector(0,0,17000),Query))
                    First=FMath::Max(First,Hit.ImpactPoint.Z);
            }
            const bool Clear=!Plaza->SoilBlocks(Axis,Base+FVector(0,0,3800));
            const bool Pass=Clear&&Floor<-12400&&FMath::Abs(First-Floor)<45;
            UE_LOG(LogTemp,Display,TEXT("CaveIn retained floor=%.1f mesh=%.1f clear=%d pass=%d"),
                Floor,First,Clear,Pass);
        }
    }
    if(At(19.2f))
    {
        FVector Site(-17000.,18000.,0.);
        Site.Z=Plaza->Grade(Site);
        Plaza->Excavate(Site-FVector(0,0,2860.),2800.);
        UE_LOG(LogTemp,Display,TEXT("Cave thin roof rocks=%d depth=%.1f pass=%d"),Plaza->FallingRockCount(),
            Site.Z-Plaza->Ground(Site),Plaza->FallingRockCount()>0&&Plaza->Ground(Site)<Site.Z-5400.);
    }
    if(At(19.45f))PC->ConsoleCommand(TEXT("quit"));
}
#endif
