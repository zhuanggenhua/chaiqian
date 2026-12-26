#include "CantonBattle.h"
#include "Breakout.h"
#include "Misc/CommandLine.h"
#include "Misc/Parse.h"
#include "Presentation/ImpactSurface.h"
#include "SeismicContact.h"
#include "Chaos/TriangleMeshImplicitObject.h"
#include "PhysicsEngine/BodySetup.h"
#include "CantonArena.h"
#include "SalvoRoute.h"
#include "Engine/StaticMeshActor.h"
#include "Engine/OverlapResult.h"
#include "GameFramework/PlayerController.h"
#include "GameFramework/PlayerInput.h"
#include "Camera/CameraComponent.h"
#include "Materials/MaterialInstanceDynamic.h"
#include "ProceduralMeshComponent.h"
#include "Engine/PointLight.h"
#include "Components/PointLightComponent.h"

FName CantonBreakout::Contact(const ACantonPlaza& Plaza,const FCombatFrame& E,FVector Mouth,FVector& Point)
{
    // Find a living sole in the actual rising plug. Horizontal
    // proximity alone cannot knock down a mech in another tunnel.
    double Best=FMath::Square(Radius);
    Point=FVector::ZeroVector;
    FName Touch=NAME_None;
    for(FName Side:{"FootL","FootR"})
    {
        if(E.Health(Side)<=0)continue;
        auto* Mesh=E.Parts.FindChecked(Side).Mesh.Get();
        auto* Setup=Mesh->GetBodySetup();
        if(!Setup||Mesh->Bounds.GetBox().ComputeSquaredDistanceToPoint(Mouth)>Best)continue;
        for(const auto& Hull:Setup->TriMeshGeometries)if(Hull)
        {
            const auto& V=Hull->Particles();
            for(int32 I=0;I<int32(V.Size());++I)
            {
                const FVector P=Mesh->GetComponentTransform().TransformPosition(FVector(V.GetX(I)));
                const double Distance=FVector::DistSquared(P,Mouth);
                if(Distance>=Best||Plaza.SoilBlocks(Mouth,P))continue;
                Best=Distance;Point=P;Touch=Side;
            }
        }
    }
    return Touch;
}

FVector ACantonPilot::AimPoint(FHitResult* OutHit) const
{
    FCollisionQueryParams Query(SCENE_QUERY_STAT(Aim),true);
    Query.AddIgnoredActor(this);
    FHitResult Hit;
    FVector Eye=Lens->GetComponentLocation(),End=Eye+SightRay()*125000;
    const bool bHit=Plaza->TraceWeapon(Hit,Eye,End,Query);
    if(OutHit)*OutHit=Hit;
    return bHit?Hit.ImpactPoint:End;
}
void ACantonPilot::Damage(int32 Victim,FName Joint,FVector Point,float Amount,float Radius,bool Thermal)
{
    AMechPawn* Unit=Victim?Battle->Rival.Get():this;
    auto& F=Unit->Frame();
    auto* Part=F.Parts.Find(Joint);
    if(!Part||Part->Detached||Battle->bEnded)return;
    if(Radius>0)Scar(*Part,Point,Radius);
    const float Before=F.Hull();
    Unit->Armor->Strike(Joint,Amount,Thermal);
    if(Victim&&Before>F.Hull())
    {
        HullLoss=(LossTime>1.f?HullLoss:0.f)+Before-F.Hull();
        LossTime=1.45f;
    }
    if(Part->Detached)
    {
        Debris(Point,FVector::UpVector,980,true);
        Freeze=FMath::Max(Freeze,.055f);
        Cue(Sfx::StrikeB,.45f,.95f,Point);
    }
    if(!Victim&&Before>30&&F.Hull()<=30&&F.Hull()>0)Cue(Sfx::Warning,.38f);
    if(!Victim&&!Arms->Equipped(EMechAction::Scout))bScout=false;
    if(!Thermal||Radius>0)HitPulse=.19f;
    GetWorld()->GetAuthGameMode<ACantonBattleMode>()->CheckVictory();
    if(Battle->bEnded)
    {
        if(Thermal)Battle->MagmaVictim=Victim;
        Drive->Speed=FVector::ZeroVector;
        for(int i=0;i<8;i++)
            Puff(Point+FMath::VRand()*1260,FVector::UpVector+FMath::VRand()*.4f,3200+i*460,1.2f+i*.36f,i<3);
        Shock=1.2f;
        Cue(Sfx::ExplodeB,.41f,.93f,Point);
        Cue(Victim?Sfx::Victory:Sfx::Defeat,.48f);
        UE_LOG(LogTemp,Display,TEXT("Canton shutdown victim=%d turn=%d"),Victim,Battle->Turn);
    }
    if(!Thermal||Radius>0)UE_LOG(LogTemp,Display,TEXT("Canton impact %s hull %.1f"),*Joint.ToString(),F.Hull());
}
void ACantonPilot::Blast(FVector At,float Radius,float Power,int32 Direct,FName Joint,const FHitResult* Hit)
{
    Cue(Sfx::Explode,.49f,1.f,At);
    // Sample the struck face before excavation or fracture removes it.
    BlastFX(At,Radius,Hit,Direct);
    // Snapshot exposure BEFORE either excavation or fracture changes the
    // occluders. Start just outside the face so a shell striking the front
    // of a wall cannot send the back-side rays straight through that wall.
    const FVector Source=Hit?At+FVector(Hit->ImpactNormal)*2.:At;
    float Exposure[2]={1.f,1.f};
    for(int i=0;i<2;++i)
    {
        if(i==Direct)continue;
        const auto& Unit=i?Battle->Rival->Frame():Frame();
        FVector Target=Unit.Base;
        Target.Z+=FMath::Clamp(At.Z-Target.Z,450.,6350.);
        const double Reach=Radius+(Power>0?1582.*Unit.Scale+100.:2100.);
        if(FVector::DistSquared(Target,At)>FMath::Square(Reach))continue;
        if(Plaza->SoilBlocks(At,Target))
        {
            UE_LOG(LogTemp,Display,TEXT("Blast blocked by soil victim=%d"),i);
            Exposure[i]=0.f;
            continue;
        }
        // Ignore only this receiver's armour, never its actor. The pilot
        // also owns the deployed wall and the forearm guard.
        FCollisionQueryParams CoverQuery(SCENE_QUERY_STAT(BlastCover),true);
        for(const auto& Pair:Unit.Parts)
            if(Pair.Value.Mesh.IsValid()&&!Pair.Value.Detached)
                CoverQuery.AddIgnoredComponent(Pair.Value.Mesh.Get());
        FVector Side=FVector::UpVector.Cross(Target-Source).GetSafeNormal();
        if(Side.IsNearlyZero())Side=FVector::RightVector;
        Side*=980.*Unit.Scale;
        const FVector Up(0.,0.,870.*Unit.Scale);
        // Centre plus four samples across the exposed section of the rig.
        // Clamp the lower sample above its sole even for low ground bursts.
        int32 Clear=0;
        for(FVector Probe:{Target,Target+Side,Target-Side,Target+Up,Target-Up})
        {
            Probe.Z=FMath::Clamp(Probe.Z,Unit.Base.Z+80.,Unit.Base.Z+6350.);
            FHitResult Cover;
            if(!Plaza->TraceWeapon(Cover,Source,Probe,CoverQuery)||
                (!Cover.GetComponent()&&!Plaza->SoilBlocks(At,Probe)))++Clear;
        }
        Exposure[i]=Clear/5.f;
        if(Clear<5)UE_LOG(LogTemp,Display,TEXT("Blast cover victim=%d clear=%d/5"),i,Clear);
    }
    Plaza->StrikeSurface(At,Radius,Hit?Hit->TraceEnd-Hit->TraceStart:FVector::ZeroVector,Radius,Radius*.12f);
    for(int i=0;i<2;i++)
    {
        if(Exposure[i]<=0.f)continue;
        FVector P=(i?Battle->Rival->Frame():Frame()).Base;
        P.Z+=FMath::Clamp(At.Z-P.Z,450.,6350.);
        if(Power>0)
        {
            const auto& Unit=i?Battle->Rival->Frame():Frame();
            const bool Contact=i==Direct;
            const double Dist=FMath::Max(0.,FVector::Dist(P,At)-1582.*Unit.Scale);
            if(!Contact&&Dist>Radius+100)continue;
            FName Nearest=Contact?Joint:FName("Body");
            double Best=MAX_dbl;
            if(!Contact)for(const auto& Pair:Unit.Parts)
            {
                if(Pair.Value.Detached||Pair.Value.Mesh->bHiddenInGame)continue;
                const double D=FVector::DistSquared(Pair.Value.Mesh->Bounds.Origin,At);
                if(D<Best){Best=D;Nearest=Pair.Key;}
            }
            const float ShockDamage=FMath::Max(Contact?FMath::CeilToInt(31*Power):0,FMath::CeilToInt(39*Power*Exposure[i]*(1.-Dist/(Radius+200))));
            const FName Group=FCombatFrame::Section(Nearest);
            if(Group!="Body")Damage(i,Nearest,At,(Contact?FMath::CeilToInt(39*Power):ShockDamage)+8*Exposure[i],490);
            const bool Leg=Contact&&(Group=="LegL"||Group=="LegR"||Group=="FootL"||Group=="FootR");
            Damage(i,Group=="Body"?Nearest:FName("Body"),At,Leg?FMath::CeilToFloat(ShockDamage*.38f):ShockDamage,550);
            UE_LOG(LogTemp,Display,TEXT("Explosion victim=%d part=%s direct=%d leg=%d damage=%.0f"),i,*Nearest.ToString(),Contact,Leg,Leg?FMath::CeilToFloat(ShockDamage*.38f):ShockDamage);
            continue;
        }
        float F=1-FVector::Dist(P,At)/(Radius+2100);
        if(F>0)
        {
            const auto& Unit=i?Battle->Rival->Frame():Frame();
            FName Part="Body";
            if(At.Z-P.Z<-100)
            {
                const double Side=FRotator(0,Unit.Yaw,0).UnrotateVector(At-Unit.Base).Y;
                Part=Side>0?"CalfR":"CalfL";
                if(Unit.Health(Part)<=0)Part=Side>0?"CalfL":"CalfR";
                if(Unit.Health(Part)<=0)Part="Body";
            }
            Damage(i,Part,At,26*F*Exposure[i],560);
        }
    }
    Shock=FMath::Max(Shock,1.f);
    UE_LOG(LogTemp,Display,TEXT("Canton blast %s r=%.1f cuts=%d floor=%.0f"),*At.ToCompactString(),Radius,Plaza->CutCount(),Plaza->Ground(At));
}
FVector ACantonPilot::RocketPort(FName& Support,int32 Index,bool Planned) const
{
    const auto& A=Frame();
    const bool Wrist=A.Health("Gun")<=0||Arms->Build.Slot[2]==2||(Planned&&Arms->Build.Slot[2]!=1);
    Support=Wrist?"ForeR":"Cells";
    return A.Parts.FindChecked(Support).Mesh->GetComponentLocation()+
        FRotator(0,A.Yaw,0).RotateVector(FVector(1350,Planned?(Index-1)*250:0,320)*A.Scale);
}
void ACantonPilot::Launch(FVector Aim,int Index,bool Planned)
{
    auto& A=Frame();
    FName Support;
    const FVector Start=RocketPort(Support,Index,Planned);
    Arms->LastMount=Support=="ForeR"?"ForeR":"Gun";
    FHitResult Obstacle;
    if(!Planned&&MuzzleBlocked(this,Support,Start,Obstacle))
    {
        ReportContact(0,Obstacle.ImpactPoint,Obstacle,true);
        if(Barrier&&Obstacle.GetComponent()==Barrier)HitWall(30);
        else
        {
            const bool Direct=Obstacle.GetActor()==Battle->Rival&&Obstacle.GetComponent()&&!Obstacle.GetComponent()->ComponentTags.IsEmpty();
            Blast(Obstacle.ImpactPoint,2200,.79f,Direct?1:-1,Direct?Obstacle.GetComponent()->ComponentTags[0]:NAME_None,&Obstacle);
        }
        return;
    }
    const FVector Dir=(Aim-Start).GetSafeNormal2D();
    const FVector Side=FVector(-Dir.Y,Dir.X,0)*(900*(Index-1));
    FVector Goal=Start+(Aim-Start).GetClampedToMaxSize(38000);
    FVector Via=(Start+Goal)*.5;
    if(Planned)
    {
        Via=Start+Dir*900+Side+FVector(0,0,3200);
        Goal+=Side*.76;
        Goal.Z=Plaza->Ground(Goal);
    }
    FFlight& R=Rockets.AddDefaulted_GetRef();
    R.Start=R.Last=Start;R.Goal=Goal;R.Via=Via;
    R.Apex=Aim-Dir*400+Side*1.45+FVector(0,0,5400);
    R.T=Planned?-Index*.075f:0;
    R.Duration=Planned?.79f+FVector::Dist2D(A.Base,Aim)/17500.:FMath::Max(.35f,float(FVector::Dist(Start,Goal)/12900.));
    R.Slot=Index;R.Planned=Planned;
    if(!Planned)
    {
        LastRocketTarget=Goal;
        Plaza->PrepareServiceHit(Goal,2200.f);
        UE_LOG(LogTemp,Display,TEXT("Direct launch origin=%s goal=%s duration=%.3f AP=%d missiles=%d"),*Start.ToString(),*Goal.ToString(),R.Duration,Arms->AP,Arms->Missiles);
    }
    // Keep only the lateral velocity of the launcher, in world centimetres/s.
    const FVector Across(-Dir.Y,Dir.X,0);
    R.SideVelocity=Across*Drive->Speed.Dot(Across);
#if !UE_BUILD_SHIPPING
    if(TrialActive())FFlight::VerifyPath();
#endif
}
void ACantonPilot::NextVolley()
{
    check(!Targets.IsEmpty()&&Rockets.IsEmpty());
    for(int Index=0;Index<3;++Index)Launch(Targets[0],Index,true);
    Targets.RemoveAt(0);
    UE_LOG(LogTemp,Display,TEXT("Salvo wave remaining=%d"),Targets.Num());
}
void ACantonPilot::Push(FVector Point,FVector Direction,float Amount)
{
    auto& E=Battle->Rival->Frame();
    E.Momentum=Direction.GetSafeNormal2D()*6300;
    E.Fall=2.3f;
    E.Twist=12;
    Freeze=.074f;
    Shock=1.6f;
    if(Drilling==3)
    {
        const double Left=FVector::DistSquared(E.Parts.FindChecked("FootL").Mesh->Bounds.Origin,Point);
        const double Right=FVector::DistSquared(E.Parts.FindChecked("FootR").Mesh->Bounds.Origin,Point);
        const FName Foot=Left<Right?"FootL":"FootR";
        Damage(1,Foot,Point,Amount+8,480);
    }
    Damage(1,"Basin",Point,Amount,680);
    Debris(Point,Direction,1450,true);
    Cue(Sfx::Clash,.56f,.93f,Point);
    UE_LOG(LogTemp,Display,TEXT("Canton knockdown %.1f"),Amount);
}
bool ACantonPilot::ValidEntry() const
{
    return CantonArena::Inside(Entry)&&FVector::Dist2D(Entry,Frame().Base)>=300&&FVector::Dist2D(Entry,Battle->Rival->Frame().Base)>=1000;
}

// Check before spending AP or detaching the plate. The same query supplies
// the aiming warning and the anchor used to construct the barrier.
bool CantonWallSite(const AMechPawn& Pilot,const ACantonPlaza& Field,FVector Foe,FVector& Anchor,bool Report)
{
    const auto& Hull=Pilot.Frame();
    const FRotator Facing(0,Hull.Yaw,0);
    const FVector Forward=Facing.Vector();
    Anchor=Hull.Base+Forward*(3.64*920.*Hull.Scale);
    Anchor.Z=Field.Ground(Anchor);
    if(FVector::Dist2D(Anchor,Foe)<1750.||Anchor.Z < -420.)
    {
        if(Report)UE_LOG(LogTemp,Display,TEXT("Wall support foe=%.0f pilotZ=%.0f siteZ=%.0f"),FVector::Dist2D(Anchor,Foe),Hull.Base.Z,Anchor.Z);
        return false;
    }
    const FCollisionQueryParams Query(SCENE_QUERY_STAT(WallSite),true,&Pilot);
    // structure.js checks the fixed projector, not the translucent wings.
    // Exclude terrain (tested above), loose wreckage and dressing.
    const double Low=Hull.Base.Z+70.,High=Hull.Base.Z+5520.*Hull.Scale;
    TArray<FOverlapResult> Occupants;
    if(Pilot.GetWorld()->OverlapMultiByChannel(Occupants,FVector(Anchor.X,Anchor.Y,.5*(Low+High)),FQuat::Identity,
        ECC_Visibility,FCollisionShape::MakeBox(FVector(100,100,.5*(High-Low))),Query))
    {
        for(const auto& Hit:Occupants)
        {
            auto* Mesh=Hit.GetComponent();
            if(!Hit.bBlockingHit||!Mesh||Mesh->IsSimulatingPhysics())continue;
            const bool Original=Field.City.ContainsByPredicate([&](const FCitySurface& Surface){return Surface.Original.Get()==Hit.GetActor();});
            if(!Original&&!Mesh->ComponentHasTag(TEXT("CantonSection")))continue;
            if(Report)UE_LOG(LogTemp,Display,TEXT("Wall obstacle actor=%s component=%s bounds=%s half=%s"),
                *GetNameSafe(Hit.GetActor()),*GetNameSafe(Mesh),*Mesh->Bounds.Origin.ToCompactString(),*Mesh->Bounds.BoxExtent.ToCompactString());
            return false;
        }
    }
    return true;
}

void ACantonPilot::Act(ACantonCommander* PC,float Dt)
{
    auto& A=Frame();
    auto& E=Battle->Rival->Frame();
    auto Key=[&](FKey K){return DeckKey==K||(!(K==EKeys::LeftMouseButton&&(bDeckCursor||bDeckConsumed))&&PC->WasInputKeyJustPressed(K));};
    const bool Left=!bDeckCursor&&!bDeckConsumed&&PC->IsInputKeyDown(EKeys::LeftMouseButton),Right=PC->IsInputKeyDown(EKeys::RightMouseButton);
    const FVector Forward=FRotator(0,A.Yaw,0).Vector();
    using Action=EMechAction;
    if((Mode||bEntry||bScout)&&!Busy()&&Arms->Cooldown<=0)
    {
        const bool ToBarrage=!Mode&&Key(EKeys::Six)&&Arms->CanUse(Action::Barrage);
        const bool ToEntry=!bEntry&&Key(EKeys::Three)&&Arms->CanUse(Action::Drill);
        const bool ToScout=!bScout&&Key(EKeys::Four)&&Arms->Equipped(Action::Scout);
        if(ToBarrage||ToEntry||ToScout){Mode=0;Targets.Reset();bEntry=false;bScout=false;}
    }
    if(bEntry)
    {
        if(Key(EKeys::Escape)||Key(EKeys::RightMouseButton)){bEntry=false;Cue(Sfx::UiSelect,.18f,.9f);return;}
        const FVector Sight=FRotator(0,Yaw,0).Vector()*(3850+Pitch*53.);
        if(DeckKey!=EKeys::LeftMouseButton)
            Entry=A.Base+Sight.GetSafeNormal2D()*FMath::Clamp(Sight.Size2D()*A.Scale,3036.*A.Scale,5060.*A.Scale);
        Entry.Z=Plaza->Ground(Entry);
        if((Key(EKeys::LeftMouseButton)||Key(EKeys::Three)||Key(EKeys::SpaceBar))&&ValidEntry()&&Arms->Spend(Action::Drill))
        {
            bEntry=false;Drilling=1;ToolTime=0;GroundAnchor=A.Base;Drive->Speed=FVector::ZeroVector;
            Drive->GrantBoreRange();Cue(Sfx::Wind,.42f);
            UE_LOG(LogTemp,Display,TEXT("Bore entry distance=%.0f budget=%.0f"),FVector::Dist2D(Entry,A.Base),Drive->RangeLeft);
        }
        else if(Key(EKeys::LeftMouseButton)||Key(EKeys::Three)||Key(EKeys::SpaceBar))Cue(Sfx::UiError,.23f);
        return;
    }
    if(Drilling!=0&&!Arms->Equipped(Action::Drill))
    {
        Drilling=2;
        A.Lean=0;A.DigAngle=0;
        if(Key(EKeys::SpaceBar)||Key(EKeys::Three))Cue(Sfx::UiError,.22f);
    }
    else if(Drilling!=0)
    {
        ToolTime+=Dt;
        Spin=FMath::Fmod(Spin+Dt*(280+460*A.Biped.Drive),360.f);
        if(Drilling==1)
        {
            if(ToolTime-Dt<.44f&&ToolTime>=.44f)Cue(Sfx::Dive,.42f);
            const float T=FMath::SmoothStep(.58f,2.46f,ToolTime);
            const float Rush=FMath::SmoothStep(.25f,1.24f,ToolTime);
            const float Dive=FMath::SmoothStep(.44f,1.19f,ToolTime);
            A.DigAngle=-12+12*FMath::SmoothStep(0.f,.32f,ToolTime)-84*Dive
                +84*FMath::SmoothStep(1.84f,2.46f,ToolTime);
            A.Lean=-9*FMath::SmoothStep(0.f,.31f,ToolTime)-12*Dive+14*FMath::SmoothStep(1.8f,2.46f,ToolTime);
            A.Yaw=FMath::FixedTurn(A.Yaw,(Entry-GroundAnchor).Rotation().Yaw,132*Dt);
            A.Base=FMath::Lerp(GroundAnchor,Entry,Rush);
            A.Base.Z=FMath::Lerp(GroundAnchor.Z,-12400.,double(T))+FMath::Sin(Rush*PI)*244*A.Scale;
            if(T>=1){
                if(!TunnelWeapon(Arms->Selected))Arms->Selected=Arms->Equipped(Action::Pulse)?Action::Pulse:Action::Burst;
                Drilling=2;A.Lean=-7;A.DigAngle=-.1f;ToolTime=0;UE_LOG(LogTemp,Display,TEXT("Canton tunnel active"));}
        }
        else if(Drilling==2)
        {
            if(!Busy()&&!bDrawingBeam&&(Key(EKeys::SpaceBar)||Key(EKeys::Three)))
            {
                Drilling=3;ToolTime=0;GroundAnchor=A.Base;Cue(Sfx::Wind,.40f,1.11f);
                bArmed=true;bPickExit=true;
            }
        }
        else
        {
            float T=FMath::SmoothStep(.39f,2.12f,ToolTime);
            A.DigAngle=82*FMath::SmoothStep(0.f,.59f,ToolTime)*(1-FMath::SmoothStep(1.31f,2.08f,ToolTime));
            A.Lean=17*FMath::Sin(T*PI);
            A.Base.Z=FMath::Lerp(GroundAnchor.Z,bPickExit?0.:double(Plaza->Ground(ExitPoint)),T);
            if(ToolTime>1.46f)
            {
                if(bPickExit){
                FVector Exit=GroundAnchor;
                const FVector PlayerAim=FRotator(0,Yaw,0).Vector();
                double BestScore=-1.e10;
                for(int k=0;k<16;k++)
                {
                    const FVector D=FRotator(0,A.Yaw+k*22.5f,0).Vector();
                    FVector Candidate=GroundAnchor+D*4970;
                    if(CantonArena::Margin(Candidate)<0)continue;
                    const double Clearance=FVector::Dist2D(Candidate,E.Base);
                    const double TowerDistance=FMath::Sqrt(FMath::Square(Candidate.X/4150.)+FMath::Square(Candidate.Y/3300.));
                    const double FacingEnemy=PlayerAim.Dot((E.Base-Candidate).GetSafeNormal2D());
                    const double Score=Plaza->Ground(Candidate)*5+FacingEnemy*3900+D.Dot(Forward)*430
                        +FMath::Min(0.,Clearance-4850)*5+FMath::Min(0.,TowerDistance-1.92f)*16000;
                    if(Score>BestScore){Exit=Candidate;BestScore=Score;}
                }
                ExitPoint=Exit;bPickExit=false;}
                const FVector Exit=ExitPoint;
                const float Lift=FMath::SmoothStep(1.46f,2.65f,ToolTime);
                A.Base.X=FMath::Lerp(GroundAnchor.X,Exit.X,Lift);
                A.Base.Y=FMath::Lerp(GroundAnchor.Y,Exit.Y,Lift);
                A.Base.Z+=FMath::Sin(Lift*PI)*880;
            }
            if(bArmed&&A.Base.Z+7350.*A.Scale>=CantonBreakout::Mouth(*Plaza,A).Z)
            {
                bArmed=false;Cue(Sfx::Earth,.55f);Shock=1;
                const FVector Mouth=CantonBreakout::Mouth(*Plaza,A);
                FVector Point;
                const FName Touch=CantonBreakout::Contact(*Plaza,E,Mouth,Point);
                UE_LOG(LogTemp,Display,TEXT("Surface breakout foot=%s vertical=%.1f horizontal=%.1f"),
                    *Touch.ToString(),Mouth.Z-E.Base.Z,FVector::Dist2D(Mouth,E.Base));
                Plaza->Excavate(Mouth,CantonBreakout::Radius);
                Plaza->Fracture(Mouth,2900);Debris(Mouth,FVector::UpVector,2600,false);
                if(!Touch.IsNone())Push(Point,(E.Base-Mouth).GetSafeNormal2D().IsNearlyZero()?Forward:E.Base-Mouth,34);
            }
            if(ToolTime>2.65f){Cue(Sfx::Land,.47f);Drive->ExhaustRange();UE_LOG(LogTemp,Display,TEXT("Canton landing %s ground %.1f"),*A.Base.ToCompactString(),Plaza->Ground(A.Base));A.DigAngle=0;A.Lean=0;Drilling=0;Drive->Speed=FVector::ZeroVector;UE_LOG(LogTemp,Display,TEXT("Canton emerged"));}
        }
        if(CutDelay<=0&&Drilling&&(Drilling!=3||ToolTime<1.45f)&&(Drilling!=1||ToolTime>.21f)&&(Drilling!=2||Drive->Speed.Size()>40||ToolTime<.2f))
        {
            CutDelay=Drilling==2?.22f:.15f;
            FVector P=A.Base+FVector(0,0,3800);
            if(Drilling==1){P+=Forward*1090;P.Z-=4450;}
            if(Drilling==3)P.Z+=2700;
            Plaza->Excavate(P,3960);
            const FVector Bore=FRotator(FMath::Clamp(Pitch+9.74f,-24.6f,24.6f),A.Yaw,0).Vector();
            if(Drilling==2){A.DigAngle=Bore.Rotation().Pitch;Plaza->Excavate(P+Bore*3620,3440);}
            A.Biped.bCutThisFrame=true;
        }
        if(Drilling!=2)return;
    }
    if(Mode){PlanSalvo(PC,Dt);return;}
    if(bDrawingBeam){DrawBeamPath(PC);return;}
    if(bScout&&!Arms->Equipped(Action::Scout))bScout=false;
    if(bScout&&Key(EKeys::Escape)){bScout=false;Cue(Sfx::UiSelect,.19f,.88f);return;}
    if(!Drilling&&Key(EKeys::Four)&&Arms->Equipped(Action::Scout)&&!Busy()){bScout=!bScout;Cue(Sfx::UiSelect,.22f);}
    if(bScout)return;
    if(BurstLeft)
    {
        BurstClock-=Dt;
        if(BurstClock<=0){Fire(0,NAME_None,false,true);--BurstLeft;BurstClock=.11f;}
        return;
    }
    if(bSweeping)
    {
        if(BeamSteps>0){AdvanceBeamPath(Dt);return;}
        SweepLeft-=Dt;
        if(SweepLeft<=0||!Right||!Arms->Equipped(Action::Sweep))
        {
            EndBeam();
        }
        else if(Arms->Cooldown<=0){Fire(0);Arms->Cooldown=.099f;MuzzleTime=.155f;}
        return;
    }
    if(Busy())return;
    if(Arms->Cooldown>0)return;
    if(!Drilling&&Key(EKeys::Six)&&Arms->CanUse(Action::Barrage))
    {
        Cue(Sfx::UiConfirm,.22f);
        Mode=1;
        PlanCursor=FSeismicContact::Observe(*this,*Battle->Rival).Position;
        PlanCursor.Z=Plaza->Ground(PlanCursor);
        Targets.Reset();
        return;
    }
    if(!Drilling&&Key(EKeys::Three)&&Arms->CanUse(Action::Drill))
    {
        Cue(Sfx::UiSelect,.21f);
        bEntry=true;Entry=A.Base+Forward*3036*A.Scale;
        return;
    }
    // No wrist shots from a parked barrel. Switching back first reverses the exchange.
    if(A.Biped.Draw>0&&(Arms->Selected==Action::Pulse||Arms->Selected==Action::Rocket
        ||Key(EKeys::RightMouseButton)))return;
    if(Key(EKeys::RightMouseButton)&&(PC->IsInputKeyDown(EKeys::LeftShift)||PC->IsInputKeyDown(EKeys::RightShift))&&Arms->Spend(Action::Sweep))
    {
        bSweeping=true;SweepLeft=1.96f;
        Arms->Selected=Action::Pulse;
        Cue(Sfx::Laser,.40f);
        Fire(0);Arms->Cooldown=.099f;MuzzleTime=.155f;
        return;
    }
    // Selecting a tool is free. Only a fresh press commits the chosen action.
    const Action Tool=Arms->Selected;
    if(Drilling&&!TunnelWeapon(Tool))return;
    if(Key(EKeys::LeftMouseButton)&&!Arms->CanUse(Tool))Cue(Sfx::UiError,.23f);
    if(Tool==Action::Hammer)return; // HammerInput owns capture, release and payment.
    if(Tool==Action::Charge||Tool==Action::Wall||Tool==Action::ThrowBit)
    {
        if(!Key(EKeys::LeftMouseButton)||!Arms->CanUse(Tool))return;
        FVector Site=FVector::ZeroVector;
        if(Tool==Action::Wall&&!CantonWallSite(*this,*Plaza,E.Base,Site,true))
        {
            Cue(Sfx::UiError,.23f);
            UE_LOG(LogTemp,Display,TEXT("Wall placement blocked site=%s ap=%d spent=%d"),*Site.ToCompactString(),Arms->AP,Arms->bSpent);
            return;
        }
        if(!Arms->Spend(Tool))return;
        if(Tool==Action::Charge){Dash=.76f;Cue(Sfx::Jet,.48f);return;}
        if(Tool==Action::Wall)
        {
                Fittings[1]->SetCollisionEnabled(ECollisionEnabled::NoCollision);
                Barrier=NewObject<UProceduralMeshComponent>(Plaza);
                Barrier->SetCollisionProfileName(TEXT("BlockAllDynamic"));
                Barrier->RegisterComponent();
                WallPos=Site;
                const FVector Side=FRotator(0,A.Yaw,0).RotateVector(FVector(0,1,0));
                TArray<FVector> V;
                TArray<int32> Id;
                TArray<FColor> Colors;
                for(int i=-4;i<=4;i++)
                {
                    int j=V.Num();
                    FVector B=WallPos+Side*(i*1140)-Forward*(i*i*55);
                    for(int k=0;k<2;k++)for(int h=0;h<2;h++)
                    {
                        V.Add(B+Side*(k?560:-560)+FVector(0,0,h?5360-100*FMath::Abs(i):0));
                        Colors.Add(h?FColor(36,113,154):FColor(4,20,29));
                    }
                    Id.Append({j,j+1,j+3,j,j+3,j+2});
                }
                TArray<FVector> Normals;
                Normals.Init(-Forward,V.Num());
                Barrier->CreateMeshSection(0,V,Id,Normals,{},Colors,{},true);
                Barrier->SetMaterial(0,Fittings[1]->GetMaterial(0));
                Barrier->CreateDynamicMaterialInstance(0)->SetScalarParameterValue("Glow",.65f);
                Fittings[1]->SetWorldLocationAndRotation(WallPos+FVector(0,0,2830),Forward.Rotation());
                WallNormal=Forward;
                // The field projector is independent of the handheld arm's HP.
                WallLife=66.f;
                UE_LOG(LogTemp,Display,TEXT("Wall deployed hp=%.0f ap=%d spent=%d"),WallLife,Arms->AP,Arms->bSpent);
                Fittings[1]->SetVisibility(true);
                Cue(Sfx::Shield,.47f);
            }
        else{ThrowV=(AimPoint()-Fittings[0]->GetComponentLocation()).GetSafeNormal()*17500;Cue(Sfx::Throw,.45f);}
        Arms->Selected=Arms->Equipped(Action::Pulse)?Action::Pulse:Arms->Equipped(Action::Rocket)?Action::Rocket:Action::Burst;
        return;
    }
    if(Arms->Selected==Action::Pulse)
    {
        if(Key(EKeys::LeftMouseButton)&&Arms->CanUse(Action::Pulse))DrawBeamPath(PC);
        return;
    }
    const int32 Count=FMath::Min(3,Arms->Bullets);
    if(Left&&Arms->Spend(Arms->Selected))
    {
        if(Arms->Selected==Action::Rocket){Launch(AimPoint(),0,false);Arms->Cooldown=.85f;}
        else if(Arms->Selected==Action::Burst){BurstLeft=Count-1;BurstClock=.11f;Fire(0,NAME_None,false,true);}
        else Fire(0);
    }
}

bool ACantonPilot::HammerInput(ACantonCommander* PC,bool Enabled)
{
    const bool Pending=HammerDrag.IsSet();
    if(!Enabled||Arms->Selected!=EMechAction::Hammer||PC->WasInputKeyJustPressed(EKeys::Escape)
        ||PC->WasInputKeyJustPressed(EKeys::RightMouseButton))
    {
        HammerDrag.Reset();
        return Pending;
    }
    auto& Rig=Frame().Biped;
    bool Boost=false;
    if(!Pending)
    {
        if(!PC->WasInputKeyJustPressed(EKeys::LeftMouseButton)||Busy()||Arms->Cooldown>0)return false;
        Boost=PC->IsInputKeyDown(EKeys::LeftShift)||PC->IsInputKeyDown(EKeys::RightShift);
        if(!Arms->CanUse(EMechAction::Hammer)||Rig.JetTime>0||Frame().Fall>0||(Boost&&Drive->Legs()!=2))
        {
            Cue(Sfx::UiError,.23f);
            return true;
        }
        if(!Boost)HammerDrag=FVector2D::ZeroVector;
    }
    FVector2D Direction(-.83,-.558);
    if(HammerDrag)
    {
        *HammerDrag+=FVector2D(PC->PlayerInput->GetRawKeyValue(EKeys::MouseX),PC->PlayerInput->GetRawKeyValue(EKeys::MouseY));
        if(!PC->WasInputKeyJustReleased(EKeys::LeftMouseButton))
        {
            if(!PC->IsInputKeyDown(EKeys::LeftMouseButton))HammerDrag.Reset();
            return true;
        }
        Direction=FHammerAttack::Resolve(*HammerDrag);
        HammerDrag.Reset();
    }
    if(!Arms->Spend(EMechAction::Hammer))return true;
    Rig.Hammer={Boost?EHammerMove::Intercept:EHammerMove::Sweep,Direction.GetSafeNormal()};
    Swing=Rig.Hammer.Duration();
    bSwingHit=false;
    Drive->Speed=FVector::ZeroVector;
    Cue(Boost?Sfx::Jet:Sfx::Latch,Boost?.48f:.19f,.80f);
    UE_LOG(LogTemp,Display,TEXT("Breaker start boost=%d vector=%.5f,%.5f yaw=%.2f pitch=%.2f ap=%d"),
        Boost,Direction.X,Direction.Y,Yaw,Pitch,Arms->AP);
    return true;
}

bool ACantonPilot::Busy() const
{
    return HammerDrag.IsSet()||Swing>0||Dash>0||BurstLeft>0||bSweeping||!Rockets.IsEmpty()||!ThrowV.IsNearlyZero();
}

void ACantonPilot::HitWall(float DamageAmount)
{
    if(!Barrier)return;
    WallLife=FMath::Max(0.f,WallLife-DamageAmount);
    UE_LOG(LogTemp,Display,TEXT("Wall remaining %.0f damage=%.0f"),WallLife,DamageAmount);
    if(WallLife>0){Cue(Sfx::Shield,.36f,.79f,WallPos);return;}
    Barrier->DestroyComponent();
    Barrier=nullptr;
    Fittings[1]->SetVisibility(false);
    Cue(Sfx::Clash,.48f,.81f,WallPos);
}

bool ACantonPilot::CanMark() const
{
    const FVector Prev=Targets.IsEmpty()?Frame().Base:Targets.Last();
    return Targets.Num()<CantonSalvo::MaxPoints&&FVector::Dist2D(Prev,PlanCursor)>=CantonSalvo::MinStep;
}

void ACantonPilot::PlanSalvo(ACantonCommander* PC,float Dt)
{
    auto Key=[&](FKey K){return DeckKey==K||(!(K==EKeys::LeftMouseButton&&(bDeckCursor||bDeckConsumed))&&PC->WasInputKeyJustPressed(K));};
    if(!bDeckCursor&&DeckKey!=EKeys::LeftMouseButton)
    {
        float DX=0,DY=0;
        PC->GetInputMouseDelta(DX,DY);
        const FVector Movement=FVector(DY,DX,0)*28+PC->MovementAxis()*Dt*5100;
        PlanCursor+=Lens->GetUpVector()*Movement.X+Lens->GetRightVector()*Movement.Y;
    }
    PlanCursor.X=FMath::Clamp(PlanCursor.X,double(CantonArena::West),double(CantonArena::East));
    PlanCursor.Y=FMath::Clamp(PlanCursor.Y,double(CantonArena::North),double(CantonArena::South));
    PlanCursor.Z=Plaza->Ground(PlanCursor);
    if(Key(EKeys::Escape)||Key(EKeys::Six)){Targets.Reset();Mode=0;Cue(Sfx::UiSelect,.19f,.88f);return;}
    if(Key(EKeys::RightMouseButton)||Key(EKeys::BackSpace))
    {
        if(!Targets.IsEmpty()){Targets.Pop();Cue(Sfx::UiSelect,.17f,.86f);}
        else Cue(Sfx::UiError,.18f);
        return;
    }
    if(Key(EKeys::LeftMouseButton)&&CanMark())
    {
        Targets.Add(PlanCursor);Cue(Sfx::UiSelect,.22f,.96f+.05f*Targets.Num());
        UE_LOG(LogTemp,Display,TEXT("Barrage mark count=%d cursor=%d location=%s length=%.1f"),Targets.Num(),
            int(DeckKey==EKeys::LeftMouseButton),*PlanCursor.ToCompactString(),CantonSalvo::Length(Frame().Base,Targets));
    }
    else if(Key(EKeys::LeftMouseButton))Cue(Sfx::UiError,.21f);
    if(Key(EKeys::SpaceBar)&&CantonSalvo::Valid(CantonSalvo::Length(Frame().Base,Targets))&&Arms->Spend(EMechAction::Barrage))
    {
        Cue(Sfx::UiConfirm,.25f);
        NextVolley();
        Mode=0;Arms->Cooldown=1.75f;
    }
    else if(Key(EKeys::SpaceBar))Cue(Sfx::UiError,.21f);
}

void ACantonPilot::Kinetics(float Dt)
{
    auto& A=Frame();auto& E=Battle->Rival->Frame();
    CutDelay-=Dt;
    const FVector Forward=FRotator(0,A.Yaw,0).Vector();
    if(A.Momentum.Size()>1&&(!Drilling||Drilling==2))
    {
        FVector Next=Drive->ConstrainWall(A.Base,A.Base+A.Momentum*Dt);
        A.Base=Next;
        A.Momentum*=FMath::Exp(-3.7*Dt);
    }
    if(E.Momentum.Size()>1)
    {
        E.Base=Drive->ConstrainWall(E.Base,E.Base+E.Momentum*Dt);
        E.Momentum*=FMath::Exp(-1.9f*Dt);
    }
    // Horizontal bounds limit excavation, never travel on the street.
    // Apply this after movement and impulses so neither can phase through
    // the vertical rock wall once the chassis has descended into a cut.
    for(FCombatFrame* Rig : {&A,&E})
    {
        FVector& Site=Rig->Base;
        if(Site.Z>=Plaza->Grade(Site)-500.)continue;
        const double HalfStance=1100.*Rig->Scale;
        Site.X=FMath::Clamp(Site.X,CantonArena::West+HalfStance,CantonArena::East-HalfStance);
        Site.Y=FMath::Clamp(Site.Y,CantonArena::North+HalfStance,CantonArena::South-HalfStance);
    }
    const float FallSpeed=DownSpeed,OtherFallSpeed=Battle->Rival->DownSpeed;
    if(!Drilling||!Arms->Equipped(EMechAction::Drill))SettleFeet(Dt);else DownSpeed=0;
    if(!Drilling&&FallSpeed>1350&&!DownSpeed)Cue(Sfx::Land,.42f,1.f,A.Base);
    if(!Battle->Rival->bBoring||!Battle->Rival->Arms->Equipped(EMechAction::Drill))Battle->Rival->SettleFeet(Dt);
    else Battle->Rival->DownSpeed=0;
    if(!Battle->Rival->bBoring&&OtherFallSpeed>1350&&!Battle->Rival->DownSpeed)Cue(Sfx::Land,.31f,.95f,E.Base);
    if(Dash>0)
    {
        Dash=FMath::Max(0.f,Dash-Dt);
        A.Lean=-13;
        if(FVector::Dist(A.Base+Forward*2120,E.Base)<2900&&!Plaza->SoilBlocks(A.Base+FVector(0,0,3750),E.Base+FVector(0,0,3750)))
        {
            Push(A.Base+Forward*2350+FVector(0,0,3750),Forward,37);
            Dash=0;
        }
        if(!Dash){Drive->Speed=FVector::ZeroVector;A.Lean=0;}
    }
    // An early release commits the attack, but the hit clock waits for the grip.
    if(Swing>0&&A.Biped.Draw>=1.f)
    {
        float SwingDelta=Dt;
#if !UE_BUILD_SHIPPING
        // Reproduce the long frame seen immediately after the Breaker capture.
        if(FParse::Param(FCommandLine::Get(),TEXT("HammerHitch"))&&
            A.Biped.Strike>=.46f&&A.Biped.Strike<.57f)
        {
            SwingDelta=FMath::Max(SwingDelta,.36547f);
            UE_LOG(LogTemp,Display,TEXT("Hammer hitch phase=%.4f dt=%.5f"),A.Biped.Strike,SwingDelta);
        }
#endif
        auto& Rig=A.Biped;
        const float Duration=Rig.Hammer.Duration();
        const float Start=1.f-Swing/Duration;
        const float Finish=FMath::Min(1.f,Start+SwingDelta/Duration);
        // Subdivide the moving grip and the body together, including hit-stop hitches.
        for(float Phase=Start;Phase<Finish;)
        {
            const float Next=FMath::Min(Phase+1.f/(90.f*Duration),Finish);
            if(Rig.Hammer.Powered())
            {
                const float Time=Duration*(FMath::Clamp(Next,.17f,.77f)-FMath::Clamp(Phase,.17f,.77f));
                if(Time>0)
                {
                    Drive->Move(FVector::ZeroVector,A.Yaw,A.AimPitch,Time,false,true,false,E.Base);
                    Drive->Speed=FVector::ZeroVector;
                    A.Movement=0;
                }
            }
            if(!bSwingHit&&Next>=.39f&&Next<.75f&&Next<Finish&&!A.Parts.FindChecked("ForeR").Detached&&A.Hull()>0)
            {
                Rig.Strike=Next;
                A.Pose(0);
                PlaceHammer(false);
            }
            Phase=Next;
        }
        Swing=FMath::Max(0.f,Swing-SwingDelta);
        if(!Swing)Arms->Cooldown=.18f;
    }
    FCollisionQueryParams Q(SCENE_QUERY_STAT(Weapons),true);
    Q.bReturnFaceIndex=true;
    Q.AddIgnoredActor(this);
    for(int i=Rockets.Num()-1;i>=0;i--)
    {
        auto& R=Rockets[i];
        if(R.T<=0&&R.T+Dt>0&&!R.Shell)
        {
            Cue(R.Planned?Sfx::RocketB:Sfx::Rocket,R.Planned?.27f:.43f,.96f+.04f*R.Slot,R.Start);
            Puff(R.Start,FVector::UpVector,610,.32f,true);
            if(R.Planned||!Arms->Build.Slot[0])A.Biped.Salvo=1.f;
            else A.Recoil=.38f;
        }
        FHitResult Hit;
        FCollisionQueryParams FlightQuery(SCENE_QUERY_STAT(Flight),true,R.Shooter?Battle->Rival.Get():this);
        FlightQuery.bReturnFaceIndex=true;
        const bool Block=R.Advance(Dt,Hit,
            [&](FVector From,FVector To,FHitResult& Contact)
            {
                return Plaza->TraceWeapon(Contact,From,To,FlightQuery);
            },
            [&](FVector At,FVector Axis){RocketWake(At,Axis,R.Planned);});
        if(R.T<=0&&!Block)continue;
        const bool InFlight=!Block&&R.T<R.Duration;
        TrackProjectile(R,InFlight);
        if(!InFlight)
        {
            const FVector At=R.Last;
            if(R.Shell)
            {
                UE_LOG(LogTemp,Display,TEXT("Cannon flight shooter=%d seconds=%.3f hit=%d"),R.Shooter,R.T,Block);
                if(Block){ReportContact(R.Shooter,At,Hit,true);ResolveShot(R.Shooter,true,false,Hit);}
            }
            else
            {
                if(R.Planned)UE_LOG(LogTemp,Display,TEXT("Salvo impact lane=%d"),R.Slot);
                if(Block&&Barrier&&Hit.GetComponent()==Barrier)HitWall(R.Planned?13:32);
                else if(R.Planned&&R.Slot!=1)
                {
                    BlastFX(At,680,Block?&Hit:nullptr,-1);
                    Plaza->StrikeSurface(At,680,Hit.TraceEnd-Hit.TraceStart,680);
                    Cue(Sfx::Explode,.24f,1.13f,At);
                }
                else
                {
                    if(!R.Planned)
                    {
                        LastRocketTarget=At;
                        UE_LOG(LogTemp,Display,TEXT("Direct contact location=%s hit=%d component=%s"),*At.ToString(),int(Block),*GetNameSafe(Hit.GetComponent()));
                    }
                    const bool Direct=!R.Planned&&Block&&Hit.GetActor()==Battle->Rival&&Hit.GetComponent()&&!Hit.GetComponent()->ComponentTags.IsEmpty();
                    Blast(At,R.Planned?2300:2200,R.Planned?.77f:.79f,Direct?1:-1,Direct?Hit.GetComponent()->ComponentTags[0]:NAME_None,Block?&Hit:nullptr);
                }
            }
            Rockets.RemoveAtSwap(i);
        }
    }
    if(!Mode&&!Targets.IsEmpty()&&Rockets.IsEmpty()&&!Battle->bEnded)NextVolley();
    if(!ThrowV.IsNearlyZero())
    {
        auto* Drill=Fittings[0].Get();
        FVector Pos=Drill->GetComponentLocation(),Next=Pos+ThrowV*Dt;
        Spin+=Dt*720;
        Drill->SetWorldLocationAndRotation(Next,ThrowV.Rotation()+FRotator(0,0,Spin));
        FHitResult Hit;
        if(Plaza->TraceWeapon(Hit,Pos,Next+ThrowV.GetSafeNormal()*(DrillAssembly.LengthCm()*A.Scale),Q)||FVector::Dist(Next,A.Base)>50000)
        {
            if(Hit.bBlockingHit)
            {
                const bool Direct=Hit.GetActor()==Battle->Rival&&Hit.GetComponent()&&!Hit.GetComponent()->ComponentTags.IsEmpty();
                Blast(Hit.ImpactPoint,2400,1.36f,Direct?1:-1,Direct?Hit.GetComponent()->ComponentTags[0]:NAME_None,&Hit);
            }
            ThrowV=FVector::ZeroVector;
        }
    }
}

void ACantonPilot::HammerContact(const FTransform& Head)
{
    const FTransform From=LastHead;
    LastHead=Head;
    const float Phase=Frame().Biped.Strike;
    if(bSwingHit||Phase<.415f||Phase>.73f)return;
    FCollisionQueryParams Query(SCENE_QUERY_STAT(Breaker),true);
    Query.bReturnFaceIndex=true;
    Query.AddIgnoredActor(this);
    FHitResult Best;
    for(float X:{-1180.f,0.f,1180.f})
    for(float Z:{4480.f,5120.f})
    {
        const FVector Local(X,0,Z);
        FHitResult Hit;
        if(GetWorld()->SweepSingleByChannel(Hit,From.TransformPosition(Local),Head.TransformPosition(Local),
            FQuat::Identity,ECC_Visibility,FCollisionShape::MakeSphere(625*Frame().Scale),Query)
            &&(!Best.bBlockingHit||Hit.Time<Best.Time))Best=Hit;
    }
    if(!Best.bBlockingHit)return;
    bSwingHit=true;
    FVector At=Best.ImpactPoint;
    const auto Surface=CantonPlumes::Surface(Best);
    const bool Metal=Surface==ECantonImpact::Steel||Best.GetComponent()==Barrier;
    if(!Metal)UCantonCollapseFX::Projectile(*Plaza,At,Best.ImpactNormal,Best.TraceEnd-Best.TraceStart,1050.,Surface);
    const bool Target=Best.GetActor()&&Best.GetActor()==Battle->Rival&&Best.GetComponent()&&!Best.GetComponent()->ComponentTags.IsEmpty();
    if(Target)
    {
        Damage(1,Best.GetComponent()->ComponentTags[0],At,Arms->Build.Slot[4]==0?39:32,490);
        const FVector Carry=(Best.TraceEnd-Best.TraceStart).GetSafeNormal2D();
        Battle->Rival->Frame().Momentum=((Battle->Rival->Frame().Base-Frame().Base).GetSafeNormal2D()+Carry*.7).GetSafeNormal2D()*1410;
        Battle->Rival->Frame().Twist=-11.f;
    }
    else if(Best.GetComponent()==Barrier)HitWall(19);
    else
    {
        Plaza->StrikeSurface(At,1670,Best.TraceEnd-Best.TraceStart,At.Z<175?1210.f:0.f,286);
    }
    Debris(At,Best.ImpactNormal,1050,Metal);
    Freeze=.068f;Shock=1.15f;
    Cue(Sfx::Hammer,.54f,1.f,At);
    if(Target)Cue(Sfx::Clash,.25f,.88f,At);
    UE_LOG(LogTemp,Display,TEXT("Canton hammer %s at %s"),*GetNameSafe(Best.GetActor()),*At.ToCompactString());
}
