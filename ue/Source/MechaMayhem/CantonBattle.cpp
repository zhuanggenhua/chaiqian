#include "CantonBattle.h"
#include "SeismicContact.h"
#include "CantonArena.h"
#include "Presentation/CollapseFX.h"
#include "ProceduralMeshComponent.h"
#include "Camera/CameraComponent.h"
#include "Camera/PlayerCameraManager.h"
#include "Components/PointLightComponent.h"
#include "Components/StaticMeshComponent.h"
#include "Engine/Canvas.h"
#include "Engine/PointLight.h"
#include "Engine/StaticMeshActor.h"
#include "Engine/World.h"
#include "Engine/GameViewportClient.h"
#include "EngineUtils.h"
#include "GameFramework/PlayerController.h"
#include "GameFramework/PlayerInput.h"
#include "Kismet/GameplayStatics.h"
#include "InputCoreTypes.h"


ACantonPilot::ACantonPilot()
{
    Lens=CreateDefaultSubobject<UCameraComponent>(TEXT("Lens"));
    Lens->SetupAttachment(RootComponent);
    Lens->SetFieldOfView(80);
}

void ACantonPilot::SetPilotInputMode(APlayerController* PC,bool bShowPointer)
{
    PC->SetShowMouseCursor(bShowPointer);
    if(bShowPointer)PC->SetInputMode(FInputModeGameAndUI().SetHideCursorDuringCapture(false));
    else PC->SetInputMode(FInputModeGameOnly());
#if !WITH_EDITOR && !UE_BUILD_SHIPPING
    // Both UE input modes re-enable the desktop viewport. Reapply isolation
    // during the transition itself, before the next batch of platform events.
    // Trial inputs still travel through PlayerController::InputKey.
    if(TrialActive())
    {
        if(auto* Client=GetWorld()->GetGameViewport())
        {
            Client->SetIgnoreInput(true);
            UE_LOG(LogTemp,Display,TEXT("Canton trial input mode cursor=%d isolated=%d"),bShowPointer,Client->IgnoreInput());
        }
    }
#endif
}

void ACantonPilot::InitializeBattle(ACantonState* Match)
{
    Battle=Match;
    bCockpit=!TrialActive()||FParse::Param(FCommandLine::Get(),TEXT("AvenueTrial"))||
        FParse::Param(FCommandLine::Get(),TEXT("UndercutTrial"));
    if(bCockpit)
    {
        auto& Rival=Match->Rival->Frame();
        Frame().Base=FVector(-7200,32800,0);
        Rival.Base=FVector(7200,32800,0);
        Frame().Base.Z=Plaza->Ground(Frame().Base);
        Rival.Base.Z=Plaza->Ground(Rival.Base);
        Frame().Yaw=0;
        Rival.Yaw=180;
        Match->Rival->SetActorLocation(Rival.Base);
    }
    else
    {
        // Preserve the initial conditions of existing migration comparisons.
        const FVector RivalBase=Match->Rival->Frame().Base;
        Frame().Base=RivalBase+12000.*(Frame().Base-RivalBase).GetSafeNormal2D();
    }
    SetActorLocation(Frame().Base);
    Plaza->OnBreach.AddUObject(this,&ACantonPilot::OnBreach);
    Plaza->OnCollapse.AddUObject(this,&ACantonPilot::OnCollapse);
    Plaza->OnDebrisHit.AddUObject(this,&ACantonPilot::OnDebrisHit);
    Plaza->OnRockHit.AddUObject(this,&ACantonPilot::RockContact);
    Plaza->OnRubbleImpact.AddUObject(this,&ACantonPilot::OnRubbleImpact);
    Plaza->OnGlassBreak.AddUObject(this,&ACantonPilot::OnGlassBreak);
    Plaza->OnStructureStress.AddUObject(this,&ACantonPilot::OnStructureStress);
    Plaza->OnStructureTear.AddUObject(this,&ACantonPilot::OnStructureTear);
    Plaza->OnPavementBreak.AddUObject(this,&ACantonPilot::OnPavementBreak);
    Plaza->OnShardHit.AddUObject(this,&ACantonPilot::OnShardHit);
    Drive->OnStep.AddUObject(this,&ACantonPilot::OnFootstep,true);
    Battle->Rival->Drive->OnStep.AddUObject(this,&ACantonPilot::OnFootstep,false);
    Flash=GetWorld()->SpawnActor<APointLight>();
    auto* Bulb=CastChecked<UPointLightComponent>(Flash->GetLightComponent());
    Bulb->SetMobility(EComponentMobility::Movable);
    Bulb->SetCastShadows(false);
    Bulb->SetAttenuationRadius(2900);
    Bulb->SetLightColor(FLinearColor(1,.43f,.12f));
    Bulb->SetIntensity(0);
    Yaw=(Battle->Rival->Frame().Base-Frame().Base).Rotation().Yaw;
    Pitch=-1.f;
    SetupPresentation();
    Workshop();
    if(Fittings.Num()!=KitCount||Fittings.Contains(nullptr)||!Plaza->Ready()||!Beam)
    {
        UE_LOG(LogTemp,Error,TEXT("Canton fabrication missing"));
        return;
    }
    if(auto* PC=GetWorld()->GetFirstPlayerController())
    {
        SetPilotInputMode(PC,true);
        BayInput(PC,0);
    }
    bReady=true;
    if(GetWorld()->URL.HasOption(TEXT("BackToBay")))Cue(Sfx::UiConfirm,.24f);
    UE_LOG(LogTemp, Display,TEXT("Canton ready, player %d, rival %d, distance %.1f m"),Frame().Parts.Num(),Battle->Rival->Frame().Parts.Num(),FVector::Dist(Frame().Base,Battle->Rival->Frame().Base)/100.);
}


void ACantonPilot::OnBreach(FVector At,float Radius,bool Tower)
{
    Puff(At,FVector::UpVector,Radius*1.6f,1.6f);
    Cue(Sfx::Collapse,Tower?.31f:.24f,Tower?.9f:1.06f,At);
}

void ACantonPilot::OnCollapse(){Cue(Sfx::TowerBreak,.59f,1.f,FVector(0,0,6600));}
void ACantonPilot::OnDebrisHit(FVector At)
{
    Shock=1;
    Cue(Sfx::TowerLand,.53f,1.f,At);
}

void ACantonPilot::OnRubbleImpact(FVector At)
{
    QueueBreakSound(Sfx::CollapseB,At,.72f);
}

void ACantonPilot::OnGlassBreak(FVector At)
{
    QueueBreakSound(Sfx::GlassB,At,.56f);
}

void ACantonPilot::OnStructureStress(FVector At,float Strength)
{
    QueueBreakSound(Sfx::Stress,At,Strength);
}

void ACantonPilot::OnStructureTear(FVector At,float Strength)
{
    QueueBreakSound(Sfx::Shear,At,Strength);
}

void ACantonPilot::OnPavementBreak(FVector At,float Strength)
{
    QueueBreakSound(Sfx::Paving,At,Strength);
}

void ACantonPilot::OnShardHit(FVector At,float Strength,bool Metal)
{
    QueueBreakSound(Metal?Sfx::Scrap:Sfx::Gravel,At,Strength);
}

void ACantonPilot::OnFootstep(FVector At,bool Right,bool Local)
{
    static constexpr Sfx Steps[]={Sfx::Step0,Sfx::Step1,Sfx::Step2,Sfx::Step3};
    const int32 Variation=Footfall[Local][Right]++%2;
    Cue(Steps[Variation*2+Right],Local?.38f:.24f,Local?.97f:.89f,At);
    Puff(At,FVector::UpVector,1240,.81f);
    if(Local)Shock=FMath::Max(Shock,.23f);
}
FVector ACantonPilot::SightRay() const
{
    return Lens->GetComponentQuat().RotateVector(FRotator(SightLift,0,0).Vector());
}
float ACantonPilot::SightHeight(float Height) const
{
    const float Slope=FMath::Tan(FMath::DegreesToRadians(SightLift));
    const float LensSlope=FMath::Tan(FMath::DegreesToRadians(.5f*Lens->FieldOfView));
    return Height*.5f*(1.f-Slope*Lens->AspectRatio/LensSlope);
}
void ACantonPilot::Camera()
{
    SightLift=0;
#if !UE_BUILD_SHIPPING
    if(bFractureCamera)return;
#endif
    const auto& F=Frame();
    if(Mode||bScout||bEntry||Drilling||Battle->bEnemyTurn||Battle->bEnded){Optic=0;bZoom=false;}
    int32 Width=0,Height=0;
    GetWorld()->GetFirstPlayerController()->GetViewportSize(Width,Height);
    const float Aspect=Height>0 ? float(Width)/Height : 16.f/9.f;
    Lens->SetAspectRatio(Aspect);
    if(Observer!=EObserver::Helm)
    {
        const bool Wide=Observer==EObserver::Skyline;
        const FVector Anchor=Wide?FVector(0,0,26100):LastRocketTarget.GetValue();
        const bool Elevated=Anchor.Z>2700.;
        FVector Look=Anchor+FVector(0,0,Elevated?1100:250);
        FVector Eye=Anchor+(Elevated?FVector(-8400,10500,2500):FVector(3350,3950,2300));
        float Fov=Elevated?52.f:46.f;
        if(Wide)Plaza->Skyline(Eye,Look,Fov);
        else if(FMath::Abs(Anchor.Y-32800.)<4100.&&FMath::Abs(Anchor.X)<9800.)
        {
            // Place the observer inside the street canyon, facing the struck side.
            const double Sign=Anchor.Y<32800.?1.:-1.;
            const bool Road=FMath::Abs(Anchor.Y-32800.)<1660.;
            const double Side=Anchor.X<0.?1.:-1.;
            const double X=FMath::Clamp(Anchor.X+Side*1910.,-1850.,1760.);
            Eye=FVector(X,32800.+Sign*1040.,FMath::Max(2150.,Anchor.Z+700.));
            Look=Anchor+FVector(0,Sign*280.,Anchor.Z<300.?-175.:430.);
            Fov=54.f;
            // Look across the street instead of along the drill shaft.
            if(!Road&&Anchor.Z>1350.)
            {
                // Below the shoulder line the drill can pass overhead
                // without obscuring the fracture across the upper storeys.
                Eye=FVector(Anchor.X+Side*2080.,32800.+Sign*1080.,890.);
                Look.Z=Anchor.Z+240.;
                Fov=58.f;
            }
            if(Road)
            {
                // Frame the rim against the curb and buildings, not an isolated
                // top view. Preserve an oblique view of the floor on a re-hit.
                const double Deck=Plaza->Grade(Anchor);
                Eye=FVector(Anchor.X+Side*2630.,32800.+Sign*740.,Deck+2430.);
                Look=Anchor-FVector(0,0,275.);
                Fov=60.f;
            }
            // The pilot's right arm and the opponent's drill can extend well
            // beyond the feet. Check real armor bounds before settling the lens.
            // A central ray alone misses a drill obscuring the top third.
            // Score the projected central window, reserving the largest
            // penalty for the actual impact. Never hide participating rigs.
            int32 Tested=0;
            auto Obstruction=[&](FVector P,uint32& FacadeMask)
            {
                ++Tested;
                const FVector Horizontal=FVector::CrossProduct(FVector::UpVector,Look-P).GetSafeNormal()*820.;
                // Visual envelopes may be missing from simplified physics
                // hulls. Sample the landing point, plume and both shoulders.
                FVector Ends[9];
                for(int I=-1;I<=1;++I)
                {
                    if(Road)
                    {
                        for(int J=0;J<=2;++J)
                        {
                            const FVector Focus=Anchor+Horizontal*(.68*I)+FVector(0.,0.,J*280.);
                            Ends[J*3+I+1]=FMath::Lerp(P,Focus,.96);
                        }
                    }
                    else Ends[I+1]=FMath::Lerp(P,Look+Horizontal*double(I),.58);
                }
                FacadeMask=Plaza->StreetFacadeMask(P,TConstArrayView<FVector>(Ends,Road?9:3));
                int Score=Plaza->StreetForegroundBlocked(P,Look)?3500:0;
                for(int32 K=0;K<(Road?9:3);++K)
                    if(FacadeMask&(1u<<K))Score+=K==1?240000:(K%3==1?28000:1200);
                // Trace only the foreground. A genuine impact on the back
                // of the shot should never cause a camera cut.
                for(int I=-1;I<=1;++I)
                {
                    const FVector End=FMath::Lerp(P,Look+Horizontal*double(I),.58);
                    if(GetWorld()->LineTraceTestByChannel(P,End,ECC_Visibility))
                        Score+=I==0?4000:85;
                }
                // A previously fallen wall can cover the last part of the
                // sightline even with the near half entirely clear. Sample
                // the real street contact and shoulders above it. This runs
                // when acquiring the shot, never tracks the new explosion.
                if(Road)
                {
                    for(int I=-1;I<=1;++I)
                    for(int J=0;J<=2;++J)
                    {
                        const FVector& Probe=Ends[J*3+I+1];
                        if(GetWorld()->LineTraceTestByChannel(P,Probe,ECC_Visibility))
                            Score+=I==0?(J==0?52000:1900):280;
                    }
                }
                for(const auto* Rig:{&Frame(),&Battle->Rival->Frame()})
                for(const auto& Item:Rig->Parts)
                {
                    const auto* Mesh=Item.Value.Mesh.Get();
                    if(!Mesh||Item.Value.Detached)continue;
                    const auto Box=Mesh->Bounds.GetBox().ExpandBy(75.);
                    if(Box.IsInside(P))return 500000;
                    for(int I=-1;I<=1;++I)for(int J=-1;J<=1;++J)
                    {
                        const FVector Ray=Look+Horizontal*double(I)+FVector(0,0,J*750.)-P;
                        if(FMath::LineBoxIntersection(Box,P,P+Ray,Ray))
                            Score+=(I==0&&J==0)?1000:((I==0||J==0)?16:3);
                    }
                }
                // Both augers are separate moving components, outside
                // the skeletal part list. Check their oriented local bounds.
                // A high facade fills a different fraction of the view at
                // every candidate. Project the protected area through the
                // actual lens instead of checking a fixed span in metres.
                const bool Tall=!Road&&Anchor.Z>1350.;
                const double HalfHeight=(Look-P).Size()*FMath::Tan(FMath::DegreesToRadians(Fov*.5));
                const FVector SideRay=Tall?Horizontal.GetSafeNormal()*HalfHeight*Aspect*.36:Horizontal;
                const FVector UpRay=Tall?(Look-P).Cross(SideRay).GetSafeNormal()*HalfHeight*.39:FVector(0.,0.,760.);
                for(const auto* Tool:{RivalBit.Get(),Fittings[0].Get()})
                {
                    if(!IsValid(Tool)||!Tool->IsVisible()||Tool->bHiddenInGame)continue;
                    const FTransform& FrameToWorld=Tool->GetComponentTransform();
                    const FBox ToolBox=Tool->GetLocalBounds().GetBox();
                    const FBox Box=ToolBox.ExpandBy(ToolBox.GetExtent().GetMin()*.25);
                    const FVector From=FrameToWorld.InverseTransformPosition(P);
                    if(Box.IsInside(From))return 500000;
                    for(int I=-2;I<=2;++I)for(int J=-1;J<=2;++J)
                    {
                        const FVector End=FrameToWorld.InverseTransformPosition(Look+SideRay*double(I)+UpRay*double(J));
                        if(FMath::LineBoxIntersection(Box,From,End,End-From))
                            Score+=I==0&&J==0?12000:(J>0&&FMath::Abs(I)<=1?1500:6);
                    }
                }
                return Score;
            };
            // Keep a composed impact view while the centre remains clear.
            // An arm brushing a peripheral probe must not cut to a new camera.
            // The current lens is reusable only if it is still looking at
            // this exact target from inside the street.
            const FVector LastEye=Lens->GetComponentLocation();
            const FVector LastToLook=Look-LastEye;
            const bool SameView=FMath::Abs(LastEye.Y-32800.)<2250.&&LastToLook.SizeSquared()>FMath::Square(500.)&&
                (LastEye+Lens->GetForwardVector()*LastToLook.Size()).Equals(Look,5.);
            // Falling walls and passing debris belong in the frame.
            // Do not jump through the falling structure as it crosses the lens.
            const bool Hold=SameView;
            if(Hold)Eye=LastEye;
            uint32 ChosenMask=0;
            int Best=Hold?0:Obstruction(Eye,ChosenMask);
            const uint32 PreferredMask=ChosenMask;
            if(Best)
            {
                const FVector Preferred=Eye;
                auto Consider=[&](FVector Test)
                {
                    if(!Best)return;
                    Test.Z=FMath::Max(Test.Z,720.);
                    uint32 Mask=0;
                    const int Score=Obstruction(Test,Mask);
                    if(Score<Best){Eye=Test;Best=Score;ChosenMask=Mask;}
                };
                if(Road)
                {
                    // A fallen block may cover the centre lane but leave
                    // the curb on the target side of the street open.
                    const double Ground=Plaza->Grade(Anchor);
                    for(double VigilZ:{2650.,3370.,4430.,5320.})
                    for(double Dx:{-2640.,2640.,-1270.,1270.})
                    for(double Dy:{0.,-950.*Sign,-1760.*Sign,-2120.*Sign,950.*Sign,1760.*Sign})
                        Consider(FVector(Anchor.X+Dx,32800.+Dy,Ground+VigilZ));
                }
                if(!Road&&Anchor.Z>1350.)
                {
                    // The carriageway can be completely spanned by a
                    // deployed tool. Include views on the facade side of
                    // the spindle, not just behind the attacking arm.
                    for(double SignStep:{-1.,1.})
                    for(double Level:{1180.,1870.,3150.,4680.})
                    for(double Distance:{790.,1450.,2010.})
                        Consider(FVector(Anchor.X+SignStep*2180.,32800.-Sign*Distance,Level));
                    // Look across the carriageway first. A shot down the
                    // sidewalk puts the camera directly under the drill
                    // and among the lamp heads as the framing changes.
                    for(double Distance:{1340.,450.})
                    for(double Level:{890.,1170.,1560.,2170.,3400.,4820.,6350.})
                    for(double SideStep:{-1800.,-2800.,-1150.,-3780.,0.,1150.,2370.})
                        Consider(FVector(Anchor.X+SideStep,32800.+Sign*Distance,Level));
                }
                for(double Offset:{0.,-620.,620.,-1150.,1150.})
                for(double LiftCm:{0.,-430.,560.,1450.})
                    Consider(Preferred+FVector(Offset,0.,LiftCm));
            }
            if(!Hold)
                UE_LOG(LogTemp,Display,TEXT("Canton impact view road=%d target=%s eye=%s tested=%d facadeBefore=%x facadeAfter=%x facadeCentreClear=%d score=%d"),
                    int32(Road),*Anchor.ToCompactString(),*Eye.ToCompactString(),Tested,
                    PreferredMask,ChosenMask,int32((ChosenMask&2u)==0),Best);
        }
        Lens->SetFieldOfView(2.f*FMath::RadiansToDegrees(FMath::Atan(FMath::Tan(FMath::DegreesToRadians(.5f*Fov))*Aspect)));
        Lens->SetWorldLocationAndRotation(Eye,(Look-Eye).Rotation());
        return;
    }
    const bool Tactical=Mode||bScout;
    const float Vertical=Tactical?52.f:Drilling==2?(bCockpit?65.f:88.f):bCockpit?66.f:59.f;
    const float HalfSpan=FMath::Tan(FMath::DegreesToRadians(Vertical*.5f))*FMath::Max(1.32f,Aspect);
    Lens->SetFieldOfView(2.f*FMath::RadiansToDegrees(FMath::Atan(HalfSpan/(1.f+Optic*1.5f))));
    const FRotator View(Pitch+(bReduced?0.f:F.Recoil*.85f+Shock*FMath::Sin(Elapsed*67)*.55f),Yaw,0);
    const float K=920.f*F.Scale;
    const FRotator Heading(0,Yaw,0);
    if(Mode)
    {
        const double Span=FMath::Max(double(CantonArena::South-CantonArena::North),double(CantonArena::East-CantonArena::West)/Aspect);
        Lens->SetWorldLocationAndRotation(FVector(.5*(CantonArena::West+CantonArena::East),.5*(CantonArena::North+CantonArena::South),
            Span*.54/FMath::Tan(FMath::DegreesToRadians(.5f*Vertical))),FRotator(-90,-90,0));
        return;
    }
    if(bScout)
    {
        const FVector Anchor=F.Base+FVector(0,0,1800);
        const FRotator ScoutView(FMath::Clamp(Pitch-52,-84.f,-28.f),Yaw,0);
        Lens->SetWorldLocationAndRotation(Anchor-ScoutView.Vector()*19300,ScoutView);
        return;
    }
    // Keep the observer in air while the chassis sinks. Use the same
    // excavated intervals as the drill camera to stay inside the shaft.
    if(F.Base.Z<-3000&&((!Drilling&&DownSpeed>0)||F.Base.Z<=CantonArena::Lava||Battle->MagmaVictim==0))
    {
        constexpr double Level=CantonArena::Lava;
        // Look down over the head rather than through an arm or the auger.
        // A single height reference also keeps the lens out of the pool
        // once the last piece of armor has gone under.
        FVector Focus=F.Base;
        Focus.Z=FMath::Max(Level+150.,F.Base.Z+4070.*F.Scale);
        FVector Pivot=F.Base;
        Pivot.Z=FMath::Max(Level+5900.,F.Base.Z+10800.*F.Scale);
        const FVector Offset=Heading.RotateVector(FVector(2140,-810,0));
        const FVector Eye=Pivot.Z>0?Pivot+Offset:Plaza->TunnelEye(Pivot,Pivot+Offset);
        Lens->SetFieldOfView(94.f);
        Lens->SetWorldLocationAndRotation(Eye,(Focus-Eye).Rotation());
        return;
    }
    if(Drilling==2)
    {
        const FVector Pivot=F.Base+FVector(0,0,3800);
        const float TunnelPitch=FMath::Clamp(Pitch-7.5f,-50.f,36.f);
        const double Reach=2.3*FMath::Cos(FMath::DegreesToRadians(TunnelPitch));
        const FVector Rig=Heading.RotateVector((bCockpit?FVector(1.42,0,5.94):FVector(-Reach,-4.05,6.95))*K);
        const FVector Eye=Plaza->TunnelEye(Pivot,F.Base+Rig);
        if(bCockpit)
            Lens->SetWorldLocationAndRotation(Eye,FRotator(Pitch,Yaw,0));
        else
        {
            Lens->SetWorldLocationAndRotation(Eye,FRotator(TunnelPitch,Yaw+13.18,0));
        }
        const FVector Forward=FRotator(Pitch+9.74f,Yaw,0).Vector();
        Flash->SetActorLocation(Pivot+Forward*5280.+FVector(0,0,460));
        Flash->GetLightComponent()->SetLightColor(FLinearColor(.42f,.86f,1.f));
        Flash->GetLightComponent()->SetIntensity(bCockpit?(bReduced?2200000.f:4800000.f):(bReduced?6500000.f:12400000.f));
        MuzzleTime=.04f;
        return;
    }
    if(bCockpit&&!Drilling)
    {
        const float Walk=bReduced?0.f:F.Movement;
        const FVector Seat(1.42-.12*F.Recoil,.043*Walk*FMath::Sin(F.Stride),
            6.29+.035*Walk*FMath::Cos(F.Stride*2.)-.046*F.Recoil);
        const FVector Eye=F.Base+Heading.RotateVector(Seat*K);
        Lens->SetWorldLocationAndRotation(Eye,bEntry?(Entry-Eye).Rotation():View+FRotator(-8.45,0,0));
        return;
    }
    if(Drilling==1||Drilling==3)
    {
        // Keep the horizon and the mouth of the tunnel in view as the hull
        // passes underground. Match the external rig in three/src/helm.js.
        const bool Dive=Drilling==1;
        const double Tilt=Dive?-.59:-.36;
        const double Boom=Dive?12.3:18.5;
        const double Focus=Dive?5.6:3.3+2.3*FMath::SmoothStep(.43f,1.23f,ToolTime);
        const double RiseOrbit=Dive||bReduced?0.:.94*FMath::SmoothStep(0.f,.52f,ToolTime)
            *(1.-FMath::SmoothStep(1.64f,2.63f,ToolTime));
        const FRotator ViewAxis(0,Yaw+FMath::RadiansToDegrees(RiseOrbit),0);
        const FVector Offset(-Boom*FMath::Cos(Tilt),4.85,Focus-Boom*FMath::Sin(Tilt));
        const FVector Eye=FVector(F.Base.X,F.Base.Y,0)+ViewAxis.RotateVector(Offset*K);
        Lens->SetWorldLocationAndRotation(Eye,FRotator(FMath::RadiansToDegrees(Tilt),ViewAxis.Yaw,0));
        return;
    }
    // Web helm: -0.165 radians at rest and an extra -0.026 for chase.
    // The camera looks down the street; the sight remains above centre.
    const float Tilt=FMath::Clamp(float(View.Pitch)-9.94f,-61.3f,22.35f);
    const float Arm=12.8f*K;
    const float Side=(Arms->Build.Slot[1]?-8.48f:8.72f)*K;
    const float Theta=FMath::DegreesToRadians(Tilt);
    const float Run=Arm*FMath::Cos(Theta);
    FVector Eye=F.Base+Heading.RotateVector(FVector(-Run-.37f*K*F.Recoil,Side,5.25f*K-Arm*FMath::Sin(Theta)));
    if(F.Base.Z<-1300)
        Eye=Plaza->TunnelEye(F.Base+FVector(0,0,3800),Eye);
    else Eye.Z=FMath::Max(200.,Eye.Z);
    // Converge along the hull bearing. Zoom shifts the framing to the
    // optical axis without changing the firing ray or its hit location.
    const float Depth=FMath::Clamp(float(FVector::Dist2D(Battle->Rival->Frame().Base,F.Base)),3200.f,16500.f);
    FRotator Angle(Tilt,Yaw-FMath::RadiansToDegrees(FMath::Atan2(Side,Depth+Run)),0);
    const float Lift=8.45f*Depth/(Depth+Run);
    Angle.Pitch+=Optic*Lift;
    SightLift=(1.f-Optic)*Lift;
    if(!bReduced&&((Swing>0&&F.Biped.Hammer.Powered())||Dash>0))
    {
        const bool Charge=Dash>0;
        const float T=Charge?1-Dash/.76f:1-Swing/F.Biped.Hammer.Duration();
        const float Blend=FMath::SmoothStep(.05f,.49f,T)*(1-FMath::SmoothStep(.70f,1.f,T));
        const FVector Pivot=F.Base+Heading.RotateVector(FVector(3,0,Charge?4.52:5.37)*K);
        const FVector SideEye=Pivot+Heading.RotateVector(FVector(-6.6,Charge?-12.8:12.8,3.52)*K);
        Angle=FQuat::Slerp(Angle.Quaternion(),(Pivot-SideEye).Rotation().Quaternion(),Blend).Rotator();
        Eye=FMath::Lerp(Eye,SideEye,Blend);
    }
    Lens->SetWorldLocationAndRotation(Eye,Angle);
}


bool ACantonPilot::MuzzleBlocked(AMechPawn* Shooter,FName Support,FVector End,FHitResult& Obstacle,bool bReport) const
{
    const FVector Start=Shooter->Frame().Parts.FindChecked(Support).Mesh->GetComponentLocation();
    FCollisionQueryParams Q(SCENE_QUERY_STAT(BoreClearance),true,Shooter);
    Q.bReturnFaceIndex=true;
    FHitResult First;
    if(!Plaza->TraceWeapon(First,Start,End,Q))return false;
    Obstacle=First;
    if(bReport)UE_LOG(LogTemp,Display,TEXT("Canton muzzle intercepted mount=%s actor=%s"),*Support.ToString(),*GetNameSafe(First.GetActor()));
    return true;
}

void ACantonPilot::Fire(int32 Who,FName Focus,bool HeavyAI,bool Burst)
{
    AMechPawn* Shooter=Who?Battle->Rival.Get():this;

    const bool Heavy=Who?HeavyAI:Arms->Selected==EMechAction::Gun;
    const auto Signal=Who?FSeismicContact::Observe(*Shooter,*this):FSeismicContact{};
    const bool Blind=Who&&Signal.Buried&&!Shooter->bBoring;
    const FVector Aim=Blind?Signal.Position:Who?Frame().Parts.FindChecked(Focus).Mesh->Bounds.Origin:AimPoint();
    if(Blind)UE_LOG(LogTemp,Display,TEXT("Surface suppression estimate=%s heavy=%d"),*Aim.ToCompactString(),Heavy);
    FVector Muzzle;
    FHitResult Hit;
    if(Heavy)
    {
        Muzzle=Shooter->Arms->Port(true);
        Shooter->Arms->Cooldown=.72f;
        Shooter->Frame().Cannon=1;
        if(MuzzleBlocked(Shooter,"Gun",Muzzle,Hit))
        {
            ReportContact(Who,Hit.ImpactPoint,Hit,true);
            ResolveShot(Who,true,false,Hit);
            return;
        }
        const double Speed=Shooter->Arms->Build.Slot[2]==2?21600.:14500.;
        const FVector Delta=Aim-Muzzle;
        // Solve the low arc. Keep a free shot along the sight if beyond range.
        const double G=981.,V2=Speed*Speed;
        const double Disc=V2*V2-G*(G*Delta.SizeSquared2D()+2*Delta.Z*V2);
        FVector Velocity=Delta.GetSafeNormal()*Speed;
        if(Disc>=0)
        {
            const double Time=FMath::Sqrt(2.*Delta.SizeSquared()/(V2-G*Delta.Z+FMath::Sqrt(Disc)));
            if(Time>.0001)Velocity=Delta/Time+FVector(0,0,.5*G*Time);
        }
        FFlight& Shot=Rockets.AddDefaulted_GetRef();
        Shot.Start=Shot.Last=Muzzle;
        Shot.Shell=true;Shot.Shooter=Who;Shot.Slot=3;Shot.Duration=3.8f;Shot.Via=Velocity;
        Flash->SetActorLocation(Muzzle);
        Flash->GetLightComponent()->SetLightColor(FLinearColor(1,.43f,.12f));
        Flash->GetLightComponent()->SetIntensity(bReduced?1200000:14000000);
        MuzzleTime=.1f;
        Puff(Muzzle,Velocity.GetSafeNormal(),1300,.54f,true);
        Cue(Speed>15000?Sfx::Rail:Sfx::Main,Who?.43f:.58f,Who?.93f:1.f,Muzzle);
        UE_LOG(LogTemp,Display,TEXT("Cannon launched shooter=%d speed=%.0f muzzle=%s aim=%s"),Who,Velocity.Size(),*Muzzle.ToCompactString(),*Aim.ToCompactString());
        return;
    }
    bool bHit=Shooter->Arms->TraceShot(false,Aim,Muzzle,Hit);
    if(!Burst&&MuzzleBlocked(Shooter,"Rifle",Muzzle,Hit))
    {
        Muzzle=Shooter->Frame().Parts.FindChecked("Rifle").Mesh->GetComponentLocation();
        bHit=true;
    }
    if(Who||Burst)
    {
        MuzzleTime=.056f;
        Flash->SetActorLocation(Muzzle);
        Flash->GetLightComponent()->SetLightColor(FLinearColor(1,.43f,.12f));
        Flash->GetLightComponent()->SetIntensity(bReduced?1200000:14000000);
    }
    UE_LOG(LogTemp,Display,TEXT("Canton shot %d from %s to %s target %s"),Who,*Muzzle.ToCompactString(),*Aim.ToCompactString(),*GetNameSafe(Hit.GetActor()));
    ReportShot(Who,Muzzle,bHit?Hit.ImpactPoint:Muzzle+(Aim-Muzzle).GetSafeNormal()*41000,Hit);
    if(!bHit)return;
    ResolveShot(Who,false,Burst,Hit);
}

void ACantonPilot::ResolveShot(int32 Who,bool Heavy,bool Burst,const FHitResult& Hit)
{
    AMechPawn* Target=Who?this:Battle->Rival.Get();
    if(Barrier&&Hit.GetComponent()==Barrier){HitWall(Who?27:Heavy?32:Burst?4:14);return;}
    // Only the actual first hit on the deployed arm plate absorbs a round.
    if(Who&&Hit.GetComponent()==Fittings[1]&&Arms->Equipped(EMechAction::Wall))
    {
        const float Loss=Heavy?11.f:5.f;
        Damage(0,"ForeL",Hit.ImpactPoint,Loss,275);
        Debris(Hit.ImpactPoint,Hit.ImpactNormal,410,true);
        Cue(Sfx::Shield,.42f,.82f,Hit.ImpactPoint);
        UE_LOG(LogTemp,Display,TEXT("Shield plate hit amount=%.0f"),Loss);
        return;
    }
    if(Heavy&&!Who)
    {
        const bool Direct=Hit.GetActor()==Target&&Hit.GetComponent()&&!Hit.GetComponent()->ComponentTags.IsEmpty();
        Blast(Hit.ImpactPoint,2800,1.52f,Direct?1:-1,Direct?Hit.GetComponent()->ComponentTags[0]:NAME_None,&Hit);
        return;
    }
    if(Hit.GetActor()!=Target)
    {
        if(Heavy)
        {
            const bool Cover=Who&&Drilling==2&&!Battle->Rival->bBoring&&Hit.GetActor()==Plaza;
            Blast(Hit.ImpactPoint,Who&&!Cover?680:2800,0,-1,NAME_None,&Hit);
            return;
        }
        float Size=bSweeping?1120.f:380.f;
        const bool Dig=Hit.GetActor()==Plaza||Hit.ImpactPoint.Z<90;
        Plaza->StrikeSurface(Hit.ImpactPoint,Size,Hit.TraceEnd-Hit.TraceStart,Dig?Size:0.f,Size*.37f);
        Puff(Hit.ImpactPoint,Hit.ImpactNormal,Size*1.2f,1.3f);
        return;
    }
    if(!Hit.GetComponent()||Hit.GetComponent()->ComponentTags.IsEmpty())return;
    const FName Key=Hit.GetComponent()->ComponentTags[0];
    Damage(1-Who,Key,Hit.ImpactPoint,Who?(Heavy?18.f:9.f):Heavy?32.f:Burst?4.f:bSweeping?3.f:15.f,Heavy?345.f:198.f);
}

void ACantonPilot::Command(ACantonCommander* PC,float Dt)
{
    if(!bReady)return;
#if !UE_BUILD_SHIPPING
    static const FString Study=[] { FString Clip; FParse::Value(FCommandLine::Get(),TEXT("RigStudy="),Clip); return Clip; }();
    if(!Study.IsEmpty())
    {
        extern void RecordCantonRig(ACantonPilot&,ACantonCommander&,UCameraComponent&,const FString&);
        RecordCantonRig(*this,*PC,*Lens,Study);
        return;
    }
    Trial(PC,Dt);
#endif
    WorldFeedback(Dt);
    if(!bBay)PollDeck(PC);
    LossTime=FMath::Max(0.f,LossTime-Dt);
    auto Pressed=[&](FKey K){return K==DeckKey||PC->WasInputKeyJustPressed(K);};
    if(Pressed(EKeys::M))
    {
        bMuted=!bMuted;
        if(bMuted)StopAudio();
        else Cue(Sfx::UiConfirm,.22f);
    }
    UpdateAudio();
    if(bHelp)
    {
        if(Pressed(EKeys::Escape)||Pressed(EKeys::H))
        {
            bHelp=false;Cue(Sfx::UiSelect,.18f);
            UE_LOG(LogTemp,Display,TEXT("Canton controls open=0"));
        }
        return;
    }
    if(Pressed(EKeys::L))
    {
        bReduced=!bReduced;Cue(Sfx::UiSelect,.18f);
        UCantonCollapseFX::SetReduced(*Plaza,bReduced);
    }
    if(bBay){BayInput(PC,Dt);return;}
    if(Pressed(EKeys::B)){UGameplayStatics::OpenLevel(this,TEXT("/Game/Maps/Canton"),true,bMuted?TEXT("MuteFX?BackToBay"):TEXT("BackToBay"));return;}
    if(Pressed(EKeys::R)||(Battle->bEnded&&Pressed(EKeys::Enter)))
    {
        UGameplayStatics::OpenLevel(this,TEXT("/Game/Maps/Canton"),true,bMuted?TEXT("Rematch?MuteFX"):TEXT("Rematch"));
        return;
    }
    if(Pressed(EKeys::H)&&!Battle->bEnded&&!Battle->bEnemyTurn&&!Busy()&&Drilling!=1&&Drilling!=3)
    {
        bDrawingBeam=false;
        ZoomTravel.Reset();
        bHelp=true;Cue(Sfx::UiConfirm,.22f);
        UE_LOG(LogTemp,Display,TEXT("Canton controls open=%d"),bHelp);
        return;
    }
    const EObserver LastView=Observer;
    const bool WasCockpit=bCockpit;
    if(Battle->bEnded||Drilling||bEntry||bScout||Mode)Observer=EObserver::Helm;
    else if(!bDrawingBeam&&!bSweeping&&!BurstLeft&&Swing<=0&&Dash<=0&&ThrowV.IsNearlyZero())
    {
        if(Pressed(EKeys::Escape))Observer=EObserver::Helm;
        if(Pressed(EKeys::P))Observer=Observer==EObserver::Skyline?EObserver::Helm:EObserver::Skyline;
        if(Pressed(EKeys::O)&&LastRocketTarget.IsSet())Observer=Observer==EObserver::Impact?EObserver::Helm:EObserver::Impact;
    }
    if(Observer!=LastView)Cue(Sfx::UiSelect,.19f);
    const bool Watching=Observer!=EObserver::Helm;
    if(Watching){ZoomTravel.Reset();bZoom=false;}
    if(!Watching&&!Mode&&!bScout&&Pressed(EKeys::V)){bCockpit=!bCockpit;Cue(Sfx::Transform,.27f,bCockpit?1.1f:.9f);}
    // These viewpoints are hundreds of metres apart. Invalidate temporal
    // lighting, fog and velocity history on the first frame of the new shot.
    if((Observer!=LastView||WasCockpit!=bCockpit)&&PC->PlayerCameraManager)
        PC->PlayerCameraManager->SetGameCameraCutThisFrame();
    // A collision may freeze the pose on precisely the frame of a selection.
    // Capture the selection here. Act still gates firing and resource use.
    if(!Watching&&(!Drilling||Drilling==2)&&!bDrawingBeam&&!bSweeping&&!BurstLeft&&!Battle->bEnemyTurn&&!Battle->bEnded)
    {
        using A=EMechAction;
        auto Choose=[&](FKey Key,A Choice)
        {
            if(!Pressed(Key))return;
            if((Drilling&&!TunnelWeapon(Choice))||!Arms->Equipped(Choice)||Arms->Reserve(Choice)==0)
            {
                Cue(Sfx::UiError,.22f);
                return;
            }
            if(Mode){Targets.Reset();Mode=0;}
            bEntry=false;
            bScout=false;
            Arms->Selected=Choice;
            Cue(Sfx::Latch,.25f);
            UE_LOG(LogTemp,Display,TEXT("Weapon selected action=%d freeze=%.3f swing=%.3f"),int(Choice),Freeze,Swing);
        };
        Choose(EKeys::One,A::Pulse);Choose(EKeys::Two,A::Rocket);
        Choose(EKeys::Five,A::Gun);Choose(EKeys::Seven,A::Burst);
        Choose(EKeys::F,A::Hammer);Choose(EKeys::C,A::Charge);
        Choose(EKeys::X,A::Wall);Choose(EKeys::G,A::ThrowBit);
    }
    // Only the part of this frame covered by hit stop is frozen. Rounding
    // every short contact up to a full frame changes travel through a wall.
    if(Freeze>0)
    {
        const float Pause=FMath::Min(Freeze,Dt);
        Freeze-=Pause;
        Dt-=Pause;
        if(Dt<=UE_SMALL_NUMBER)
        {
#if !UE_BUILD_SHIPPING
            BipedCamera();
#endif
            return;
        }
    }
    Arms->Cooldown=FMath::Max(0.f,Arms->Cooldown-Dt);
    HitPulse=FMath::Max(0.f,HitPulse-Dt);
    float DX,DY;
    PC->GetInputMouseDelta(DX,DY);
    const bool HammerPointer=HammerInput(PC,!Watching&&!Mode&&!bScout&&!bEntry&&!Drilling&&!bDeckCursor
        &&!Battle->bEnemyTurn&&!Battle->bEnded&&!bDrawingBeam&&!bDeckConsumed);
    if(Watching||Mode||bDeckCursor||HammerPointer){DX=0;DY=0;}
    else if(!Battle->bEnemyTurn&&!Battle->bEnded&&!bDrawingBeam)
    {
        const int32 Steer=int32(PC->IsInputKeyDown(EKeys::Right)||PC->IsInputKeyDown(EKeys::E))-int32(PC->IsInputKeyDown(EKeys::Left)||PC->IsInputKeyDown(EKeys::Q));
        Yaw+=FMath::RadiansToDegrees(1.45f)*Steer*Dt;
    }
    if(!HammerPointer&&!Watching&&!Mode&&!bScout&&!bEntry&&!Drilling&&!bDrawingBeam&&!Battle->bEnemyTurn&&!Battle->bEnded)
    {
        if(PC->WasInputKeyJustPressed(EKeys::RightMouseButton)&&!PC->IsInputKeyDown(EKeys::LeftShift)&&!PC->IsInputKeyDown(EKeys::RightShift)&&!bSweeping)
            ZoomTravel=FVector2D::ZeroVector;
        bool Tap=false;
        if(ZoomTravel)
        {
            // Test the pointer displacement before sensitivity and optical gain.
            *ZoomTravel+=FVector2D(PC->PlayerInput->GetRawKeyValue(EKeys::MouseX),PC->PlayerInput->GetRawKeyValue(EKeys::MouseY));
            const bool Drag=ZoomTravel->SizeSquared()>=25.;
            Tap=PC->WasInputKeyJustReleased(EKeys::RightMouseButton)&&!Drag;
            if(Drag||!PC->IsInputKeyDown(EKeys::RightMouseButton))
            {
                UE_LOG(LogTemp,Verbose,TEXT("Sight gesture distance=%.1f tap=%d"),ZoomTravel->Size(),Tap);
                ZoomTravel.Reset();
            }
        }
        const bool PreviousZoom=bZoom;
        if(Tap||PC->WasInputKeyJustPressed(EKeys::Z))bZoom=!bZoom;
        if(PC->WasInputKeyJustPressed(EKeys::MouseScrollUp))bZoom=true;
        if(PC->WasInputKeyJustPressed(EKeys::MouseScrollDown))bZoom=false;
        if(PreviousZoom!=bZoom)Cue(Sfx::UiSelect,.14f,bZoom?1.15f:.86f);
    }
    else ZoomTravel.Reset();
    Optic=FMath::Lerp(Optic,bZoom?1.f:0.f,1.f-FMath::Exp(-19.f*Dt));
    const float Gain=1-.58f*Optic;
    DX*=Gain;DY*=Gain;
    Yaw+=DX*.19f;
    Pitch=FMath::Clamp(Pitch+DY*.16f,-62.f,58.f);
    const bool Control=!Watching&&!Battle->bEnded&&!Battle->bEnemyTurn;
    if(Control&&!HammerPointer&&!Mode&&!bScout&&!bEntry&&(Drilling==0||Drilling==2)&&Swing<=0&&BurstLeft==0&&ThrowV.IsNearlyZero()&&Targets.IsEmpty())
        Drive->Move(PC->MovementAxis(),Yaw,Pitch,Dt,Drilling==2,Dash>0,Arms->Build.Slot[5]!=0,Battle->Rival->Frame().Base);
    else
    {
        // Finish an airborne turn even if the next input has already locked movement.
        auto& Chassis=Frame();
        Chassis.Yaw=Chassis.Biped.Turn(Chassis.Yaw,Chassis.Yaw,Dt,
            !Drilling&&Drive->Legs()==2&&Chassis.Fall<=0&&Chassis.Hull()>0);
        Chassis.Movement=FMath::FInterpTo(Chassis.Movement,0.f,Dt,8);
    }
    if(Control)
    {
        Camera();
        if(!Battle->bEnded&&!HammerPointer)Act(PC,Dt);
        if(!Battle->bEnded&&!Busy()&&!bDrawingBeam&&(Drilling==0||Drilling==2)&&Pressed(EKeys::Enter))
        {
            bEntry=false;bScout=false;
            GetWorld()->GetAuthGameMode<ACantonBattleMode>()->Pass();
        }
    }
    Kinetics(Dt);
    PrepareMotion(Dt);
    Animate(Dt,Drilling!=0||Frame().Biped.InterceptLift()>0);
    Battle->Rival->Animate(Dt,Battle->Rival->bBoring);
    ShoulderContacts(Dt);
    CabSway=FMath::FInterpTo(CabSway,FMath::Clamp(-DX*.11f,-2.f,2.f)+Frame().Bank*.11f,Dt,7);
    CabPitch=FMath::FInterpTo(CabPitch,Frame().Recoil*1.2f+Frame().Cannon*2.3f+Frame().Movement*FMath::Sin(Frame().Stride)*.55f,Dt,11);
    Camera();
    const bool Tracking=Arms->Selected==EMechAction::Burst&&!Drilling&&!bEntry&&!Mode&&!bScout&&!Battle->bEnemyTurn;
    Arms->AimRotary(Tracking?AimPoint():FVector::ZeroVector,Dt);
    AlignKits();
#if !UE_BUILD_SHIPPING
    BipedCamera();
#endif
    CheckMagma(Dt);
}
