#include "CantonBattle.h"
#include "Camera/CameraComponent.h"
#include "Components/StaticMeshComponent.h"
#include "Engine/World.h"
#include "ProceduralMeshComponent.h"

bool ACantonPilot::IsSweepGesture(double Dot)
{
    return Dot>.25 && Dot<=FMath::Cos(FMath::DegreesToRadians(.85));
}

// 以按下瞬间的视平面承接两端。准星越过近处墙面时，轨迹不会跳到机甲背后。
void ACantonPilot::DrawBeamPath(ACantonCommander* PC)
{
    if(!bDrawingBeam)
    {
        BeamPlaneNormal=SightRay();
        const FVector Eye=Lens->GetComponentLocation();
        const double Depth=FMath::Max((Battle->Rival->Frame().Base-Eye).Dot(BeamPlaneNormal),
            (Frame().Base-Eye).Dot(BeamPlaneNormal)+2400.);
        BeamFrom=BeamTo=Eye+BeamPlaneNormal*Depth;
        bDrawingBeam=true;
    }
    if(PC->WasInputKeyJustPressed(EKeys::Escape)||PC->IsInputKeyDown(EKeys::RightMouseButton)
        ||!Arms->Equipped(EMechAction::Pulse))
    {
        bDrawingBeam=false;
        return;
    }
    const FVector Ray=SightRay();
    const FVector Eye=Lens->GetComponentLocation();
    const double Dot=Ray.Dot(BeamPlaneNormal);
    if(Dot>.25)BeamTo=Eye+Ray*((BeamFrom-Eye).Dot(BeamPlaneNormal)/Dot);
    if(PC->IsInputKeyDown(EKeys::LeftMouseButton))return;
    bDrawingBeam=false;
    if(Dot<=.25||!PC->WasInputKeyJustReleased(EKeys::LeftMouseButton))return;
    if(!IsSweepGesture(Dot))
    {
        if(Arms->Spend(EMechAction::Pulse))Fire(0);
        return;
    }
    if(!Arms->Spend(EMechAction::Sweep))return;
    const FVector Start=Arms->Port(false);
    const double Angle=FMath::Acos((BeamFrom-Start).GetSafeNormal().Dot((BeamTo-Start).GetSafeNormal()));
    BeamSteps=2*FMath::Max(18,FMath::CeilToInt(Angle*35.));
    NextBeamStep=0;
    BeamHits.Reset();
    BeamCut.Reset();
    SprayClock=0;
    PulseAge=0;
    bSweeping=true;
    SweepLeft=1.96f+.37f;
    Cue(Sfx::Charge,.33f);
    UE_LOG(LogTemp,Display,TEXT("Beam path steps=%d span=%.0f"),BeamSteps,FVector::Distance(BeamFrom,BeamTo));
}

void ACantonPilot::EndBeam()
{
    if(bSweeping)
    {
        Release(Sfx::Charge,.035f);
        Release(Sfx::Laser,.075f);
    }
    bSweeping=bDrawingBeam=false;
    SweepLeft=0;
    BeamSteps=0;
    SprayClock=0;
    PulseAge=0;
    Beam->SetVisibility(false,true);
    BeamSource->SetVisibility(false);
    BeamImpact->SetVisibility(false);
}

void ACantonPilot::AdvanceBeamPath(float Dt)
{
    if(!Arms->Equipped(EMechAction::Sweep)){EndBeam();return;}
    SweepLeft=FMath::Max(0.f,SweepLeft-Dt);
    const float Alpha=FMath::Clamp(1.f-SweepLeft/1.96f,0.f,1.f);
    auto& F=Frame();
    const FVector Pivot=F.Parts.FindChecked("UpperR").Mesh->GetComponentLocation();
    const FRotator Track=(FMath::Lerp(BeamFrom,BeamTo,Alpha)-Pivot).Rotation();
    F.ArmYaw=FMath::Clamp(float(FMath::FindDeltaAngleDegrees(double(F.Yaw),Track.Yaw)),-84.f,84.f);
    F.AimPitch=FMath::Clamp(float(Track.Pitch),-72.f,72.f);
    F.ArmLift=F.AimPitch*.58f;
    const FVector Start=Arms->Port(false);
    if(SweepLeft>1.96f)
    {
        ChargeLance(Start,1.f-(SweepLeft-1.96f)/.37f);
        return;
    }
    if(!NextBeamStep)Cue(Sfx::Laser,.40f);
    F.Recoil=.34f;
    // Present the exact aim every frame, even between damage samples.
    DrawCut(Start,FMath::Lerp(BeamFrom,BeamTo,Alpha),Dt);
    FCollisionQueryParams Query(SCENE_QUERY_STAT(CantonSweep),true,this);
    Query.bReturnFaceIndex=true;
    // 按角度采样，不以显示帧数决定伤害。掉帧时补齐中间射线。
    const int32 Last=FMath::FloorToInt(Alpha*BeamSteps);
    for(;bSweeping&&NextBeamStep<=Last;++NextBeamStep)
    {
        const FVector Goal=FMath::Lerp(BeamFrom,BeamTo,double(NextBeamStep)/BeamSteps);
        const FVector Path=(Goal-Start).GetSafeNormal()*26500;
        FHitResult Hit;
        if(Plaza->TraceWeapon(Hit,Start,Start+Path,Query))
        {
            if(Barrier&&Hit.GetComponent()==Barrier)
            {
                if(!BeamHits.Contains("Wall")){BeamHits.Add("Wall");HitWall(38);}
            }
            else if(Hit.GetActor()==Battle->Rival&&Hit.GetComponent()&&!Hit.GetComponent()->ComponentTags.IsEmpty())
            {
                const FName Joint=Hit.GetComponent()->ComponentTags[0];
                const FName Section=FCombatFrame::Section(Joint);
                if(!BeamHits.Contains(Section))
                {
                    BeamHits.Add(Section);
                    ReportContact(0,Hit.ImpactPoint,Hit,false);
                    Damage(1,Joint,Hit.ImpactPoint,Section=="Body"?42:50,330);
                }
            }
            else if(!BeamCut||FVector::DistSquared(*BeamCut,Hit.ImpactPoint)>600.*600.)
            {
                BeamCut=Hit.ImpactPoint;
                Plaza->StrikeSurface(Hit.ImpactPoint,560,Hit.TraceEnd-Hit.TraceStart,560);
                ReportContact(0,Hit.ImpactPoint,Hit,false);
            }
        }
        if(!bSweeping)return;
    }
    if(SweepLeft<=0)
    {
        UE_LOG(LogTemp,Display,TEXT("Beam finished samples=%d groups=%d"),NextBeamStep,BeamHits.Num());
        EndBeam();
        Arms->Cooldown=.12f;
    }
}
