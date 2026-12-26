#include "CantonBattle.h"
#include "SeismicContact.h"
#include "CantonArena.h"
#include "Engine/World.h"
#include "Engine/StaticMeshActor.h"
#include "Components/StaticMeshComponent.h"
#include "EngineUtils.h"
#include "Camera/CameraComponent.h"
#include "ProceduralMeshComponent.h"

ACantonBattleMode::ACantonBattleMode()
{
    DefaultPawnClass=ACantonPilot::StaticClass();
    PlayerControllerClass=ACantonCommander::StaticClass();
    GameStateClass=ACantonState::StaticClass();
    HUDClass=ACantonHUD::StaticClass();
}

void ACantonBattleMode::StartPlay()
{
    Super::StartPlay();
    auto* Match=GetGameState<ACantonState>();
    auto* PC=Cast<ACantonCommander>(GetWorld()->GetFirstPlayerController());
    auto* Pilot=PC?PC->GetPawn<ACantonPilot>():nullptr;
    if(!Pilot){UE_LOG(LogTemp,Error,TEXT("Canton missing player pawn"));return;}
    Match->Pilot=Pilot;
    Match->Plaza=GetWorld()->SpawnActor<ACantonPlaza>();
    Match->Rival=GetWorld()->SpawnActor<AMechPawn>();
    auto* AI=GetWorld()->SpawnActor<ACantonTactician>();
    if(!Match->Plaza||!Match->Rival||!AI||!Pilot->BindRig("Pilot",Match->Plaza)||!Match->Rival->BindRig("Rival",Match->Plaza))
    {
        UE_LOG(LogTemp,Error,TEXT("Canton incomplete battle actors or ZH01 rig"));return;
    }
    Match->Rival->Arms->Build.Preset(0);
    AI->Possess(Match->Rival);
    if(Match->Rival->GetController()!=AI){UE_LOG(LogTemp,Error,TEXT("Canton possession failed"));return;}
#if !UE_BUILD_SHIPPING
    if(FParse::Param(FCommandLine::Get(),TEXT("TerrainTrial")))
    {
        auto Stamp=[this](FVector At,float Radius,bool Tunnel,float Height)
        {
            auto* B=GetWorld()->SpawnActor<ACantonTerrainBrush>(At,FRotator::ZeroRotator);
            B->Radius=Radius;
            B->Elevation=Height;
            B->bTunnel=Tunnel;
        };
        Stamp({-4800,9600,0},1600,false,800);
        Stamp({-4800,4800,0},1200,true,0);
        Stamp({-4800,0,-3000},1000,true,0);
    }
#endif
    Match->Plaza->ConfigureCity();
    Pilot->InitializeBattle(Match);
    UE_LOG(LogTemp,Display,TEXT("Canton controllers %s => %s / %s => %s terrain=%s"),
        *PC->GetName(),*Pilot->GetName(),*AI->GetName(),*Match->Rival->GetName(),*Match->Plaza->GetName());
}

void ACantonBattleMode::Pass()
{
    auto& S=*GetGameState<ACantonState>();
    if(S.bEnded||S.bEnemyTurn)return;
    auto& P=*S.Pilot;
    S.bEnemyTurn=true;
    P.Cue(ECantonSfx::Turn,.29f,.83f);
    P.EndBeam();
    P.Mode=0;
    P.Targets.Reset();
    P.Drive->Speed=FVector::ZeroVector;
    P.Frame().Movement=0;
    CastChecked<ACantonTactician>(S.Rival->GetController())->Plan();
    P.Arms->LastMount=NAME_None;
}

void ACantonBattleMode::Resume()
{
    auto& S=*GetGameState<ACantonState>();
    if(S.bEnded||!S.bEnemyTurn)return;
    S.bEnemyTurn=false;
    ++S.Turn;
    S.Pilot->Cue(ECantonSfx::Turn,.33f,1.09f);
    S.Rival->Frame().Movement=0;
    S.Pilot->Arms->BeginTurn();
    const auto& Inventory=*S.Pilot->Arms;
    UE_LOG(LogTemp,Display,TEXT("Canton player turn %d underground=%d ap=%d bullets=%d rockets=%d"),
        S.Turn,S.Pilot->Drilling==2,Inventory.AP,Inventory.Bullets,Inventory.Missiles);
}

void ACantonBattleMode::CheckVictory()
{
    auto& S=*GetGameState<ACantonState>();
    S.bEnded=S.Pilot->Frame().Hull()<=0||S.Rival->Frame().Hull()<=0;
    if(S.bEnded)
    {
        S.bEnemyTurn=false;
        S.Pilot->EndBeam();
        S.Pilot->bHelp=false;
    }
}

void ACantonCommander::PlayerTick(float Dt)
{
    Super::PlayerTick(Dt);
    if(auto* Pilot=GetPawn<ACantonPilot>())Pilot->Command(this,Dt);
}

FVector ACantonCommander::MovementAxis() const
{
    return FVector(double(IsInputKeyDown(EKeys::W))-IsInputKeyDown(EKeys::S),
                   double(IsInputKeyDown(EKeys::D))-IsInputKeyDown(EKeys::A),0);
}

// The web opponent evaluates seven headings and the full stride, then commits to one shot.
void ACantonTactician::Plan()
{
    auto& S=*GetWorld()->GetGameState<ACantonState>();
    auto& E=*GetPawn<AMechPawn>();
    auto& P=*S.Pilot;
    const auto& F=E.Frame();
    static const FName Priority[]={"Body","ForeR","Body","CalfL","Skull","Body","Gun","ForeL"};
    Focus=Priority[(S.Turn-1)%UE_ARRAY_COUNT(Priority)];
    if(Focus=="CalfL"&&P.Frame().Health(Focus)<=0)Focus="CalfR";
    if(Focus!="Body"&&P.Frame().Health(P.Arms->LastMount)>0)Focus=P.Arms->LastMount;
    if(P.Frame().Health(Focus)<=0||P.Frame().Parts.FindChecked(Focus).Mesh->bHiddenInGame)Focus="Body";
    bHeavy=F.Health("Gun")>0&&F.Health("MountR")>0;
    Start=Goal=F.Base;
    Time=0;
    const int Count=E.Drive->Legs();
    const FVector Delta=P.Frame().Base-Start;
    bPursue=P.Drilling==2||E.bBoring;
    if(bPursue)
    {
        using Action=EMechAction;
        E.Arms->BeginTurn();
        DigClock=0;
        const bool Dive=P.Drilling==2;
        const bool Able=E.Arms->Equipped(Action::Drill);
        // A crippled drill or insufficient range leaves a surface gunner.
        // Fire at the roof of the detected sector, not through the ground.
        const bool StandOff=Dive&&!E.bBoring&&bHeavy&&E.Arms->CanUse(Action::Gun)&&
            FSeismicContact::Observe(E,P).Buried&&(!Able||Delta.Size()>13900.+5700.);
        const bool Enter=Dive&&!StandOff&&!E.bBoring&&Able&&E.Arms->Spend(Action::Drill);
        if(Enter){E.bBoring=true;P.Cue(ECantonSfx::Dive,.29f,.9f,F.Base);}
        if(E.bBoring&&Able)
        {
            // Leave room to turn, and excavate along the actual swept route.
            // A new shaft costs the same two action points as the player's.
            const double Reach=Enter?13900.:E.Drive->RangeLeft;
            FVector Travel=Delta.GetSafeNormal2D()*(Delta.Size2D()-5700.);
            if(Delta.Size2D()<1)Travel=FRotator(0,F.Yaw,0).Vector()*-5700.;
            Travel.Z=(Dive?P.Frame().Base.Z:0.)-Start.Z;
            Goal=Start+Travel.GetClampedToMaxSize(Reach);
            if(CantonArena::Margin(Goal)<0)
            {
                Goal.X=Start.X;
                Goal.Y=Start.Y;
            }
            if(!Dive&&-Start.Z<=Reach)
            {
                // Survey a landing ring before leaving the shaft. Do not
                // excavate a second hole underneath the landing position.
                double Best=-MAX_dbl;
                for(int I=0;I<24;++I)
                {
                    FVector Candidate=Start+FRotator(0,F.Yaw+I*15.,0).Vector()*5200.;
                    if(CantonArena::Margin(Candidate)<1100)continue;
                    const double Gap=FVector::Dist2D(Candidate,P.Frame().Base);
                    Candidate.Z=S.Plaza->Ground(Candidate);
                    if(Candidate.Z<-1000||Gap<3600||Candidate.Size2D()<4600)continue;
                    const double Score=Candidate.Z-FMath::Abs(Gap-6600.);
                    if(Score>Best){Goal=Candidate;Best=Score;}
                }
                if(Best==-MAX_dbl)Goal.Z=Start.Z;
            }
        }
        bHeavy=!Enter&&bHeavy&&E.Arms->CanUse(Action::Gun);
        UE_LOG(LogTemp,Display,TEXT("Canton AI pursue underground=%d drill=%d enter=%d start=%s goal=%s"),
            Dive,Able,Enter,*Start.ToCompactString(),*Goal.ToCompactString());
        return;
    }
    const double Length=FMath::Clamp(Delta.Size2D()-3700.,0.,Count==2?1040.:Count?375.:0.);
    const FVector Center=P.Frame().Parts.FindChecked(Focus).Mesh->Bounds.Origin;
    FCollisionQueryParams Q(SCENE_QUERY_STAT(CantonSight),true,&E);
    double Best=1.e9;
    for(double Angle:{0.,.62,-.62,1.13,-1.13,1.48,-1.48})
    {
        if(!Count||Length<=0)break;
        const FVector Offset=Delta.GetSafeNormal2D().RotateAngleAxis(FMath::RadiansToDegrees(Angle),FVector::UpVector)*Length;
        const FVector Next=Start+Offset;
        if(CantonArena::Margin(Next)<0)continue;
        bool Safe=true;
        for(int j=1;j<=12;++j)
        {
            const FVector Sample=Start+Offset*(j/12.);
            if(S.Plaza->Ground(Sample)<-2300||Sample.Size2D()<5150){Safe=false;break;}
        }
        if(!Safe)continue;
        FHitResult Hit;
        const bool Blocked=S.Plaza->TraceWeapon(Hit,E.Arms->Port(bHeavy)+Offset,Center,Q)&&Hit.GetActor()!=&P;
        const double Score=FMath::Abs(Angle)+(Blocked?2.:0.);
        if(Score<Best){Best=Score;Goal=Next;}
        if(Score==0)break;
    }
    UE_LOG(LogTemp,Display,TEXT("Canton AI plan focus=%s heavy=%d stride=%.1f"),*Focus.ToString(),bHeavy, FVector::Dist2D(Goal,Start));
}

void ACantonTactician::Tick(float Dt)
{
    Super::Tick(Dt);
    auto* S=GetWorld()->GetGameState<ACantonState>();
    auto* Unit=GetPawn<AMechPawn>();
    if(!S||!Unit||!S->bEnemyTurn||S->bEnded||S->Pilot->Freeze>0)return;
    auto& F=Unit->Frame();
    if(F.Fall>0){Start=Goal=F.Base;return;}
    auto& P=*S->Pilot;
    if(Time<0)
    {
        if(!P.Busy())GetWorld()->GetAuthGameMode<ACantonBattleMode>()->Resume();
        return;
    }
    Time+=Dt;
    const bool Surface=bPursue&&Unit->bBoring&&!P.Drilling&&Goal.Z>=-1000.;
    auto Route=[&](float T)
    {
        if(!Surface)return (Goal-Start)*FMath::SmoothStep(0.f,.68f,T);
        const double Jump=FMath::SmoothStep(.35f,.68f,T);
        return FVector((Goal.X-Start.X)*Jump,(Goal.Y-Start.Y)*Jump,
            (Goal.Z-Start.Z)*FMath::SmoothStep(0.f,.46f,T)+FMath::Sin(Jump*UE_PI)*880.);
    };
    const FVector Step=Route(Time)-Route(Time-Dt);
    if(bPursue&&Unit->bBoring&&Unit->Arms->Equipped(EMechAction::Drill))
    {
        const FVector From=F.Base;
        F.Base+=Step;
        DigClock+=Dt;
        if((!Surface||Time<.38f)&&(DigClock>=.08f||(Time-Dt<.68f&&Time>=.68f)))
        {
            DigClock=0;
            const FVector Offset(0,0,3800);
            const int Samples=FMath::Max(1,FMath::CeilToInt(Step.Size()/1750.));
            for(int j=1;j<=Samples;++j)
                S->Plaza->Excavate(FMath::Lerp(From,F.Base,double(j)/Samples)+Offset,3960);
        }
    }
    else F.Base=Unit->Drive->ConstrainWall(F.Base,F.Base+Step);
    F.Stride+=Step.Size2D()/490;
    F.Movement=FMath::FInterpTo(F.Movement,Step.IsNearlyZero()?0.f:.85f,Dt,9);
    F.Walk=FRotator(0,F.Yaw,0).UnrotateVector((Goal-Start).GetSafeNormal2D());
    const FVector Center=P.Frame().Parts.FindChecked(Focus).Mesh->Bounds.Origin;
    F.Yaw=FMath::FixedTurn(F.Yaw,(Center-F.Base).Rotation().Yaw,76*Dt);
    F.AimPitch=FMath::FInterpTo(F.AimPitch,float((Center-Unit->Arms->Port(bHeavy)).Rotation().Pitch),Dt,8);
    if(Time<.95f)return;
    if(bPursue)
    {
        if(Surface)
        {
            Unit->bBoring=false;
            P.Cue(ECantonSfx::Earth,.34f,.94f,F.Base);
            UE_LOG(LogTemp,Display,TEXT("Canton AI emerged z=%.1f floor=%.1f"),F.Base.Z,S->Plaza->Ground(F.Base));
        }
        const auto Action=bHeavy?EMechAction::Gun:EMechAction::Pulse;
        // Fire through the usual muzzle/first-hit path. The intervening rock
        // takes the hit if the chase has not broken into the player's tunnel.
        if(Unit->Arms->Spend(Action))
        {
            P.Fire(1,Focus,bHeavy);
            UE_LOG(LogTemp,Display,TEXT("Canton AI tunnel fire depth=%.1f heavy=%d"),F.Base.Z,bHeavy);
        }
    }
    else if(bHeavy||(F.Health("Rifle")>0&&F.Health("ForeR")>0))P.Fire(1,Focus,bHeavy);
    if(P.Busy())Time=-1;
    else GetWorld()->GetAuthGameMode<ACantonBattleMode>()->Resume();
}
