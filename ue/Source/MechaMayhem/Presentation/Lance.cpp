#include "../CantonBattle.h"
#include "Camera/CameraComponent.h"
#include "Components/StaticMeshComponent.h"
#include "Components/PointLightComponent.h"
#include "Components/SpotLightComponent.h"
#include "Engine/PointLight.h"
#include "Engine/StaticMesh.h"
#include "Engine/World.h"
#include "Materials/MaterialInstanceDynamic.h"
#include "NiagaraFunctionLibrary.h"
#include "NiagaraSystem.h"

namespace CantonLance
{
    // Every plane owns a separate MID. A single transparent profile contains
    // both the hot filament and its halo, so translucent sort order is immaterial.
    static void Illuminate(UStaticMeshComponent* Plane,const FTransform& Pose,
        FLinearColor Core,FLinearColor Aura,float Gain)
    {
        auto* Mat=CastChecked<UMaterialInstanceDynamic>(Plane->GetMaterial(0));
        Mat->SetVectorParameterValue(TEXT("Core"),Core);
        Mat->SetVectorParameterValue(TEXT("Aura"),Aura);
        Mat->SetScalarParameterValue(TEXT("Gain"),Gain);
        Plane->SetWorldTransform(Pose);
        Plane->SetVisibility(true,true);
    }

    static void Flare(UStaticMeshComponent* Plane,FVector Eye,FVector Center,double Diameter,
        FLinearColor Core,FLinearColor Aura,float Gain)
    {
        const FQuat Face=FRotationMatrix::MakeFromZ((Eye-Center).GetSafeNormal()).ToQuat();
        Illuminate(Plane,FTransform(Face,Center,FVector(Diameter*.01,Diameter*.01,1)),Core,Aura,Gain);
    }
}

void ACantonPilot::SetupLance()
{
    auto* Plane=LoadObject<UStaticMesh>(nullptr,TEXT("/Engine/BasicShapes/Plane.Plane"));
    auto* Surface=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/Finish/Materials/M_Lance.M_Lance"));
    MetalSpray=LoadObject<UNiagaraSystem>(nullptr,TEXT("/Game/Finish/FX/NS_MetalSpray.NS_MetalSpray"));
    checkf(Plane&&Surface&&MetalSpray,TEXT("Generate laser materials and Niagara with Tools/Finish/CombatFx.py before cooking"));
    // Request renderer state while still in the bay, before first contact.
    if(MetalSpray)MetalSpray->PrecacheAssetPSOs();
    auto MakeLight=[&](bool Radial)
    {
        auto* C=NewObject<UStaticMeshComponent>(this);
        auto* Mat=UMaterialInstanceDynamic::Create(Surface,this);
        Mat->SetScalarParameterValue(TEXT("Radial"),Radial?1.f:0.f);
        C->SetStaticMesh(Plane);
        C->SetMobility(EComponentMobility::Movable);
        C->SetCollisionEnabled(ECollisionEnabled::NoCollision);
        C->SetCanEverAffectNavigation(false);
        C->SetCastShadow(false);
        C->SetMaterial(0,Mat);
        C->SetVisibility(false);
        C->RegisterComponent();
        C->PrecachePSOs();
        return C;
    };
    Beam=MakeLight(false);
    // The filament writes scene depth independently of translucent sprites.
    // Its local X follows the ribbon's exact start and first-hit end.
    auto* Filament=NewObject<UStaticMeshComponent>(this);
    Filament->SetupAttachment(Beam);
    Filament->SetStaticMesh(LoadObject<UStaticMesh>(nullptr,TEXT("/Engine/BasicShapes/Sphere.Sphere")));
    Filament->SetMaterial(0,UMaterialInstanceDynamic::Create(ArcSurface,this));
    Filament->SetCollisionEnabled(ECollisionEnabled::NoCollision);
    Filament->SetCanEverAffectNavigation(false);
    Filament->SetCastShadow(false);
    Filament->SetVisibility(false);
    Filament->RegisterComponent();
    Filament->PrecachePSOs();
    BeamSource=MakeLight(true);
    BeamImpact=MakeLight(true);
    UE_LOG(LogTemp,Display,TEXT("Lance ready ribbon=%s particles=%s"),*GetNameSafe(Surface),*GetNameSafe(MetalSpray));
}

void ACantonPilot::ChargeLance(FVector At,float Amount)
{
    const float Power=FMath::Clamp(Amount,0.f,1.f);
    const float Gain=(.32f+Power*Power*1.21f)*(bReduced?.32f:1.f);
    // Keep the bright focus just outside the muzzle shroud in chase view.
    // Stop short of close cover; this preview has no damage or contact emitters.
    const FVector Axis=(BeamFrom-At).GetSafeNormal();
    const double Extent=235.+425.*Power;
    FHitResult Occluder;
    FCollisionQueryParams Query(SCENE_QUERY_STAT(CantonCharge),true,this);
    const bool bObstructed=Plaza->TraceWeapon(Occluder,At,At+Axis*Extent,Query);
    const double Offset=bObstructed?FMath::Max(0.,double(Occluder.Distance)-35.):Extent;
    const FVector Focus=At+Axis*Offset;
    CantonLance::Flare(BeamSource,Lens->GetComponentLocation(),Focus,825.+1230.*Power,
        FLinearColor(19,12,26),FLinearColor(2.45f,.5f,6.f),Gain);
    Beam->SetVisibility(false,true);
    BeamImpact->SetVisibility(false);
    Flash->SetActorLocation(Focus);
    Flash->GetLightComponent()->SetLightColor(FLinearColor(.45f,.19f,1.f));
    Flash->GetLightComponent()->SetIntensity(2100000.f*Gain);
    MuzzleTime=.08f;
}

void ACantonPilot::DrawLance(FVector Start,FVector End,FVector Normal,float Gain,bool Sweep)
{
    const FVector Eye=Lens->GetComponentLocation();
    const FVector Axis=(End-Start).GetSafeNormal();
    const FVector Mid=(Start+End)*.5;
    const FVector View=(Eye-Mid).GetSafeNormal();
    const double Length=FVector::Distance(Start,End);
    const FLinearColor Aura=Sweep?FLinearColor(1.75f,.29f,5.f):FLinearColor(.12f,1.5f,3.05f);
    const FLinearColor Core=Sweep?FLinearColor(19,13,27):FLinearColor(10,25,30);
    // Width is the complete transparent envelope in cm, not core diameter.
    const double Width=(Sweep?940.:660.)*(.54+.46*Gain);
    const float Energy=Gain*(bReduced?.38f:1.f);
    if(Length>1.)
    {
        const FQuat Face=FRotationMatrix::MakeFromXZ(Axis,View).ToQuat();
        auto* Filament=CastChecked<UStaticMeshComponent>(Beam->GetChildComponent(0));
        auto* Metal=CastChecked<UMaterialInstanceDynamic>(Filament->GetMaterial(0));
        const FLinearColor Line=Sweep?FLinearColor(15,8,27):FLinearColor(3,19,34);
        Metal->SetVectorParameterValue(TEXT("Spark"),Line*Energy);
        const double Diameter=FMath::Max(2.,(Sweep?74.:93.)*Gain);
        Filament->SetRelativeScale3D(FVector(1.,Diameter/Width,Diameter*.01));
        CantonLance::Illuminate(Beam,FTransform(Face,Mid,FVector(Length*.01,Width*.01,1)),Core,Aura,Energy);
    }
    else Beam->SetVisibility(false,true);
    CantonLance::Flare(BeamSource,Eye,Start,Width*1.47,Core,Aura,Energy);
    if(!Normal.IsNearlyZero())
    {
        // Offset only the light sprite. The ray itself ends at the first surface.
        CantonLance::Flare(BeamImpact,Eye,End+Normal*32.,Width*1.78,
            FLinearColor(38,25,12),FLinearColor(6.5f,1.28f,.26f),Energy);
    }
    else BeamImpact->SetVisibility(false);
    Flash->SetActorLocation(Start+Axis*60.);
    Flash->GetLightComponent()->SetLightColor(Sweep?FLinearColor(.52f,.25f,1.f):FLinearColor(.12f,.74f,1.f));
    Flash->GetLightComponent()->SetIntensity(3600000.f*Energy);
    MuzzleTime=.07f;
}

void ACantonPilot::MetalBurst(FVector At,FVector N)
{
    if(bReduced||!MetalSpray)return;
    const FRotator Face=FRotationMatrix::MakeFromZ(N).Rotator();
    UNiagaraFunctionLibrary::SpawnSystemAtLocation(this,MetalSpray,At+N*27.,Face,
        FVector::OneVector,true,true,ENCPoolMethod::AutoRelease,true);
}

void ACantonPilot::DrawCut(FVector Start,FVector Goal,float Dt)
{
    FHitResult Hit;
    // The manual scan uses the rifle query from TraceShot. Only the drawn
    // route extends every direction to its fixed 265 m sweep limit.
    const FVector Axis=(Goal-Start).GetSafeNormal();
    const FVector MaxEnd=BeamSteps>0?Start+Axis*26500.:Goal+Axis*80.;
    FCollisionQueryParams Query(SCENE_QUERY_STAT(CantonCutLight),true,this);
    const bool bCutHit=Plaza->TraceWeapon(Hit,Start,MaxEnd,Query);
    if(!bCutHit)
    {
        DrawLance(Start,BeamSteps>0?MaxEnd:Start+Axis*41000.,FVector::ZeroVector,1.f,true);
        SprayClock=0;
        return;
    }
    const FVector At=Hit.ImpactPoint;
    const FVector N=Hit.ImpactNormal;
    DrawLance(Start,At,N,1.f,true);
    ContactAge=.125f;
    ContactLight->SetWorldLocationAndRotation(At+N*130.,(-N).Rotation());
    // Time, never damage sample count, governs secondary emission.
    SprayClock-=Dt;
    if(SprayClock<=0)
    {
        // Do not accumulate a backlog of emission during a long frame.
        SprayClock=FMath::Max(0.f,SprayClock+.077f);
        MetalBurst(At,N);
        if(!bReduced)Puff(At,N,325,.46f);
    }
}

void ACantonPilot::TickLance(float Dt)
{
    if(bSweeping)
    {
        // The manual Shift + RMB scan is independent of the drawn route.
        if(BeamSteps==0)DrawCut(Arms->Port(false),AimPoint(),Dt);
        return;
    }
    if(PulseAge<=0)return;
    // A cold renderer can stall between the first discharge and the next
    // frame. Never consume a >260 ms effect in one update after such a stall.
    const float Step=FMath::Min(Dt,.05f);
    PulseAge=FMath::Max(0.f,PulseAge-Step);
#if !UE_BUILD_SHIPPING
    if(TrialActive())
    {
        const auto* Filament=CastChecked<UStaticMeshComponent>(Beam->GetChildComponent(0));
        UE_LOG(LogTemp,Display,TEXT("Lance pulse dt=%.4f visual=%.4f remaining=%.4f length=%.0f core=%d lastDraw=%.3f ribbonDraw=%.3f"),
            Dt,Step,PulseAge,Beam->GetComponentScale().X*100.,Filament->IsVisible(),
            Filament->GetLastRenderTimeOnScreen(),Beam->GetLastRenderTimeOnScreen());
    }
#endif
    if(PulseAge>0)
    {
        // The discharge follows the recoiling emitter, never moves the hit.
        DrawLance(Arms->Port(false),PulseEnd,PulseNormal,
            FMath::SmoothStep(0.f,.125f,PulseAge),false);
        return;
    }
    Beam->SetVisibility(false,true);
    BeamSource->SetVisibility(false);
    BeamImpact->SetVisibility(false);
}
