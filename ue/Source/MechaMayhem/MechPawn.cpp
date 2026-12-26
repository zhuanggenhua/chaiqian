#include "CantonBattle.h"
#include "CantonArena.h"
#include "Engine/World.h"
#include "Engine/StaticMeshActor.h"
#include "Components/StaticMeshComponent.h"
#include "EngineUtils.h"
#include "Components/BoxComponent.h"
#include "Camera/CameraComponent.h"
#include "ProceduralMeshComponent.h"

AMechPawn::AMechPawn()
{
    RootComponent=CreateDefaultSubobject<USceneComponent>(TEXT("Chassis"));
    Armor=CreateDefaultSubobject<UMechArmor>(TEXT("Armor"));
    Drive=CreateDefaultSubobject<UMechDrive>(TEXT("Drive"));
    Arms=CreateDefaultSubobject<UMechArmament>(TEXT("Armament"));
}

bool AMechPawn::BindRig(FName Team,ACantonPlaza* Scene)
{
    Plaza=Scene;
    Tags.Add(Team);
    TMap<FName,AStaticMeshActor*> Sources;
    for(TActorIterator<AStaticMeshActor> It(GetWorld());It;++It)
        if(It->ActorHasTag(Team)&&It->Tags.Num()>1) Sources.Add(It->Tags[1],*It);
    if(!Sources.Contains("Body"))return false;
    auto& F=Frame();
    Arms->Build.Recalculate();
    Armor->Configure(Arms->Build);
    F.Base=Sources["Body"]->GetActorLocation();
    F.Yaw=Sources["Body"]->GetActorRotation().Yaw+90;
    SetActorLocationAndRotation(F.Base,FRotator(0,F.Yaw,0));
    for(auto& Entry:Sources)
    {
        auto* Source=Entry.Value;
        auto* Original=Source->GetStaticMeshComponent();
        auto* Piece=NewObject<UStaticMeshComponent>(this,Entry.Key);
        Piece->SetupAttachment(RootComponent);
        Piece->SetMobility(EComponentMobility::Movable);
        Piece->SetStaticMesh(Original->GetStaticMesh());
        Piece->SetCollisionProfileName(Original->GetCollisionProfileName());
        Piece->SetCollisionEnabled(Original->GetCollisionEnabled());
        Piece->SetCollisionResponseToChannels(Original->GetCollisionResponseToChannels());
        Piece->ComponentTags.Add(Entry.Key);
        for(int32 i=0;i<Original->GetNumMaterials();++i)Piece->SetMaterial(i,Original->GetMaterial(i));
        Piece->RegisterComponent();
        Piece->SetWorldTransform(Original->GetComponentTransform());
        FFramePiece& Part=F.Parts.Add(Entry.Key);
        Part.Mesh=Piece;
        Part.Offset=Piece->GetRelativeLocation();
        Source->SetActorHiddenInGame(true);
        Source->SetActorEnableCollision(false);
    }
    if(!F.Biped.Bind(F))return false;
    F.Biped.Fit(Arms->Build.Slot[4],Arms->Build.Slot[5],Arms->Build.Slot[1]==1);
    Drive->ResetRange();
    return true;
}

void AMechPawn::Animate(float Dt,bool Suspended)
{
    auto& F=Frame();
    SetActorLocationAndRotation(F.Base,FRotator(0,F.Yaw,0));
    // A falling chassis has no stance foot. A surface pin above a shaft
    // would otherwise pull alternate feet up as the hip moves past them.
    Drive->Support(Dt,Suspended||DownSpeed>0||F.Fall>0||F.Biped.JetLift>0);
    F.Pose(Dt);
}

FName FCombatFrame::Section(FName Joint)
{
    if(Joint=="FootL"||Joint=="FootR")return Joint;
    if(Joint=="FemurL"||Joint=="CalfL")return "LegL";
    if(Joint=="FemurR"||Joint=="CalfR")return "LegR";
    if(Joint=="UpperL"||Joint=="ForeL"||Joint=="Coupling")return "ArmL";
    if(Joint=="UpperR"||Joint=="ForeR"||Joint=="Rifle")return "ArmR";
    if(Joint=="Gun"||Joint=="Cells"||Joint=="MountR"||Joint=="MountL")return "Cannon";
    if(Joint=="Skull")return "Head";
    check(Joint=="Body"||Joint=="Basin");
    return "Body";
}

void UMechArmor::Configure(const FLoadout& Build)
{
    auto Set=[this](FName Id,float HP){Frame.Sections.Add(Id,FCombatFrame::FSection{HP,HP});};
    Set("Body",Build.PartHP(4));
    Set("Head",Build.PartHP(3));
    Set("Cannon",Build.PartHP(2));
    Set("ArmL",Build.PartHP(1));
    Set("ArmR",Build.PartHP(0));
    Set("LegL",Build.PartHP(5));
    Set("LegR",Build.PartHP(5));
    Set("FootL",Build.PartHP(5)*.6f);
    Set("FootR",Build.PartHP(5)*.6f);
}

void UMechArmor::Strike(FName Joint,float Amount,bool Thermal)
{
    const FName Id=FCombatFrame::Section(Joint);
    auto& HP=Frame.Sections.FindChecked(Id).HP;
    if(HP<=0||Amount<=0||Frame.Hull()<=0)return;
    if(!Thermal)Frame.Parts.FindChecked(Joint).Kick=1;
    HP=FMath::Max(0.f,HP-Amount);
    if(HP>0)return;
    auto* Unit=CastChecked<AMechPawn>(GetOwner());
    const bool Leg=Id=="LegL"||Id=="LegR";
    const FName Child=Leg?FName(Id=="LegL"?"FootL":"FootR"):NAME_None;
    if(Id!="Body")
    {
        // The imported render meshes may have only triangle collision. Use one
        // oriented rigid body for each disconnected assembly, retaining its pose.
        const FQuat Basis=FRotator(0,Frame.Yaw,0).Quaternion();
        const FTransform Local(Basis,Frame.Base);
        FBox Box(ForceInit);
        TArray<UStaticMeshComponent*,TInlineAllocator<4>> Loose;
        for(auto& Pair:Frame.Parts)
        {
            if(Pair.Value.Detached||(FCombatFrame::Section(Pair.Key)!=Id&&Pair.Key!=Child))continue;
            Loose.Add(Pair.Value.Mesh.Get());
            auto* Mesh=Pair.Value.Mesh.Get();
            Pair.Value.Detached=true;
            Mesh->SetCollisionEnabled(ECollisionEnabled::NoCollision);
            if(!Mesh->bHiddenInGame)Box+=Mesh->CalcBounds(Mesh->GetComponentTransform().GetRelativeTransform(Local)).GetBox();
        }
        if(Box.IsValid)
        {
            auto* Rigid=NewObject<UBoxComponent>(Unit);
            Rigid->SetBoxExtent(Box.GetExtent()*.88);
            Rigid->SetWorldTransform(FTransform(Basis,Local.TransformPosition(Box.GetCenter())));
            Rigid->SetCollisionProfileName(TEXT("PhysicsActor"));
            Rigid->SetCollisionEnabled(ECollisionEnabled::PhysicsOnly);
            Rigid->SetCollisionResponseToChannel(ECC_Visibility,ECR_Ignore);
            Rigid->SetCollisionResponseToChannel(ECC_Pawn,ECR_Ignore);
            Rigid->RegisterComponent();
            for(auto* Mesh:Loose)Mesh->AttachToComponent(Rigid,FAttachmentTransformRules::KeepWorldTransform);
            const double Side=Box.GetCenter().Y<0?-1.:1.;
            Rigid->SetSimulatePhysics(true);
            Rigid->SetPhysicsLinearVelocity(Thermal?Frame.Momentum+FVector(0,0,-Unit->DownSpeed):Basis.RotateVector(FVector(-160,420*Side,200)));
            Rigid->SetPhysicsAngularVelocityInRadians(Basis.RotateVector(FVector(-Side,.4,1.2)));
            UE_LOG(LogTemp,Display,TEXT("Separated %s physics=%d core=%.0f"),*Id.ToString(),Rigid->IsSimulatingPhysics(),Frame.Hull());
        }
    }
    if(Leg)Frame.Sections.FindChecked(Child).HP=0;
    if(Leg||Id=="FootL"||Id=="FootR")Unit->Drive->ApplyLegDamage();
    if(Frame.Hull()<=0)
    {
        Frame.Fall=2.3f;
        Frame.Movement=0;
        Frame.Momentum=FVector::ZeroVector;
    }
}

int32 UMechArmament::Cost(EMechAction Action)
{
    using A=EMechAction;
    switch(Action)
    {
        case A::Gun: case A::Charge: case A::Drill: case A::Barrage: case A::Sweep:return 2;
        case A::Scout:return 0;
        default:return 1;
    }
}

static int32 ReactorDraw(EMechAction Action)
{
    using A=EMechAction;
    return Action==A::Sweep?2:Action==A::Charge||Action==A::Barrage?1:0;
}

int32 UMechArmament::Reserve(EMechAction Action) const
{
    using A=EMechAction;
    switch(Action)
    {
        case A::Rocket:return Missiles;
        case A::Gun:return Shells;
        case A::Barrage:return Salvos;
        case A::Burst:return Bullets;
        default:return -1;
    }
}

bool FLoadout::Supports(EMechAction Action) const
{
    using A=EMechAction;
    switch(Action)
    {
        case A::Pulse: case A::Sweep:return !Slot[0];
        case A::Rocket:return Slot[2]!=2||Slot[0];
        case A::Barrage:return Slot[2]==1||Slot[0];
        case A::Gun:return Slot[2]!=1;
        case A::Charge: case A::Wall:return Slot[1]!=0;
        case A::Drill: case A::ThrowBit:return !Slot[1];
        case A::Scout:return !Slot[3];
        case A::Burst: case A::Hammer:return true;
    }
    return false;
}

bool UMechArmament::Equipped(EMechAction Action) const
{
    using A=EMechAction;
    const auto& Unit=*CastChecked<AMechPawn>(GetOwner());
    const auto& F=Unit.Frame();
    const auto* K=Build.Slot;
    const bool Right=F.Health("UpperR")>0&&F.Health("ForeR")>0;
    const bool Left=!bSpent&&F.Health("UpperL")>0&&F.Health("ForeL")>0;
    const bool Shoulder=F.Health("MountR")>0&&F.Health("Gun")>0;
    if(F.Hull()<=0||!Build.Supports(Action))return false;
    switch(Action)
    {
        case A::Pulse: case A::Sweep:return Right&&F.Health("Rifle")>0;
        case A::Rocket:return (Shoulder&&K[2]!=2)||(Right&&K[0]);
        case A::Barrage:return (Shoulder&&K[2]==1)||(Right&&K[0]);
        case A::Gun:return Shoulder;
        case A::Burst:return true;
        case A::Hammer:return Right;
        case A::Charge: case A::Drill:return Left&&Unit.Drive->Legs()==2;
        case A::Wall: case A::ThrowBit:return Left;
        case A::Scout:return F.Health("Skull")>0;
    }
    return false;
}

bool UMechArmament::CanUse(EMechAction Action) const
{
    return Equipped(Action)&&AP>=Cost(Action)&&Energy>=ReactorDraw(Action)&&Reserve(Action)!=0;
}

bool UMechArmament::Spend(EMechAction Action)
{
    using A=EMechAction;
    if(!CanUse(Action))return false;
    LastAction=Action;
    AP-=Cost(Action);
    Energy-=ReactorDraw(Action);
    switch(Action)
    {
        case A::Gun:--Shells;LastMount="Gun";break;
        case A::Rocket:--Missiles;break;
        case A::Barrage:--Salvos;break;
        case A::Burst:Bullets=FMath::Max(0,Bullets-3);LastMount="Body";break;
        case A::Wall:case A::ThrowBit:bSpent=true;LastMount="ForeL";break;
        case A::Charge:case A::Drill:LastMount="ForeL";break;
        case A::Hammer:LastMount="ForeR";break;
        default:LastMount="Rifle";break;
    }
    UE_LOG(LogTemp,Display,TEXT("Mech payment action=%d ap=%d en=%d shells=%d rockets=%d salvos=%d bullets=%d spent=%d"),
        int(Action),AP,Energy,Shells,Missiles,Salvos,Bullets,bSpent);
    return true;
}

void UMechArmament::BeginTurn()
{
    AP=3;
    Energy=FMath::Min(3,Energy+1);
    CastChecked<AMechPawn>(GetOwner())->Drive->ResetRange();
}

FVector UMechArmament::Port(bool Heavy) const
{
    auto& F=CastChecked<AMechPawn>(GetOwner())->Frame();
    const auto& T=F.Parts.FindChecked(Heavy?"Gun":"Rifle").Mesh->GetComponentTransform();
    return T.TransformPosition(Heavy?FVector(0,Build.Slot[2]==2?5550:4717,390):FVector(-280,3595,-1060));
}

bool UMechArmament::TraceShot(bool Heavy,FVector Aim,FVector& Muzzle,FHitResult& Hit)
{
    auto& F=CastChecked<AMechPawn>(GetOwner())->Frame();
    if(Heavy)LastMount="Gun";
    if(LastMount=="Body")
    {
        AimRotary(Aim,0,true);
        Muzzle=BarrelTip();
        F.Parts.FindChecked("Body").Kick=.38f;
    }
    else
    {
        Muzzle=Port(Heavy);
        if(Heavy)F.Cannon=1;else F.Recoil=1;
    }
    Cooldown=Heavy?.72f:.24f;
    FCollisionQueryParams Q(SCENE_QUERY_STAT(MechShot),true,GetOwner());
    Q.bReturnFaceIndex=true;
    return CastChecked<AMechPawn>(GetOwner())->Plaza->TraceWeapon(Hit,Muzzle,Aim+(Aim-Muzzle).GetSafeNormal()*80,Q);
}

float FCombatFrame::Health(FName Joint) const
{
    if(!Parts.Contains(Joint))return 0;
    const auto& State=Sections.FindChecked(Section(Joint));
    return State.HP/State.Max;
}

// Anchor the stance foot in plaza coordinates. The other foot advances on a
// separate swing curve, including during turns in place.
void UMechDrive::Support(float Dt,bool Suspended)
{
    auto& Unit=*CastChecked<AMechPawn>(GetOwner());
    auto& F=Unit.Frame();
    const FQuat Facing=FRotator(0,F.Yaw,0).Quaternion();
    float Need=0;
    int Next=-1;
    FVector Goal[2];
    for(int i=0;i<2;++i)
    {
        auto& Pin=F.Feet[i];
        const auto& Joint=F.Parts.FindChecked(i?"FootR":"FootL");
        if(Joint.Detached)
        {
            if(F.FreeFoot==i)F.FreeFoot=-1;
            continue;
        }
        // Same stagger and stance width as the authored white chassis.
        const FVector Socket=Unit.IsA<ACantonPilot>()&&F.Biped.Stance==1.f?
            FVector(i?-400.:400.,i?1300.:-1300.,Joint.Offset.Z):Joint.Offset;
        Goal[i]=F.Base+Facing.RotateVector(Socket)*F.Scale;
        const float Z=Suspended?F.Base.Z:Unit.Plaza->Ground(Goal[i]);
        Goal[i].Z=F.Base.Z+FMath::Clamp(Z-float(F.Base.Z),-420.f,395.f)+Joint.Offset.Z*F.Scale;
        if(!F.bAnchored||Suspended||FVector::Dist2D(Pin,Goal[i])>2200)
        {
            Pin=Goal[i];
            F.FootYaw[i]=F.Yaw;
            continue;
        }
        const float Miss=FVector::Dist2D(Pin,Goal[i]);
        const float YawError=FMath::FindDeltaAngleDegrees(F.FootYaw[i],F.Yaw);
        const bool Leading=(YawError>0)==(i==1);
        const float Error=Miss+FMath::Abs(Pin.Z-Goal[i].Z)+FMath::Abs(YawError)*(Leading?13.f:9.f)*F.Scale;
        if(Error>Need){Need=Error;Next=i;}
    }
    F.bAnchored=!Suspended;
    if(Suspended){F.FreeFoot=-1;F.Sink=0;return;}
    if(F.FreeFoot<0&&Next>=0&&Need>(F.Movement>.1f?355.f:90.f)*F.Scale)
    {
        F.FreeFoot=Next;
        F.LiftFrom=F.Feet[Next];
        F.StepClock=0;
        F.ToeStart=F.FootYaw[Next];
    }
    if(F.FreeFoot>=0)
    {
        int i=F.FreeFoot;
        auto& P=F.Feet[i];
        F.StepClock=FMath::Min(1.f,F.StepClock+Dt/(F.Biped.Cycle+.082f*(1-F.Movement)));
        const float T=FMath::SmoothStep(0.f,1.f,F.StepClock);
        FVector To=Goal[i];
        if(F.Movement>.08f)To+=Facing.RotateVector(F.Walk)*F.Movement*265*F.Scale;
        const float Clearance=FMath::Square(FMath::Sin(PI*F.StepClock));
        To+=Facing.RotateVector(FVector(0,i?106.:-106.,0))*Clearance*F.Scale;
        P=FMath::Lerp(F.LiftFrom,To,T);
        F.FootYaw[i]=F.ToeStart+T*FMath::FindDeltaAngleDegrees(F.ToeStart,F.Yaw);
        P.Z+=Clearance*(247+94*F.Movement)*F.Scale;
        if(T>=1)
        {
            F.FreeFoot=-1;
            F.Biped.Land=1;
            if(FVector::Dist2D(P,F.LiftFrom)>300)
            {
                OnStep.Broadcast(P-FVector(0,0,360*F.Scale),i==1);
            }
        }
    }
    const bool LossL=F.Health("FemurL")*F.Health("CalfL")*F.Health("FootL")<=0;
    const bool LossR=F.Health("FemurR")*F.Health("CalfR")*F.Health("FootR")<=0;
    F.Sink=FMath::FInterpTo(F.Sink,LossL&&LossR?1080.f:LossL||LossR?485.f:0.f,Dt,5);
    F.Bank=FMath::FInterpTo(F.Bank,LossL==LossR?0.f:LossL?-7.f:7.f,Dt,5);
}
void FCombatFrame::Pose(float Dt)
{
    Biped.Solve(*this,Dt);
}

float UMechDrive::SupportedRange(int32 LegCount) const
{
    const int32 Metres=CastChecked<AMechPawn>(GetOwner())->Arms->Build.Move;
    return Metres*(LegCount==2?100.f:LegCount==1?36.f:0.f);
}

void UMechDrive::ResetRange()
{
    Budget=SupportedRange(Legs());
    RangeLeft=Budget;
}

void UMechDrive::ApplyLegDamage()
{
    const int32 LegCount=Legs();
    Budget=SupportedRange(LegCount);
    RangeLeft=FMath::Min(RangeLeft,Budget);
    if(!LegCount)Speed=FVector::ZeroVector;
}

void UMechDrive::GrantBoreRange()
{
    // On entry the web game's fuelMax is the unspent surface range plus
    // 65 metres. A subsequent turn starts with the ordinary allowance.
    Budget=RangeLeft+6500.f;
    RangeLeft=Budget;
}

int32 UMechDrive::Legs() const
{
    const auto& F=CastChecked<AMechPawn>(GetOwner())->Frame();
    return (F.Health("FootL")*F.Health("CalfL")*F.Health("FemurL")>0)
        + (F.Health("FootR")*F.Health("CalfR")*F.Health("FemurR")>0);
}

FVector UMechDrive::ConstrainWall(FVector From,FVector To) const
{
    const auto* Match=GetWorld()->GetGameState<ACantonState>();
    if(!Match||!Match->Pilot||!Match->Pilot->Barrier)return To;
    const auto& P=*Match->Pilot;
    if(To.Z+6500<P.WallPos.Z||To.Z>P.WallPos.Z+5360)return To;
    const FVector N=P.WallNormal,Side(-N.Y,N.X,0);
    // Sweep the chassis against the same nine facets used by the shield mesh.
    for(int i=-4;i<=4;i++)
    {
        const FVector Center=P.WallPos+Side*(i*1140)-N*(i*i*55);
        const double U=FMath::Clamp((To-Center).Dot(Side),-560.,560.);
        const FVector Closest=Center+Side*U;
        const FVector D=(To-Closest).GetSafeNormal2D();
        if(FVector::Dist2D(To,Closest)<1450&&(To-From).Dot(D)<0)
            To-=D*(To-From).Dot(D);
    }
    return To;
}

void UMechDrive::Move(FVector Stick,float Yaw,float Pitch,float Dt,bool Underground,bool Boost,bool Light,const FVector& Opponent)
{
    auto& Unit=*CastChecked<AMechPawn>(GetOwner());
    auto& F=Unit.Frame();
    const FRotator Aim(0,Yaw,0);
    const int32 Count=Legs();
    if(Underground&&!Unit.Arms->Equipped(EMechAction::Drill))
    {
        Speed=FVector::ZeroVector;
        F.Movement=0;
        F.Yaw=FMath::FixedTurn(F.Yaw,Yaw,64*Dt);
        return;
    }
    const float MaxSpeed=Underground?1850:Count==2 ? (Light?1880:1450) : Count==1 ? 522 : 0;
    Speed=FMath::VInterpConstantTo(Speed,Aim.RotateVector(Stick.GetSafeNormal())*MaxSpeed,Dt,3300);
    if(Boost&&Count==2)Speed=Aim.Vector()*5600;
    const FVector Before=F.Base;
    FVector Next=Before+(Speed*Dt).GetClampedToMaxSize(Boost?5600.f*Dt:RangeLeft);
    if(Underground)
    {
        const float Grade=FMath::DegreesToRadians(FMath::Clamp(Pitch+9.74f,-24.6f,24.6f));
        Next.Z=FMath::Min(Before.Z+(Next-Before).Dot(Aim.Vector())*FMath::Tan(Grade),-9062.*F.Scale-235.);
        Next=Before+(Next-Before).GetClampedToMaxSize(RangeLeft);
    }
    if(!Underground)Next=ConstrainWall(Before,Next);
    if(FMath::Abs(Next.Z-Opponent.Z)<7600&&FVector::Dist2D(Next,Opponent)<3100&&
       FVector::DistSquared2D(Next,Opponent)<FVector::DistSquared2D(Before,Opponent))Next=Before;
    if (Boost||FVector::Dist2D(Next,Before)<=RangeLeft+.01f) F.Base=Next;
    float Travel=FVector::Dist(Before,F.Base);
    F.Walk=Aim.UnrotateVector(Speed.GetSafeNormal2D());
    if(!Boost)RangeLeft=FMath::Max(0.f,RangeLeft-Travel);
    const float Old=F.Yaw;
    F.Yaw=F.Biped.Turn(F.Yaw,Yaw,Dt,!Underground&&Count==2&&!Boost&&F.Fall<=0);
    Travel+=FMath::Abs(FMath::FindDeltaAngleDegrees(Old,F.Yaw))*11;
    F.AimPitch=FMath::FInterpTo(F.AimPitch,Pitch,Dt,7);
    F.ArmYaw=FMath::FInterpTo(F.ArmYaw,0.f,Dt,9);
    F.ArmLift=FMath::FInterpTo(F.ArmLift,0.f,Dt,9);
    F.Stride+=Travel/490;
    F.Movement=FMath::FInterpTo(F.Movement,FMath::Clamp(Travel/(1400*Dt+.001f),0.f,1.f),Dt,8);
}


void AMechPawn::SettleFeet(float Dt)
{
    auto& F=Frame();
    const FVector Side=FRotator(0,F.Yaw,0).RotateVector(FVector(0,735*F.Scale,0));
    // Contact on either surviving leg still supports the chassis. No minimum
    // elevation or search for a ledge far outside the actual stance.
    auto SolidFloor=[&](const FVector& Site)
    {
        const float Height=Plaza->FloorBelow(Site);
        return Height>CantonArena::Lava&&Height<=Site.Z+500.?Height:-MAX_flt;
    };
    float Support=-MAX_flt;
    for(int Sign : {-1,1})
    {
        if(F.Health(Sign<0?"FootL":"FootR")<=0)continue;
        Support=FMath::Max(Support,SolidFloor(F.Base+Side*Sign));
    }
    // With neither foot attached, the remaining shin or hip rests on the ground.
    if(!Drive->Legs())
    {
        const bool Shins=F.Health("CalfL")>0||F.Health("CalfR")>0;
        FVector Site=F.Base;
        const double Gap=F.Scale*(Shins?460.:2080.);
        Site.Z+=Gap;
        Support=SolidFloor(Site)-Gap;
    }
    const bool Liquid=Support==-MAX_flt;
    if(Liquid)
    {
        // The rendered liquid surface is not a floor. Enter with the current
        // velocity, then approach a viscous terminal speed while submerged.
        constexpr double Level=CantonArena::Lava;
        if(F.Base.Z<=Level)
        {
            constexpr double Drag=1.75;
            const double Terminal=-GetWorld()->GetGravityZ()/Drag;
            const double Excess=DownSpeed-Terminal,Decay=FMath::Exp(-Drag*Dt);
            F.Base.Z-=Terminal*Dt+Excess*(1.-Decay)/Drag;
            DownSpeed=Terminal+Excess*Decay;
            return;
        }
        Support=Level;
    }
    if(Support>=F.Base.Z)
    {
        F.Base.Z=FMath::Min(double(Support),F.Base.Z+2200.*Dt);
        DownSpeed=0;
        return;
    }
    const float Gravity=-GetWorld()->GetGravityZ();
    F.Base.Z=FMath::Max(double(Support),F.Base.Z-(DownSpeed+.5*Gravity*Dt)*Dt);
    DownSpeed=F.Base.Z<=Support&&!Liquid?0:DownSpeed+Gravity*Dt;
}
