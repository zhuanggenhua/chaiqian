#include "CollapseFX.h"

#include "Camera/PlayerCameraManager.h"
#include "CollisionQueryParams.h"
#include "Components/PointLightComponent.h"
#include "Components/SpotLightComponent.h"
#include "Components/StaticMeshComponent.h"
#include "Engine/StaticMesh.h"
#include "Engine/World.h"
#include "GameFramework/Actor.h"
#include "GameFramework/PlayerController.h"
#include "Materials/MaterialInstanceDynamic.h"
#include "Materials/MaterialInterface.h"
#include "NiagaraFunctionLibrary.h"
#include "NiagaraSystem.h"
#include "ProceduralMeshComponent.h"

namespace CantonCollapseLocal
{
    // Keep glass chips and the ground scuffs they produce off the primary
    // cloud ring. Otherwise the last contacts erase an entire rolling front.
    constexpr int PrimarySlots=92, GlassSlots=12, SkidSlots=12, EdgeSlots=12;
    // Tools/Pearl/survey.py and bridges.py. The river does not block traces.
    // Map a real underwater bed hit back to its free surface. Do not treat
    // excavated craters and underground bores on the plaza as water.
    constexpr double RiverZ=-920.;
    static bool BelowRiver(const FVector& P)
    {
        if(P.Z>RiverZ||FMath::Abs(P.X)>153600.)return false;
        return (P.Y>=-103200.&&P.Y<=-13200.)||
               (FMath::Abs(P.X)>=25600.&&P.Y>=-13200.&&P.Y<=52200.)||
               (P.X>=69700.&&P.X<=104900.&&P.Y>=52200.&&P.Y<=79400.);
    }

    static void VisualOnly(UPrimitiveComponent* Primitive)
    {
        Primitive->SetCollisionEnabled(ECollisionEnabled::NoCollision);
        Primitive->SetGenerateOverlapEvents(false);
        Primitive->SetCanEverAffectNavigation(false);
        Primitive->SetCastShadow(false);
        Primitive->SetVisibleInRayTracing(false);
        Primitive->SetAffectDistanceFieldLighting(false);
        Primitive->SetAffectDynamicIndirectLighting(false);
        Primitive->SetVisibility(false);
    }

    static FVector UnitOr(const FVector& Vector,const FVector& Default)
    {
        return Vector.IsNearlyZero()?Default:Vector.GetSafeNormal();
    }
}

UCantonCollapseFX::UCantonCollapseFX()
{
    PrimaryComponentTick.bCanEverTick=true;
    PrimaryComponentTick.bStartWithTickEnabled=false;
    PrimaryComponentTick.TickGroup=TG_PostUpdateWork;
}

UCantonCollapseFX* UCantonCollapseFX::Prepare(AActor& Owner)
{
    if(Owner.GetNetMode()==NM_DedicatedServer)return nullptr;
    if(auto* Existing=Owner.FindComponentByClass<UCantonCollapseFX>())return Existing;
    auto* Effect=NewObject<UCantonCollapseFX>(&Owner);
    Effect->RegisterComponent();
    Effect->InitPools();
    return Effect;
}

void UCantonCollapseFX::SetReduced(AActor& Owner,bool Reduced)
{
    if(auto* Effect=Prepare(Owner))Effect->bReduced=Reduced;
}

void UCantonCollapseFX::Impact(AActor& Owner,FVector Point,FVector Normal,FVector IncomingVelocity,
                               double NormalImpulse,ECantonImpact Surface)
{
    if(Point.ContainsNaN()||Normal.ContainsNaN()||IncomingVelocity.ContainsNaN()||
       !FMath::IsFinite(NormalImpulse)||NormalImpulse<=0.)return;
    if(auto* Effect=Prepare(Owner); Effect&&Effect->bReady)
        Effect->Emit(Point,Normal,IncomingVelocity,NormalImpulse,Surface);
}

void UCantonCollapseFX::Spall(AActor& Owner,const FTransform& Pose,FVector Size,FVector Impact,
                              FVector Velocity,ECantonImpact Surface)
{
    using namespace CantonCollapseLocal;
    auto* FX=Prepare(Owner);
    if(!FX||!FX->bReady||FX->bReduced)return;
    const bool Glass=Surface==ECantonImpact::Glass;
    // Keep the actual spalled faces separate from the impact manifold.
    // A single reaction can crush several storeys and many panes at once.
    const double Time=Owner.GetWorld()->GetTimeSeconds();
    auto& Cuts=FX->FreshCuts;
    Cuts.RemoveAll([Time](const FContact& C){return Time-C.Time>.32;});
    const FVector Half=Size*.5;
    const FVector Local=Pose.InverseTransformPosition(Impact);
    FVector Point=FBox(-Half,Half).GetClosestPointTo(Local);
    const FVector Clearance=Half-Local.GetAbs();
    int Axis=Clearance.X<Clearance.Y?0:1;
    if(Clearance.Z<Clearance[Axis])Axis=2;
    const double Side=Local[Axis]<0.?-1.:1.;
    Point[Axis]=Side*Half[Axis];
    const FVector Face=Pose.TransformPosition(Point);
    int InUse=0;
    for(const FContact& Cut:Cuts)if(Cut.Surface==Surface)
    {
        if(++InUse>=6||FVector::DistSquared(Cut.Center,Face)<FMath::Square(185.))return;
    }
    Cuts.Add({Face,Time,Surface});
    FVector Out(0.);
    Out[Axis]=Side;
    const FVector Normal=Pose.TransformVectorNoScale(Out);
    const FVector Slide=Velocity-Normal*Velocity.Dot(Normal);
    FVector U,V;
    Normal.FindBestAxisVectors(U,V);
    FRandomStream Noise(GetTypeHash(Pose.GetLocation()));
    const double Scale=FMath::Clamp(.55+Velocity.Size()/1250.,.55,1.4);
    if(!Glass)
    {
        const int Slot=PrimarySlots+GlassSlots+SkidSlots+FX->MineralCuts++%EdgeSlots;
        auto& C=FX->Clouds[Slot];
        C.Start=FX->Now;
        C.Origin=Face+Normal*18.;
        C.Face=Normal;
        C.Flow=Slide*.48+(Normal*195.+Noise.VRand()*115.)*Scale;
        C.Width=FMath::Clamp(2.8*Half.GetMax(),325.,680.)*Scale;
        C.Height=C.Width*Noise.FRandRange(.38f,.78f);
        C.Life=.62+.48*Scale;
        C.Lift=120.*Scale;
        C.Fade=.07;
        C.Roll=Noise.FRandRange(-.37f,.37f);
        FX->DustMats[Slot]->SetVectorParameterValue(TEXT("Tint"),FLinearColor(.48f,.44f,.39f,1));
        FX->DustMats[Slot]->SetScalarParameterValue(TEXT("Density"),.62f);
    }
    else ++FX->WindowCuts;
    // Thin glass glints and concrete grit keep the parent motion. The
    // bearing slabs and collidable fragments are owned by the break field.
    auto& Stream=FX->Streams[static_cast<int>(Glass?EShard::Glass:EShard::Masonry)];
    for(int I=0;I<(Glass?8:5);++I)
    {
        auto& Chip=Stream.Parts[Stream.Next++%Stream.Parts.Num()];
        const FVector Scatter=U*Noise.FRandRange(-1.f,1.f)+V*Noise.FRandRange(-1.f,1.f);
        const FVector Jitter=Pose.InverseTransformVectorNoScale(Scatter*95.);
        FVector Source=FBox(-Half,Half).GetClosestPointTo(Point+Jitter);
        Source[Axis]=Point[Axis];
        Chip.Origin=Pose.TransformPosition(Source)+Normal*7.;
        Chip.LastSample=Chip.Origin;
        Chip.Start=Chip.FlightStart=FX->Now+Noise.FRandRange(0.f,.067f);
        Chip.Life=Noise.FRandRange(.61f,1.16f);
        Chip.Bounces=0;
        Chip.Velocity=Velocity+(Scatter*(Glass?775.:580.)+Normal*Noise.FRandRange(90.f,365.f))*Scale;
        Chip.Spin=Noise.FRandRange(-12.f,12.f);
        Chip.Axis=Noise.VRand();
        Chip.Facing=Noise.VRand().Rotation().Quaternion();
        const double Length=Noise.FRandRange(8.f,23.f)*Scale;
        Chip.Size=FVector(Length,Length*Noise.FRandRange(.35f,.71f),Length*(Glass?.055:.33));
    }
    FX->SetComponentTickEnabled(true);
}

ECantonImpact UCantonCollapseFX::Projectile(AActor& Owner,FVector Point,FVector Normal,FVector Incoming,
                                            double Radius,ECantonImpact Surface)
{
    if(Surface==ECantonImpact::Ground&&CantonCollapseLocal::BelowRiver(Point))Surface=ECantonImpact::Water;
    if(auto* Effect=Prepare(Owner); Effect&&Effect->bReady&&Radius>0.)
        Effect->Emit(Point,Normal,Incoming.GetSafeNormal()*4100.,0.,Surface,Radius);
    return Surface;
}

void UCantonCollapseFX::InitPools()
{
    auto* Plane=LoadObject<UStaticMesh>(nullptr,TEXT("/Engine/BasicShapes/Plane.Plane"));
    auto* Dust=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/Finish/Materials/M_Dust.M_Dust"));
    auto* Arc=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/Finish/Materials/M_Arc.M_Arc"));
    auto* Iron=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/Canton/Fracture/MI_BrokenSteel.MI_BrokenSteel"));
    auto* Cut=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/Canton/Fracture/MI_Cut.MI_Cut"));
    auto* Glass=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/Pearl/Materials/MI_P_Glass.MI_P_Glass"));
    SprayFX=LoadObject<UNiagaraSystem>(nullptr,TEXT("/Game/Finish/FX/NS_MetalSpray.NS_MetalSpray"));
    MasonryFX=LoadObject<UNiagaraSystem>(nullptr,TEXT("/Game/Finish/FX/NS_MasonryPlume.NS_MasonryPlume"));
    if(!Plane||!Dust||!Arc||!Iron||!Cut||!Glass||!SprayFX||!MasonryFX)
    {
        UE_LOG(LogTemp,Error,TEXT("Canton collapse effects require Dust, Arc, BrokenSteel, Cut, P_Glass, MetalSpray and MasonryPlume"));
        return;
    }

    for(int I=0;I<CantonCollapseLocal::PrimarySlots+CantonCollapseLocal::GlassSlots+
                   CantonCollapseLocal::SkidSlots+CantonCollapseLocal::EdgeSlots;++I)
    {
        auto* Mesh=NewObject<UStaticMeshComponent>(GetOwner());
        CantonCollapseLocal::VisualOnly(Mesh);
        auto* Mat=UMaterialInstanceDynamic::Create(Dust,this);
        Mat->SetVectorParameterValue(TEXT("Tint"),FLinearColor(.36f,.33f,.29f,1));
        Mat->SetScalarParameterValue(TEXT("Variation"),float(I)*1.618034f);
        Mesh->SetStaticMesh(Plane);
        Mesh->SetMaterial(0,Mat);
        Mesh->RegisterComponent();
        Sheets.Add(Mesh);
        DustMats.Add(Mat);
        Clouds.AddDefaulted();
    }

    auto* Sparks=UMaterialInstanceDynamic::Create(Arc,this);
    Sparks->SetVectorParameterValue(TEXT("Spark"),FLinearColor(46.f,10.4f,1.7f,1));
    auto* Water=UMaterialInstanceDynamic::Create(Arc,this);
    Water->SetVectorParameterValue(TEXT("Spark"),FLinearColor(.32f,.55f,.78f,1));
    auto* Glint=UMaterialInstanceDynamic::Create(Glass,this);
    Glint->SetVectorParameterValue(TEXT("Albedo"),FLinearColor(.23f,.44f,.5f,1));
    Glint->SetVectorParameterValue(TEXT("LightColor"),FLinearColor(.45f,.69f,.82f,1));
    Glint->SetScalarParameterValue(TEXT("Radiance"),.065f);
    Glint->SetScalarParameterValue(TEXT("Roughness"),.082f);
    const int Capacity[]={296,92,164,216,104};
    UMaterialInterface* Materials[]={Sparks,Iron,Cut,Glint,Water};
    static_assert(UE_ARRAY_COUNT(Materials)==static_cast<int>(EShard::Count));
    // A fixed closed, asymmetric octahedron per fragment. Each family uses
    // one mesh upload and one draw per frame, including long glowing trails.
    for(int K=0;K<static_cast<int>(EShard::Count);++K)
    {
        auto* Mesh=NewObject<UProceduralMeshComponent>(GetOwner());
        CantonCollapseLocal::VisualOnly(Mesh);
        FStream& Stream=Streams[K];
        Stream.Parts.SetNum(Capacity[K]);
        Stream.Points.SetNumZeroed(Capacity[K]*6);
        Stream.Normals.Init(FVector::UpVector,Capacity[K]*6);
        TArray<int32> Indices;
        Indices.Reserve(Capacity[K]*24);
        for(int Slot=0;Slot<Capacity[K];++Slot)
        {
            const int Base=Slot*6;
            for(int I=0;I<4;++I)
            {
                const int B=Base+2+I,C=Base+2+(I+1)%4;
                Indices.Append({Base,C,B,Base+1,B,C});
            }
        }
        Mesh->CreateMeshSection(0,Stream.Points,Indices,Stream.Normals,{}, {}, {},false);
        Mesh->SetMaterial(0,Materials[K]);
        Mesh->RegisterComponent();
        Draw.Add(Mesh);
    }

    auto* Cone=NewObject<USpotLightComponent>(GetOwner());
    Cone->SetOuterConeAngle(78.f);
    Cone->SetInnerConeAngle(48.f);
    ContactLight=Cone;
    ContactLight->SetMobility(EComponentMobility::Movable);
    ContactLight->SetCastShadows(true);
    ContactLight->SetSourceRadius(74.f);
    ContactLight->SetLightColor(FLinearColor(1.f,.35f,.085f));
    ContactLight->SetIntensity(0);
    ContactLight->RegisterComponent();
    bReady=true;
    UE_LOG(LogTemp,Display,TEXT("Canton impact FX ready clouds=%d fragment_batches=%d Niagara=1"),Sheets.Num(),Draw.Num());
}

void UCantonCollapseFX::Emit(FVector Point,FVector Normal,FVector Velocity,double Impulse,ECantonImpact Surface,
                             double ChargeRadius)
{
    using namespace CantonCollapseLocal;
    if(Surface==ECantonImpact::Ground&&BelowRiver(Point))Surface=ECantonImpact::Water;
    const bool Wet=Surface==ECantonImpact::Water;
    const bool Steel=Surface==ECantonImpact::Steel;
    const bool Window=Surface==ECantonImpact::Glass;
    const bool Building=Surface==ECantonImpact::Concrete;
    const bool Ground=Surface==ECantonImpact::Ground;
    const bool Weapon=ChargeRadius>0.;
    if(Wet)
    {
        if(BelowRiver(Point))Point.Z=RiverZ;
        Normal=FVector::UpVector;
    }
    Normal=UnitOr(Normal,FVector::UpVector);
    // Reject multiple contact manifold notifications, not the following
    // floors of a collapse or the next normal weapon hit.
    const double Time=GetWorld()->GetTimeSeconds();
    Recent.RemoveAll([Time](const FContact& C){return Time-C.Time>.118;});
    if(!Weapon)
    {
        for(const FContact& C:Recent)
            if(C.Surface==Surface&&FVector::DistSquared(C.Center,Point)<FMath::Square(465.))return;
        Recent.Add({Point,Time,Surface});
    }

    const double Closing=FMath::Max(0.,-Velocity.Dot(Normal));
    const FVector Slide=Velocity-Normal*Velocity.Dot(Normal);
    const double Shear=FMath::Clamp(Slide.Size()/4100.,0.,1.);
    // Compress the kinetic scale. A small floor failure and an impact of
    // a complete tower segment can differ by orders of magnitude.
    const double Work=.5*Impulse*(FMath::Max(115.,Closing)+.15*Slide.Size());
    const double Energy=Weapon?FMath::Clamp(ChargeRadius/2800.,0.,1.):FMath::Clamp(FMath::Loge(1.+Work/8.e8)/8.9,.0,1.);
    const double Span=(.22+.86*Energy)*((Window||Steel)?.55:1.)*(bReduced?.71:1.);
    FRandomStream Random(++EventId*3571+FMath::RoundToInt(Point.Z));
    auto R=[&](double Low,double High)->double {return Low+(High-Low)*Random.FRand();};
    FVector U,V;
    Normal.FindBestAxisVectors(U,V);
    const FVector Along=UnitOr(Slide,U);
    const FVector Across=Normal.Cross(Along);
    auto Tangent=[&](double Angle)
    {
        return Along*FMath::Cos(Angle)+Across*FMath::Sin(Angle);
    };

    // A lightweight Niagara emitter catches the initial, turbulent spray.
    // Full-sized banks below are advected independently and survive long
    // after the smaller ballistic puffs have dispersed. Rate limit only
    // adjacent secondary floor impacts, never the initiating rocket.
    const bool MajorWeapon=Weapon&&ChargeRadius>=1000.;
    if(!bReduced&&!Wet&&!Steel&&(MajorWeapon||(!Weapon&&!Window&&Now>=NextPowder&&Energy>.12)))
    {
        const FVector Jet=UnitOr(Normal+FVector::UpVector*.43+Along*(.38*Shear),Normal);
        if(UNiagaraFunctionLibrary::SpawnSystemAtLocation(this,MasonryFX,Point+Normal*48.,
            FRotationMatrix::MakeFromZ(Jet).Rotator(),FVector(.57+.73*Span),
            true,true,ENCPoolMethod::AutoRelease,true))
        {
            NextPowder=Now+.19;
            ++PowderBursts;
        }
    }
    // Propagation starts on the impact plane; the trailing vortex rises
    // later and is advected by the same lateral impulse as the first ring.
    const int Front=Weapon&&!Wet?0:Window?1:(bReduced?3:Steel?2:Wet?7:Energy>.39?8:4);
    const int Crown=Weapon&&!Wet?0:bReduced?1:(Window?1:Steel?1:Wet?3:Energy>.39?5:2);
    const double Phase=R(-PI,PI);
    for(int I=0;I<Front+Crown;++I)
    {
        const bool Roll=I<Front;
        const double Angle=Phase+UE_TWO_PI*I/Front+R(-.21,.21);
        const FVector Direction=Tangent(Angle);
        const FVector Drift=Along*(Shear*R(560.,1350.));
        // In a chain of floor failures, secondary glass bursts must not
        // evict the delayed plumes of the primary ground and roof strikes.
        const int Slot=Window?PrimarySlots+(EventId*2+I)%GlassSlots:CloudCursor++%PrimarySlots;
        FCloud& C=Clouds[Slot];
        const double Reach=(Window||Steel||Wet)?Span:Span*1.11;
        const FLinearColor Albedo=Wet?FLinearColor(.55f,.66f,.73f):Window?FLinearColor(.41f,.46f,.48f):
            Steel?FLinearColor(.115f,.108f,.089f):Ground?FLinearColor(.28f,.21f,.16f):FLinearColor(.42f,.38f,.32f);
        DustMats[Slot]->SetVectorParameterValue(TEXT("Tint"),Albedo*float(R(.81,1.19)));
        DustMats[Slot]->SetScalarParameterValue(TEXT("Density"),float(R(.52,.86)*(Roll?1.13:.82)));
        C.Start=Now+(Roll?R(0.,.085):R(.04,.34));
        C.Origin=Point+Normal*(Reach*(Roll?175.:480.))+Direction*(Reach*R(180.,Roll?1120.:720.));
        C.Flow=(Direction*(Roll?R(1490.,2950.):R(420.,1180.))+Drift+
                Normal*(Roll?R(50.,225.):R(660.,1270.)))*Reach;
        C.Width=(Roll?R(1930.,3420.):R(1890.,2750.))*Reach;
        C.Height=C.Width*(Roll?R(.28,.52):R(.89,1.57));
        C.Life=(Roll?R(1.4,2.4):R(2.6,4.8))*(Window?.62:Wet?.68:1.);
        C.Lift=(Roll?R(105.,315.):R(990.,2080.))*Reach;
        C.Roll=R(-.18,.18);
        C.Face=Roll?Normal:FVector::UpVector;
        C.Fade=Wet?.47:Window?.28:Roll?.14:.07;
    }

    auto Eject=[&](EShard Kind,int Count,double Reach,double Height,double Width,double Duration)
    {
        FStream& Stream=Streams[static_cast<int>(Kind)];
        const bool Spark=Kind==EShard::Hot;
        const bool Spray=Kind==EShard::Spray;
        const bool Glass=Kind==EShard::Glass;
        const double Fraction=Weapon?.045+.955*Energy:.56+.44*Energy;
        const int N=FMath::Max(1,FMath::RoundToInt(Count*Fraction*(bReduced?.34:1.)));
        for(int I=0;I<N;++I)
        {
            auto& Part=Stream.Parts[Stream.Next++%Stream.Parts.Num()];
            const FVector Fan=Tangent(R(-PI,PI));
            const double Offset=Spark?990.:Glass?510.:420.;
            const FVector From=Normal*R(65.,Spark?370.:220.)+Fan*R(75.,Offset);
            Part.Origin=Point+From*Span;
            Part.Start=Now+R(0.,Glass?.21:Spark?.29:.13);
            Part.LastSample=Part.Origin;
            Part.FlightStart=Part.Start;
            Part.Bounces=0;
            Part.Life=R(.61,1.)*Duration;
            Part.Velocity=(Fan*(Reach*R(.14,1.))+Normal*(Height*R(.18,1.))+
                           Along*(Shear*Reach*R(.1,.77)))*(.39+.61*Span);
            Part.Velocity+=FVector::UpVector*(Glass?R(60.,450.):R(80.,325.));
            Part.Spin=R(-9.,9.);
            Part.Axis=Random.VRand();
            Part.Facing=Random.VRand().Rotation().Quaternion();
            const double Length=Width*R(.55,1.39)*(.32+.68*Span);
            Part.Size=FVector(Length,Length*R(.36,.71),Length*(Glass?.06:Spark||Spray?.1:R(.18,.46)));
        }
    };
    if(Wet)
    {
        Eject(EShard::Spray,44,1610.,2390.,37.,1.66);
    }
    else if(Weapon)
    {
        // A weapon strike has its own pressure front and heat source.
        // Reuse the five geometry streams without throwing metal from soil.
        if(Steel)
        {
            Eject(EShard::Hot,52,7160.,4750.,17.,.89);
            Eject(EShard::Iron,19,3260.,2580.,78.,1.81);
        }
        if(Ground||Building)
        {
            Eject(EShard::Masonry,Ground?42:28,2360.,Ground?1890.:1460.,Ground?50.:63.,3.21);
            Eject(EShard::Masonry,23,3470.,920.,28.,1.34);
        }
        if(Window)Eject(EShard::Glass,61,3380.,2260.,49.,2.71);
    }
    else
    {
        if(Steel)Eject(EShard::Hot,44,6840.,5350.,31.,1.02);
        if(Steel)Eject(EShard::Iron,15,2310.,2030.,130.,1.94);
        if(Ground||Building)Eject(EShard::Masonry,21,1930.,1190.,59.,3.17);
        if(Window)Eject(EShard::Glass,22,2250.,1310.,45.,2.51);
        if(!bReduced&&Steel)
        {
            const FVector Jet=UnitOr(Normal+Along*(.63*Shear),Normal);
            UNiagaraFunctionLibrary::SpawnSystemAtLocation(this,SprayFX,Point+Normal*37.,
                FRotationMatrix::MakeFromZ(Jet).Rotator(),FVector(.64+1.45*Span),
                true,true,ENCPoolMethod::AutoRelease,true);
            const double Power=4900000.*(.13+Energy);
            if(LightTime<=Now||Power>LightPower*.72)
            {
                LightTime=Now+.179;
                LightPower=Power;
                ContactLight->SetWorldLocationAndRotation(Point+Normal*465.,(-Normal).Rotation());
                ContactLight->SetAttenuationRadius(float(720.+Span*2570.));
            }
        }
    }
    SetComponentTickEnabled(true);
    if(!Weapon)
    {
        UE_LOG(LogTemp,Display,TEXT("Canton contact FX surface=%s point=%s impulse=%.0f closing=%.1f energy=%.3f clouds=%d"),
            Wet?TEXT("Water"):Window?TEXT("Glass"):Steel?TEXT("Steel"):Building?TEXT("Concrete"):TEXT("Ground"),
            *Point.ToCompactString(),Impulse,Closing,Energy,Front+Crown);
    }
}

bool UCantonCollapseFX::UpdateClouds(const FVector& Eye,const FVector& Forward,double Aperture)
{
    bool Live=false;
    for(int I=0;I<Clouds.Num();++I)
    {
        const auto& C=Clouds[I];
        auto* Mesh=Sheets[I].Get();
        const double Age=Now-C.Start;
        if(Age>=C.Life||C.Life<=0.)
        {
            if(Mesh->IsVisible())Mesh->SetVisibility(false);
            continue;
        }
        Live=true;
        const double T=FMath::Max(0.,Age/C.Life);
        const FVector WorldPos=C.Origin+C.Flow*((1.-FMath::Exp(-1.32*Age))/1.32)
            +FVector::UpVector*(C.Lift*(.24*T+.76*FMath::Sqrt(T)))
            +FVector(87,-31,0)*Age;
        const FVector View=Eye-WorldPos;
        const double Depth=-View.Dot(Forward);
        if(Age<0.||Depth<250.)
        {
            if(Mesh->IsVisible())Mesh->SetVisibility(false);
            continue;
        }
        // A flight camera can enter its own plume. Attenuate opacity and
        // cap projected coverage independently of the world-space blowout.
        const double Cap=FMath::Max(1.,Depth*Aperture*.29);
        const double AngleLimit=FMath::Min(1.,Cap/FMath::Max(C.Width,C.Height));
        const double Expand=(.09+.91*FMath::Sqrt(1.-FMath::Exp(-4.8*T)))*AngleLimit;
        const FVector ToEye=View.GetSafeNormal();
        const FVector Side=CantonCollapseLocal::UnitOr(C.Face.Cross(ToEye),FVector::RightVector);
        const FQuat Face=FQuat(ToEye,C.Roll*(.27+T))*FRotationMatrix::MakeFromZX(ToEye,Side).ToQuat();
        const double Fade=C.Fade+(1.-C.Fade)*T;
        DustMats[I]->SetScalarParameterValue(TEXT("Age"),float(1.-(1.-Fade)*FMath::Sqrt(AngleLimit)));
        Mesh->SetWorldTransform(FTransform(Face,WorldPos,FVector(C.Width*Expand*.01,C.Height*Expand*.01,1)));
        if(!Mesh->IsVisible())Mesh->SetVisibility(true);
    }
    return Live;
}

void UCantonCollapseFX::SkidDust(const FHitResult& Hit,const FVector& Tangent,double Speed)
{
    using namespace CantonCollapseLocal;
    if(bReduced||Now<NextSkid||Speed<480.||Hit.ImpactNormal.Z<.43||BelowRiver(Hit.ImpactPoint))return;
    NextSkid=Now+.052;
    const int Slot=PrimarySlots+GlassSlots+SkidCursor++%SkidSlots;
    FCloud& C=Clouds[Slot];
    const double Scale=FMath::Clamp(Speed/1280.,.43,1.59);
    C.Start=Now;
    C.Origin=Hit.ImpactPoint+Hit.ImpactNormal*41.;
    C.Face=Hit.ImpactNormal;
    C.Flow=Tangent*.29+C.Face*(103.*Scale);
    C.Width=483.*Scale;
    C.Height=C.Width*.55;
    C.Life=.68+.61*Scale;
    C.Lift=65.*Scale;
    C.Fade=.04;
    C.Roll=.17*FMath::Sin(SkidCursor*2.41);
}

bool UCantonCollapseFX::UpdateShards(const FVector& Eye,double Aperture)
{
    const FVector Gravity(0.,0.,GetWorld()->GetGravityZ());
    // Trace alternate batches of large chips against the actual new crater,
    // including sloping surfaces. These cosmetic impacts never call damage.
    const int32 Phase=int32(GFrameCounter%5);
    int32 Queries=0;
    const FCollisionQueryParams Query(SCENE_QUERY_STAT(CantonDustChip),true);
    bool Live=false;
    for(int K=0;K<Draw.Num();++K)
    {
        const bool Spark=K==static_cast<int>(EShard::Hot);
        const bool Water=K==static_cast<int>(EShard::Spray);
        const double Drag=Spark?1.14:Water?.74:.27;
        auto& S=Streams[K];
        bool Visible=false;
        for(int I=0;I<S.Parts.Num();++I)
        {
            FShard& P=S.Parts[I];
            const double Age=Now-P.Start;
            const int Base=I*6;
            if(P.Life<=0.||Age<0.||Age>=P.Life)
            {
                if(Age<0.)Live=true;
                for(int J=0;J<6;++J)S.Points[Base+J]=FVector::ZeroVector;
                continue;
            }
            Visible=true;
            Live=true;
            const double T=Age/P.Life;
            const double Flight=Now-P.FlightStart;
            const double Ease=FMath::Exp(-Drag*Flight);
            const double Travel=(1.-Ease)/Drag;
            FVector Pos=P.Origin+P.Velocity*Travel+Gravity*((Flight-Travel)/Drag);
            const FVector Speed=P.Velocity*Ease+Gravity*Travel;
            if(!Spark&&!Water&&!bReduced&&I%5==Phase&&P.Size.X>22.&&Queries<42&&P.Bounces<2
                &&Speed.Z<0.&&FVector::DistSquared(Pos,Eye)<FMath::Square(17500.))
            {
                FHitResult Hit;
                ++Queries;
                const bool Block=GetWorld()->LineTraceSingleByChannel(Hit,P.LastSample,Pos,ECC_Visibility,Query);
                if(Block&&!Hit.bStartPenetrating&&Speed.Dot(Hit.ImpactNormal)<-80.)
                {
                    const FVector N=Hit.ImpactNormal;
                    const double Closing=-Speed.Dot(N);
                    const FVector Slide=Speed+N*Closing;
                    const bool Glass=K==static_cast<int>(EShard::Glass);
                    P.Origin=Pos=Hit.ImpactPoint+N*FMath::Max(3.,P.Size.Z);
                    P.Velocity=Slide*(Glass?.43:.54)+N*Closing*(Glass?.21:.30);
                    P.Spin*=-.52;
                    P.FlightStart=Now;
                    ++P.Bounces;
                    ++ShardContacts;
                    P.Life=FMath::Min(P.Life,Age+(P.Bounces==1?.73:.21));
                    if(!Glass)SkidDust(Hit,Slide,Closing);
                }
                P.LastSample=Pos;
            }
            else if(Speed.Z>=0.)P.LastSample=Pos;
            const double Distance=FVector::Distance(Pos,Eye);
            const double NearFade=FMath::SmoothStep(125.,650.,Distance);
            const double Scale=NearFade*(1.-FMath::SmoothStep(.62,1.,T));
            FVector X,Y,Z;
            if(Spark||Water)
            {
                // Tail length is shutter travel, independent of frame time.
                X=CantonCollapseLocal::UnitOr(Speed,FVector::UpVector);
                X.FindBestAxisVectors(Y,Z);
                const double Trail=Speed.Size()*FMath::Min(Age,Water?.041:.076);
                const double Width=FMath::Max(P.Size.X*.35,FMath::Min(Spark?55.:26.,Distance*Aperture*.00152));
                X*=FMath::Max(Width,Trail*.5)*Scale;
                Pos-=X;
                Y*=Width*Scale;
                Z*=Width*Scale;
            }
            else
            {
                const FQuat Q=FQuat(P.Axis,Age*P.Spin)*P.Facing;
                X=Q.GetAxisX()*(P.Size.X*Scale);
                Y=Q.GetAxisY()*(P.Size.Y*Scale);
                Z=Q.GetAxisZ()*(P.Size.Z*Scale);
            }
            const FVector Offset[]={X,-X*.77,Y+X*.1,Z-X*.21,-Y*.82,-Z};
            for(int J=0;J<6;++J)
            {
                S.Points[Base+J]=Pos+Offset[J];
                S.Normals[Base+J]=CantonCollapseLocal::UnitOr(Offset[J],FVector::UpVector);
            }
        }
        auto* Mesh=Draw[K].Get();
        if(Visible)Mesh->UpdateMeshSection(0,S.Points,S.Normals,{}, {}, {});
        if(Mesh->IsVisible()!=Visible)Mesh->SetVisibility(Visible);
    }
    return Live;
}

void UCantonCollapseFX::TickComponent(float DeltaTime,ELevelTick TickType,FActorComponentTickFunction* TickFunction)
{
    Super::TickComponent(DeltaTime,TickType,TickFunction);
    if(!bReady)return;
    const auto* Controller=GetWorld()->GetFirstPlayerController();
    const auto* Camera=Controller?Controller->PlayerCameraManager.Get():nullptr;
    if(!Camera)return;
    const double Aperture=FMath::Tan(FMath::DegreesToRadians(.5*Camera->GetFOVAngle()));
    const FVector Eye=Camera->GetCameraLocation();
    const bool DustVisible=UpdateClouds(Eye,Camera->GetCameraRotation().Vector(),Aperture);
    const bool ChipsVisible=UpdateShards(Eye,Aperture);
    const double Pulse=FMath::Clamp((LightTime-Now)/.179,0.,1.);
    ContactLight->SetIntensity(float(LightPower*Pulse*Pulse));
    if(!DustVisible&&!ChipsVisible&&Pulse<=0.)SetComponentTickEnabled(false);
    Now+=DeltaTime;
}

void UCantonCollapseFX::Report() const
{
    UE_LOG(LogTemp,Display,TEXT("Canton masonry Niagara bursts=%d chip contacts=%d skid clouds=%d mineralCuts=%d windowCuts=%d"),
        PowderBursts,ShardContacts,SkidCursor,MineralCuts,WindowCuts);
}

void UCantonCollapseFX::EndPlay(const EEndPlayReason::Type Reason)
{
    bReady=false;
    for(const auto& Mesh:Sheets)if(IsValid(Mesh.Get()))Mesh->DestroyComponent();
    for(const auto& Mesh:Draw)if(IsValid(Mesh.Get()))Mesh->DestroyComponent();
    if(IsValid(ContactLight.Get()))ContactLight->DestroyComponent();
    Sheets.Reset();
    DustMats.Reset();
    Draw.Reset();
    Clouds.Reset();
    Recent.Reset();
    FreshCuts.Reset();
    Super::EndPlay(Reason);
}
