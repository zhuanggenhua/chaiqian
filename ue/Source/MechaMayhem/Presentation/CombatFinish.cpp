#include "../CantonBattle.h"
#include "../ExhaustSpacing.h"
#include "ImpactSurface.h"
#include "Camera/CameraComponent.h"
#include "Components/PointLightComponent.h"
#include "Components/SpotLightComponent.h"
#include "ProceduralMeshComponent.h"
#include "Components/StaticMeshComponent.h"
#include "Components/ExponentialHeightFogComponent.h"
#include "Components/DirectionalLightComponent.h"
#include "Components/SkyLightComponent.h"
#include "Engine/StaticMesh.h"
#include "Engine/StaticMeshActor.h"
#include "Engine/ExponentialHeightFog.h"
#include "Engine/DirectionalLight.h"
#include "Engine/SkyLight.h"
#include "Engine/PointLight.h"
#include "EngineUtils.h"
#include "Materials/MaterialInstanceDynamic.h"

namespace CantonPlumes
{
    static void Draw(const FPlume& A,UStaticMeshComponent* M,const FVector& Eye,
                     const FVector& Forward,const FVector& EyeRight,double Aperture)
    {
        const bool Wake=A.Kind==ECantonPlume::Exhaust;
        const bool Hot=A.Kind==ECantonPlume::Fire;
        const bool Dirt=A.Kind==ECantonPlume::Ejecta;
        const bool Soot=A.Kind==ECantonPlume::Soot;
        const float T=A.Time/A.Life;
        // Closed form drag keeps a missed frame from changing either the
        // travelled distance or the relative shape of the pressure front.
        const double Age=A.Time;
        const double Drag=Wake?1.14:Hot?3.05:Dirt?1.88:Soot?2.04:2.7;
        const double Travel=(1.-FMath::Exp(-Drag*Age))/Drag;
        const double Entrain=Age-Travel;
        const double Outdoors=FMath::SmoothStep(-1800.,-160.,A.Position.Z);
        const FVector Wind=FVector(87.,-31.,0.)*Outdoors;
        const double Lift=Dirt?M->GetWorld()->GetGravityZ()/Drag:Soot?350.:Hot?815.:Wake?98.:81.;
        const double Phase=A.Roll*19.+A.Spin*3.1;
        // Buoyancy rolls the trailing edge back into the cloud. Preserve the
        // nozzle path and the original gravity arc of the soil streamers.
        const double Radius=(Dirt||Wake)?0.:A.Radius*T*(1.-T)*(Hot?.61:.42);
        const FVector Billow=FVector(FMath::Sin(Phase+Age*2.),FMath::Cos(Phase-Age*2.8),
                                       .38*FMath::Sin(Phase+Age*3.4))*Radius;
        const FVector V=A.Position+A.Drift*Travel+(Wind+FVector::UpVector*Lift)*Entrain+Billow;
        const FVector ToEye=Eye-V;
        const double Depth=-ToEye.Dot(Forward);
        if(Depth<87.)
        {
            if(M->IsVisible())M->SetVisibility(false);
            return;
        }
        const FVector Facing=ToEye.GetSafeNormal();
        FVector Right=A.Axis.Cross(Facing).GetSafeNormal();
        if(Right.IsNearlyZero())Right=EyeRight;
        const auto Rot=FQuat(Facing,A.Roll+A.Spin*T)*FRotationMatrix::MakeFromZX(Facing,Right).ToQuat();
        const double Growth=Wake?.32+.68*FMath::Sqrt(T):
            .16+.84*FMath::Sqrt(1.-FMath::Exp(-(Hot?7.3:4.15)*T));
        const double Width=A.Radius*Growth;
        // Limit both angular size and opacity as the flight camera pierces a cloud.
        const double Limit=Depth*Aperture*(Wake?.26:.41);
        const double Ratio=FMath::Min(1.,Limit/FMath::Max(1.,Width*FMath::Max(1.f,A.Aspect)));
        const double Scale=Width*Ratio*.01;
        M->SetWorldTransform(FTransform(Rot,V,FVector(Scale,Scale*A.Aspect,1.)));
        const float VisualAge=1.f-(1.f-T)*float(FMath::Sqrt(Ratio));
        CastChecked<UMaterialInstanceDynamic>(M->GetMaterial(0))->SetScalarParameterValue(TEXT("Age"),VisualAge);
        if(!M->IsVisible())M->SetVisibility(true);
    }
}

// The bay's work lights fall on white paint against a dark service wall.
// The white shoulder and cannon need extra headroom in the workshop.
static constexpr float CantonExposureBias(bool bInBay)
{
    return bInBay ? -1.08f : -.55f;
}

void ACantonPilot::SetupPresentation()
{
    auto& P=Lens->PostProcessSettings;
    Lens->PostProcessBlendWeight=1;
    P.bOverride_ColorSaturation=true; P.ColorSaturation=FVector4(1,.98f,1,.87f);
    P.bOverride_ColorContrast=true; P.ColorContrast=FVector4(1,1,1,1.055f);
    P.bOverride_ColorGammaShadows=true; P.ColorGammaShadows=FVector4(.94f,1.01f,1.07f,1);
    P.bOverride_ColorGainHighlights=true; P.ColorGainHighlights=FVector4(1.06f,1.025f,.99f,1);
    P.bOverride_BloomIntensity=true; P.BloomIntensity=.40f;
    P.bOverride_BloomThreshold=true; P.BloomThreshold=1.08f;
    P.bOverride_VignetteIntensity=true; P.VignetteIntensity=.29f;
    P.bOverride_FilmSlope=true; P.FilmSlope=.92f;
    P.bOverride_FilmShoulder=true; P.FilmShoulder=.245f;
    // Exclude isolated sparks and black sky occluders from exposure metering.
    P.bOverride_AutoExposureMethod=true; P.AutoExposureMethod=AEM_Histogram;
    P.bOverride_AutoExposureLowPercent=true; P.AutoExposureLowPercent=35.f;
    P.bOverride_AutoExposureHighPercent=true; P.AutoExposureHighPercent=86.f;
    P.bOverride_AutoExposureBias=true; P.AutoExposureBias=CantonExposureBias(bBay);
    P.bOverride_AutoExposureSpeedUp=true; P.AutoExposureSpeedUp=3.1f;
    P.bOverride_AutoExposureSpeedDown=true; P.AutoExposureSpeedDown=1.5f;
    P.bOverride_LocalExposureHighlightContrastScale=true; P.LocalExposureHighlightContrastScale=.80f;
    P.bOverride_LocalExposureShadowContrastScale=true; P.LocalExposureShadowContrastScale=.91f;
    P.bOverride_MotionBlurAmount=true; P.MotionBlurAmount=.15f;
    P.bOverride_MotionBlurMax=true; P.MotionBlurMax=2;
    P.bOverride_AmbientOcclusionIntensity=true; P.AmbientOcclusionIntensity=.88f;
    RainSurface=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/Finish/Materials/M_Rain.M_Rain"));
    ensureAlwaysMsgf(RainSurface,TEXT("Missing M_Rain. Rebuild Tools/Finish/Materials.py and cook Finish materials."));
    for(TActorIterator<ADirectionalLight> I(GetWorld());I;++I)
    {
        I->SetActorRotation(FRotator(-6,-112,0));
        auto* L=I->FindComponentByClass<UDirectionalLightComponent>();
        L->SetIntensity(1.81f);
        L->SetLightColor(FLinearColor(.70f,.84f,1.0f));
        L->SetLightSourceAngle(2.3f);
    }
    for(TActorIterator<AExponentialHeightFog> I(GetWorld());I;++I)
    {
        auto* Fog=I->GetComponent();
        Fog->SetMobility(EComponentMobility::Movable);
        Fog->SetFogDensity(.036f);
        Fog->SetFogHeightFalloff(.075f);
        Fog->SetStartDistance(6500);
        Fog->SetFogInscatteringColor(FLinearColor(.21f,.31f,.46f));
        Fog->SetVolumetricFog(true);
        Fog->SetVolumetricFogDistance(85000);
    }
    for(TActorIterator<ASkyLight> I(GetWorld());I;++I)
    {
        I->GetLightComponent()->SetIntensity(1.56f);
        I->GetLightComponent()->SetLightColor(FLinearColor(.47f,.72f,1.f));
    }
    // Light travels back into the struck surface. A point caster inside
    // nearby armor would mark all six virtual shadow faces at once.
    auto* L=NewObject<USpotLightComponent>(this);
    ContactLight=L;
    L->SetOuterConeAngle(79.f);
    L->SetInnerConeAngle(52.f);
    L->SetMobility(EComponentMobility::Movable);
    L->SetCastShadows(true);
    L->SetSourceRadius(72.f);
    L->SetAttenuationRadius(1800);
    L->SetLightColor(FLinearColor(1,.28f,.058f));
    L->SetIntensity(0);
    L->RegisterComponent();
    auto* Shape=LoadObject<UStaticMesh>(nullptr,TEXT("/Engine/BasicShapes/Sphere.Sphere"));
    auto* ArcMat=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/Finish/Materials/M_Arc.M_Arc"));
    ArcSurface=ArcMat;
    SetupProjectiles();
    for(int32 I=0;I<3;++I)
    {
        auto* Light=NewObject<UPointLightComponent>(this);
        Light->SetMobility(EComponentMobility::Movable);
        Light->SetCastShadows(true);
        Light->SetSourceRadius(114.f);
        Light->SetIntensity(0.f);
        Light->RegisterComponent();
        BlastLights.Add(Light);
        BlastPulses.AddDefaulted();
    }
    auto Make=[&](UStaticMesh* Model,UMaterialInterface* Material)
    {
        auto* C=NewObject<UStaticMeshComponent>(this);
        C->SetStaticMesh(Model);
        C->SetCollisionEnabled(ECollisionEnabled::NoCollision);
        C->SetGenerateOverlapEvents(false);
        C->SetCanEverAffectNavigation(false);
        C->SetVisibleInRayTracing(false);
        C->SetAffectDistanceFieldLighting(false);
        C->SetMaterial(0,Material);
        C->SetVisibility(false);
        C->SetCastShadow(false);
        C->RegisterComponent();
        return C;
    };
    SetupLance();
    auto* Plane=LoadObject<UStaticMesh>(nullptr,TEXT("/Engine/BasicShapes/Plane.Plane"));
    auto* Dust=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/Finish/Materials/M_Dust.M_Dust"));
    check(Dust&&Plane);
    for(int i=0;i<CantonPlumes::WakeStart+CantonPlumes::WakeSlots;i++)
    {
        Smoke.Add(Make(Plane,UMaterialInstanceDynamic::Create(Dust,this)));
        Plumes.AddDefaulted();
    }
    if(Shape && ArcMat)
    {
        for(int32 i=0;i<94;i++)
        {
            auto* Mesh=NewObject<UStaticMeshComponent>(this);
            Mesh->SetMobility(EComponentMobility::Movable);
            Mesh->SetStaticMesh(Shape);
            Mesh->SetCollisionEnabled(ECollisionEnabled::NoCollision);
            Mesh->SetCastShadow(false);
            Mesh->SetMaterial(0,ArcMat);
            Mesh->SetVisibility(false);
            Mesh->RegisterComponent();
            Streaks.Add(Mesh);
            Arcs.AddDefaulted();
        }
    }
    SetupAudio();
    UE_LOG(LogTemp,Display,TEXT("Finish ready sounds=%d arcs=%d rain=%d"),Audio.Num(),Arcs.Num(),RainSurface?1:0);
}

void ACantonPilot::Scar(FFramePiece& Part,const FVector& Point,float Radius)
{
    auto* Component=Part.Mesh.Get();
    const FVector Center=Component->GetComponentTransform().InverseTransformPosition(Point);
    const FName Param(*FString::Printf(TEXT("Mark%d"),Part.MarkCursor++%4));
    // Both the centre and the radius are expressed in the rigid piece's
    // local frame. The workshop scales all three axes by the same factor.
    const float LocalRadius=Radius/FMath::Max(.001,Component->GetComponentScale().GetAbsMax());
    const FLinearColor Value(Center.X,Center.Y,Center.Z,LocalRadius);
    for(int32 Index=0;Index<Component->GetNumMaterials();Index++)
    {
        auto* Dynamic=Cast<UMaterialInstanceDynamic>(Component->GetMaterial(Index));
        if(!Dynamic) Dynamic=Component->CreateDynamicMaterialInstance(Index);
        if(Dynamic) Dynamic->SetVectorParameterValue(Param,Value);
    }
    UE_LOG(LogTemp,Display,TEXT("Armor local %s %s radius %.1f local %.1f"),*Param.ToString(),*Center.ToCompactString(),Radius,LocalRadius);
}

void ACantonPilot::ReportShot(int32 Who,const FVector& Start,const FVector& End,const FHitResult& Hit)
{
    if(!bSweeping)
    {
        const bool Rotary=!Who&&Arms->Selected==EMechAction::Burst;
        Cue(Rotary?Sfx::MainB:Sfx::Beam,Who?.34f:Rotary?.38f:.49f,Who?.91f:1.f,Start);
    }
    if(!Who&&Arms->Selected==EMechAction::Pulse)
    {
        const FVector Normal=Hit.bBlockingHit?Hit.ImpactNormal:FVector::ZeroVector;
        if(!bSweeping)
        {
            PulseAge=.26f;
            PulseEnd=End;
            PulseNormal=Normal;
        }
        DrawLance(Start,End,Normal,1.f,bSweeping);
    }
    else
    {
        Puff(Start,(End-Start).GetSafeNormal(),430,.54f,true);
        if(!Arcs.IsEmpty())Arcs[0]={Start,End-Start,0,.094f,true};
    }
    if(Hit.bBlockingHit)ReportContact(Who,End,Hit,false);
}

void ACantonPilot::ReportContact(int32 Who,const FVector& End,const FHitResult& Hit,bool Heavy)
{
    const FVector N=Hit.ImpactNormal;
    const auto Surface=CantonPlumes::Surface(Hit);
    const bool MetalTarget=Surface==ECantonImpact::Steel;
    const bool Wall=Hit.GetComponent()&&(Hit.GetComponent()==Barrier||
        (Who&&Hit.GetComponent()==Fittings[1]&&Arms->Equipped(EMechAction::Wall)));
    const bool Glass=Surface==ECantonImpact::Glass;
    if(!Wall)
    {
        if(Glass)Cue(Sfx::Glass,.27f,1.f,End);
        else if(MetalTarget)Cue(Sfx::Strike,Who?.41f:.32f,Heavy?.91f:1.f,End);
        else Cue(Sfx::Rattle,.25f,Heavy?.91f:1.08f,End);
    }
    if(Who && Hit.GetActor()==this) Shock=1;
    // Exploding shells call Blast after damage routing. Keep contact
    // audio and recoil here without firing the entire visual event twice.
    if(Heavy&&!Wall&&(!Who||Hit.GetActor()!=this))return;
    if(!MetalTarget&&!Wall)
        UCantonCollapseFX::Projectile(*Plaza,End,N,Hit.TraceEnd-Hit.TraceStart,Heavy?680.:350.,Surface);
    Debris(End,N,Heavy?680:350,MetalTarget||Wall);
    if(Drilling==2&&!bReduced)
    {
        // Let a real hit read against the cold drill lamp. Keep the flash on
        // the struck surface, without brightening the repeating excavation FX.
        ContactAge=Heavy?.205f:.176f;
        Puff(End+N*86.,N*.22,Heavy?820.f:590.f,.225f,true);
    }
}

void ACantonPilot::WorldFeedback(float Dt)
{
    // Blend back to the shaft exposure below the plaza, without a jump at
    // the drill transition. Keep the workshop and deep tunnels calibrated.
    const float Sky=bBay?0.f:FMath::Clamp(float((Lens->GetComponentLocation().Z+3000.)/2400.),0.f,1.f);
    auto& P=Lens->PostProcessSettings;
    P.AutoExposureBias=CantonExposureBias(bBay)+.49f*Sky;
    P.ColorGammaShadows=FVector4(.94f+.06f*Sky,1.01f-.01f*Sky,1.07f-.07f*Sky,1);
    P.ColorGainHighlights=FVector4(1.06f-.06f*Sky,1.025f-.025f*Sky,.99f+.01f*Sky,1);
    P.ColorContrast.W=1.055f-.035f*Sky;
    // Preserve shape across whole storeys. Excess local lift makes the
    // shaded face read as another sunlit facade when looking down.
    P.LocalExposureShadowContrastScale=.91f+.049f*Sky;
    P.LocalExposureHighlightContrastScale=.80f+.14f*Sky;
    P.ColorSaturation.W=.87f+.104f*Sky;
    P.BloomIntensity=.40f-.21f*Sky;
    P.MotionBlurAmount=.15f-.055f*Sky;
    // Keep full-resolution Lumen reflections. On the Epic preset use
    // seven reconstruction taps instead of five for the glass and water.
    P.bOverride_LumenReflectionQuality=Sky>0.f;
    P.LumenReflectionQuality=1.f+.4f*Sky;
    P.VignetteIntensity=.29f-.12f*Sky;
    P.bOverride_AutoExposureMinBrightness=!bBay;
    P.bOverride_AutoExposureMaxBrightness=!bBay;
    P.AutoExposureMinBrightness=.20f+.24f*Sky;
    P.AutoExposureMaxBrightness=2.4f+2.55f*Sky;
    // Keep weather out of the bay, underground cameras and tactical views.
    static const bool RainEnabled=FParse::Param(FCommandLine::Get(),TEXT("Rain"));
    if(RainSurface&&RainEnabled)
    {
        const bool Exposed=!bBay&&!Drilling&&!bEntry&&!Mode&&!bScout&&!bReduced&&Lens->GetComponentLocation().Z>-1200.;
        Lens->AddOrUpdateBlendable(RainSurface.Get(),Exposed?1.f:0.f);
    }
    Elapsed+=Dt;
    // Preserve short flashes and spark motion through an isolated hitch.
    // These are visual lifetimes only. The gameplay clock still uses Dt.
    const float TransientStep=FMath::Min(Dt,.05f);
    MuzzleTime=FMath::Max(0.f,MuzzleTime-TransientStep);
    if(!MuzzleTime) Flash->GetLightComponent()->SetIntensity(0);
    TickLance(Dt);
    const double Aperture=FMath::Tan(FMath::DegreesToRadians(.5*Lens->FieldOfView));
    const FVector Eye=Lens->GetComponentLocation();
    const FVector Forward=Lens->GetForwardVector();
    const FVector EyeRight=Lens->GetRightVector();
    for(int i=0;i<Smoke.Num();i++)
    {
        auto& A=Plumes[i];
        if(A.Time>=A.Life)continue;
        auto* M=Smoke[i].Get();
        A.Time+=A.Kind==ECantonPlume::Fire?TransientStep:Dt;
        if(A.Time<0||A.Time>=A.Life)
        {
            if(M->IsVisible())M->SetVisibility(false);
            continue;
        }
        CantonPlumes::Draw(A,M,Eye,Forward,EyeRight,Aperture);
    }
    for(int32 I=0;I<BlastPulses.Num();++I)
    {
        auto& Pulse=BlastPulses[I];
        if(Pulse.Age>=.84f)continue;
        auto* Light=BlastLights[I].Get();
        const float T=Pulse.Age;
        const float Ignition=FMath::Exp(-22.f*T);
        const float Burn=.26f*FMath::SmoothStep(.024f,.14f,T)*(1.f-FMath::SmoothStep(.14f,.68f,T));
        Light->SetLightColor(FLinearColor(1.f,.215f+.47f*Ignition,.041f+.225f*Ignition));
        Pulse.Age+=TransientStep;
        Light->SetIntensity(Pulse.Age<.84f?Pulse.Peak*(Ignition+Burn):0.f);
    }
    Shock=FMath::Max(0.f,Shock-4.6f*Dt);
    const float LightAge=Drilling==2?ContactAge:FMath::Max(0.f,ContactAge-TransientStep);
    ContactLight->SetIntensity((Drilling==2?460000.f:bReduced?1200000.f:12500000.f)*FMath::Square(LightAge*8.f));
    ContactAge=FMath::Max(0.f,ContactAge-TransientStep);
    for(int32 i=0;i<Arcs.Num();++i)
    {
        auto& A=Arcs[i];
        auto* C=Streaks[i].Get();
        if(A.Age>=A.Life) {if(C->IsVisible()) C->SetVisibility(false); continue;}
        const double T=A.Age;
        const double Fade=1.-T/A.Life;
        const FVector V=A.Tracer?A.Velocity:A.Velocity-FVector(0,0,2180*T);
        const FVector Pos=A.Tracer?A.Start+.5f*A.Velocity:A.Start+T*A.Velocity-FVector(0,0,1090*T*T);
        // A spark trails its path. Limit shutter time so newborn sparks
        // cannot reach behind the surface or through the opposite armour.
        const double Width=A.Tracer?19.*FMath::Sqrt(Fade):3.+9.*Fade;
        const double Length=A.Tracer?V.Size():FMath::Max(Width,V.Size()*FMath::Min(T,.037)*Fade);
        const FVector Center=A.Tracer?Pos:Pos-.5*Length*V.GetSafeNormal();
        C->SetWorldTransform(FTransform(V.Rotation(),Center,FVector(Length,Width,Width)*.01f));
        C->SetVisibility(true);
        A.Age+=TransientStep;
    }
}
void ACantonPilot::SetPlume(int32 Slot,const FPlume& Plume,FLinearColor Color,float Density)
{
    auto* Mesh=Smoke[Slot].Get();
    if(Mesh->IsVisible())Mesh->SetVisibility(false);
    Plumes[Slot]=Plume;
    auto* D=CastChecked<UMaterialInstanceDynamic>(Mesh->GetMaterial(0));
    D->SetVectorParameterValue(TEXT("Tint"),Color);
    D->SetScalarParameterValue(TEXT("Kind"),float(Plume.Kind));
    D->SetScalarParameterValue(TEXT("Density"),Density);
    D->SetScalarParameterValue(TEXT("Variation"),float(Slot)+Plume.Spin);
    // Kinetics advances after WorldFeedback. Submit newborn sheets now
    // so they meet the current nozzle instead of trailing by one frame.
    if(Plume.Time==0.f)
        CantonPlumes::Draw(Plume,Mesh,Lens->GetComponentLocation(),Lens->GetForwardVector(),
                           Lens->GetRightVector(),FMath::Tan(FMath::DegreesToRadians(.5*Lens->FieldOfView)));
}

void ACantonPilot::RocketWake(FVector At,FVector Axis,bool Planned)
{
    const int32 Slot=CantonPlumes::WakeStart+WakeCursor;
    WakeCursor=(WakeCursor+1)%CantonPlumes::WakeSlots;
    // Spatially continuous nozzle turbulence. The two transverse vortices
    // have distinct wavelengths and remain coherent across render frames.
    const double Phase=At.X*.0061+At.Y*.0047+At.Z*.0033;
    FVector U,V;
    Axis.FindBestAxisVectors(U,V);
    const FVector Eddy=U*FMath::Sin(Phase)+V*FMath::Cos(Phase*1.76);
    const FVector Drift=Eddy*138.-Axis*116.+FVector::UpVector*(102.+45.*FMath::Cos(Phase*.76));
    const float Width=(Planned?612.f:561.f)+float(84.*FMath::Cos(Phase*1.7));
    FPlume Wake{At,Drift,0.f,Planned?.84f:1.64f,Width,ECantonPlume::Exhaust};
    Wake.Roll=float(Slot*2.399963);
    Wake.Spin=float(.74*FMath::Cos(Phase));
    // Several volumes overlap per metre. Convert the local extinction
    // coefficient to a single-sample opacity before alpha compositing.
    const float StepCm=CantonExhaust::Spacing(Planned);
    const float Column=.88f+.24f*float(FMath::Sin(.77*Phase))+.19f*float(FMath::Cos(2.43*Phase));
    const float Density=1.f-FMath::Exp(-Column*StepCm/255.f);
    SetPlume(Slot,Wake,FLinearColor(.48f,.49f,.51f)*Column,Density*.91f);
}

void ACantonPilot::Puff(FVector At,FVector Direction,float Radius,float Life,bool Hot)
{
    if(Plumes.IsEmpty())return;
    const int32 Slot=Cursor;
    Cursor=(Cursor+1)%CantonPlumes::ImpactSlots;
    const bool Large=Radius>1450.f;
    Radius=FMath::Min(Radius,Hot?1930.f:2370.f);
    FPlume Cloud{At,Direction*Radius*.72f+FVector(47,0,212),0,Life,Radius,
                 Hot?ECantonPlume::Fire:ECantonPlume::Dust};
    Cloud.Roll=.42f*FMath::Cos(Slot*1.73f);
    Cloud.Spin=.65f*FMath::Sin(Slot*2.4f);
    const FLinearColor Fire=Large?FLinearColor(5.8f,1.20f,.14f):FLinearColor(2.35f,.64f,.096f);
    SetPlume(Slot,Cloud,Hot?Fire:FLinearColor(.14f,.13f,.117f),Hot?.94f:.68f);
}
void ACantonPilot::Debris(FVector At,FVector N,float Radius,bool Metal)
{
    N=N.GetSafeNormal();
    if(Metal&&Drilling!=2)MetalBurst(At,N);
    const int32 Count=Metal&&Arcs.Num()>1?FMath::Clamp(int(Radius/15),9,bReduced?14:52):0;
    FRandomStream Random(int32(GetTypeHash(At))^SparkCursor);
    for(int i=0;i<Count;i++)
    {
        const FVector V=(Random.VRand()+N*1.13f).GetSafeNormal();
        Arcs[1+SparkCursor++%(Arcs.Num()-1)]={At+N*14,V*Random.FRandRange(920.f,5150.f),0,float(Random.FRandRange(.14f,.53f)),false};
    }
    ContactAge=Metal?.125f:.066f;
    ContactLight->SetWorldLocationAndRotation(At+N*155.,(-N).Rotation());
    if(Metal)Puff(At,N,Radius*(Drilling==2?.46f:1.6f),.23f,true);
    Puff(At,N,Radius*2.6f,1.24f);
}
