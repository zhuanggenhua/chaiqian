#pragma once
#include "CoreMinimal.h"
#include "GameFramework/GameModeBase.h"
#include "GameFramework/Pawn.h"
#include "GameFramework/HUD.h"
#include "GameFramework/GameStateBase.h"
#include "GameFramework/PlayerController.h"
#include "AIController.h"
#include "Presentation/Resonance.h"
#include "BipedRig.h"
#include "DrillAssembly.h"
#include "HammerCarrier.h"
#include "SupportHand.h"
#include "CantonBattle.generated.h"

class UCameraComponent;
class AStaticMeshActor;
class APointLight;
class USoundWave;
class UNiagaraSystem;
class UMaterialInterface;
class UTexture2D;
class UStaticMeshComponent;
class UProceduralMeshComponent;
class UMaterialInstanceDynamic;
enum class EMechAction : uint8;
struct FLoadout
{
    int32 Slot[6]={};
    int32 Mass=0, Draw=0, Limit=0, Supply=0, Error=0, Move=0, HP=100;
    void Recalculate();
    void Preset(int32 Id);
    int32 Title(int32 Row) const;
    int32 PartHP(int32 Row) const;
    bool Supports(EMechAction Action) const;
    static int32 Options(int32 Row) {return Row==2||Row==4?3:2;}
};
struct FFacadePatch
{
    TWeakObjectPtr<UProceduralMeshComponent> Mesh;
    TArray<int32> Faces;
};
struct FCitySurface
{
    struct FMember
    {
        int32 First=0, Count=0;
        FVector Center=FVector::ZeroVector;
        int32 Anchor=INDEX_NONE;
        int32 PatchId=INDEX_NONE; // Assigned once, stable while the base compresses.
        bool Severed=false;
    };
    TArray<FMember> Members;
    TArray<int32> MemberOf;
    TWeakObjectPtr<AStaticMeshActor> Original;
    TWeakObjectPtr<UProceduralMeshComponent> Replacement;
    TArray<FVector> Positions;
    TArray<int32> Triangles;
    FBox Bounds=FBox(ForceInit);
    TMap<int32,FFacadePatch> Patches;
    int32 Index=0;
};
struct FStoreyFragment
{
    TWeakObjectPtr<UProceduralMeshComponent> Body,Shadow;
    FVector Pivot=FVector::ZeroVector;
    double MassFraction=0;
};
struct FStoreyBody
{
    // Index buffer endpoints per intact member, grouped by material.
    TArray<TArray<int32>> MemberEnds;
    TArray<int32> SurfaceKinds;
    TWeakObjectPtr<UProceduralMeshComponent> Body;
    TWeakObjectPtr<UProceduralMeshComponent> Shadow;
    FBox Bounds=FBox(ForceInit);
    FVector PreviousVelocity=FVector::ZeroVector, PreviousOmega=FVector::ZeroVector;
    TArray<FStoreyFragment> Fragments;
    FVector ContactNormal=FVector::ZeroVector;
    FVector ImpactPoint=FVector::ZeroVector;
    double ClosingSpeed=0.; // Relative normal speed before the impact, cm/s.
    TSharedPtr<struct FCantonBasePress> Press;
    float SplitStarted=0;
    bool GroundImpact=false;
    bool Impacted=false;
    FVector ContactLocal=FVector::ZeroVector;
};
struct FDetachedBand
{
    TWeakObjectPtr<UProceduralMeshComponent> Surface;
    FVector Pivot, Axis, Drift;
    float Delay=0,Bottom=0,Speed=0,Age=0;
};
enum class ECantonPlume : uint8 { Dust, Fire, Soot, Exhaust, Ejecta };
struct FPlume
{
    FVector Position,Drift;
    float Time=0,Life=0,Radius=0;
    ECantonPlume Kind=ECantonPlume::Dust;
    float Roll=0,Spin=0,Aspect=1;
    FVector Axis=FVector::UpVector;
};
struct FCantonBlastLight
{
    float Age=1.f,Peak=0;
};
struct FFlight
{
    FVector Start,Via,Goal,Last;
    float T=0,Duration=0;
    int32 Slot=0;
    bool Planned=false;
    FVector Apex=FVector::ZeroVector;
    bool Shell=false;
    int32 Shooter=0;
    FVector SideVelocity=FVector::ZeroVector;
    double WakeDistance=0;
    FVector Position(double Seconds) const;
    bool Advance(float Dt,FHitResult& Hit,
        TFunctionRef<bool(FVector,FVector,FHitResult&)> Trace,
        TFunctionRef<void(FVector,FVector)> Exhaust);
#if !UE_BUILD_SHIPPING
    static void VerifyPath();
#endif
};
struct FArcParticle
{
    FVector Start,Velocity;
    float Age=0, Life=0;
    bool Tracer=false;
};

struct FFramePiece
{
    TWeakObjectPtr<UStaticMeshComponent> Mesh;
    FVector Offset;
    bool Detached=false;
    float Kick = 0;
    int MarkCursor = 0;
};
struct FCombatFrame
{
    TMap<FName,FFramePiece> Parts;
    FVector Base = FVector::ZeroVector;
    float Yaw = 0;
    struct FSection { float HP=100,Max=100; };
    TMap<FName,FSection> Sections;
    static FName Section(FName Joint);
    float Hull() const {return Sections.FindChecked("Body").HP;}
    float Stride = 0;
    float Movement = 0;
    float Recoil = 0;
    FBipedRig Biped;
    float Cannon=0, Lean=0, Fall=0, DigAngle=0, Scale=1, AimPitch=0, Twist=0;
    float ArmYaw=0, ArmLift=0;
    FVector Momentum=FVector::ZeroVector, Walk=FVector::ForwardVector;
    FVector Feet[2]={},LiftFrom=FVector::ZeroVector;
    float FootYaw[2]={},ToeStart=0,StepClock=0,Sink=0,Bank=0;
    int32 FreeFoot=-1;
    bool bAnchored=false;
    void Pose(float Dt);
    float Health(FName Joint) const;
};

class AMechPawn;
struct FCantonFallingRock
{
    TWeakObjectPtr<UProceduralMeshComponent> Mesh;
    FVector Origin;
    float Radius;
    float Age=0;
    int32 ReleaseCut;
};

UCLASS()
class ACantonPlaza : public AActor
{
    GENERATED_BODY()
public:
    ACantonPlaza();
    virtual void Tick(float Dt) override;
    void ReadBrushes();
    void ConfigureCity();
    void Excavate(FVector At,float Radius);
    void StrikeSurface(FVector Contact,float ImpulseRadius,FVector Incoming,float DigRadius,float Lift=0.f);
    void ExcavateRaw(FVector At,float Radius);
    void RaiseRim(FVector At,float Height,float Radius);
    void ResolveSupport(FVector At,float Radius,int32 Previous,bool Strike);
    void CheckStreetSupport(FVector At,float Radius);
    void HitStreet(FVector At,float Radius);
    void StreetReport() const;
    bool StreetForegroundBlocked(const FVector& Eye,const FVector& Look) const;
    uint32 StreetFacadeMask(const FVector& Eye,TConstArrayView<FVector> Ends) const;
    bool SoilBlocks(FVector From,FVector To) const;
    bool TraceWeapon(FHitResult& Hit,FVector From,FVector To,FCollisionQueryParams& Query);
    void BuildBedrock();
    void DisturbMagma(int32 Victim,const FVector& Point,float Radius);
    int32 FallingRockCount() const {return FallingRocks.Num();}
    DECLARE_MULTICAST_DELEGATE_FourParams(FRockHit,AMechPawn*,FName,FVector,float);
    FRockHit OnRockHit;
    FVector TunnelEye(const FVector& Pivot,const FVector& Desired) const;
    float Ground(FVector At) const;
    float Grade(const FVector& V) const;
    float GradeBefore(const FVector& V,TConstArrayView<FVector4> Mounds) const;
    float FloorBelow(FVector At) const;
    bool HasFooting(FVector At) const;
    // Mechanical contact breaks only the swept volume. Explosive loading
    // also imparts a pressure impulse to nearby rooted and loose fixtures.
    enum class ELoad : uint8 { Impact, Chassis };
    void PrepareServiceHit(FVector Goal,float Radius);
    bool Fracture(FVector At,float Radius,ELoad Load=ELoad::Impact);
#if !UE_BUILD_SHIPPING
    TConstArrayView<FVector4> CutsSince(int32 First) const {return MakeArrayView(Voids).RightChop(First);}
#endif
    bool Ready() const {return bConfigured;}
    int32 CutCount() const {return Voids.Num();}
    float TowerDrop=0, TowerStress=0;
    void Skyline(FVector& Eye,FVector& Look,float& Fov) const;
    TArray<FCitySurface> City;
    int32 LiveServiceBodies() const;
    void VisitMapCells(TFunctionRef<void(FVector2D Center,FVector2D Half,float Damage)> Visit) const;
    DECLARE_MULTICAST_DELEGATE_ThreeParams(FBreach,FVector,float,bool);
    DECLARE_MULTICAST_DELEGATE_OneParam(FImpact,FVector);
    DECLARE_MULTICAST_DELEGATE_TwoParams(FStructuralSound,FVector,float);
    DECLARE_MULTICAST_DELEGATE_ThreeParams(FShardSound,FVector,float,bool);
    FStructuralSound OnStructureStress, OnStructureTear, OnPavementBreak;
    FShardSound OnShardHit;
    FBreach OnBreach;
    FImpact OnDebrisHit, OnRubbleImpact, OnGlassBreak;
    FSimpleMulticastDelegate OnCollapse;
private:
    UPROPERTY() TObjectPtr<UMaterialInterface> Rock;
    UPROPERTY() TObjectPtr<UMaterialInterface> Pavement;
    UPROPERTY() TObjectPtr<UProceduralMeshComponent> Magma;
    TArray<TWeakObjectPtr<class UPrimitiveComponent>> LandscapeFields;
    friend class ACantonHUD;
    TArray<FVector4> Voids;
    TArray<FVector4> Sculpt;
    TSharedPtr<struct FCantonStreetFurniture> StreetFurniture;
    void SetupStreetFurniture();
    void StepStreetFurniture(float Dt);
    TArray<TSharedPtr<struct FCantonServiceBuilding>> ServiceBuildings;
    TSharedPtr<struct FCantonBlocks> Blocks;
    UPROPERTY() TArray<TObjectPtr<UMaterialInterface>> ServiceFinishes;
    bool BuildServiceBuildings();
    bool CutSurfaces(FVector At,float Radius,bool PavementOnly);
    int32 BreakServiceBuildings(FVector At,float Radius);
    void CheckFootings();
    TMap<FIntVector,TWeakObjectPtr<UProceduralMeshComponent>> Tiles;
    bool bConfigured=false;
    int32 QueuedCutCount=0;
    TArray<FIntVector> PendingTerrain;
    TSharedPtr<struct FCantonMeshJob,ESPMode::ThreadSafe> ActiveMeshJob;
    void PublishTile(const struct FCantonTile& Data);
    void FlushTerrain();
    TArray<FCantonFallingRock> FallingRocks;
    void FallRocks(float Dt);
    void UpdatePatch(FCitySurface& Surface,int Id);
    int32 CutTower(FVector At,float Radius);
    uint32 LostSupports[24]={};
    float Hinge=0;
    int32 ReleaseLayer=0;
    TArray<FDetachedBand> FallingBands;
    TMap<int32,FStoreyBody> Storeys;
    TArray<int32> PendingImpacts;
    TMap<int32,TWeakObjectPtr<class UPhysicsConstraintComponent>> StoreyLinks;
    void SplitStorey(int32 Index);
    void PublishFragments(int32 Index);
    void SolveSupports();
    void ActivateStoreys();
    UFUNCTION()
    void HandleStoreyHit(UPrimitiveComponent* Body,AActor* Other,UPrimitiveComponent* OtherComp,FVector Impulse,const FHitResult& Hit);
    void ReleaseTower();
    FVector FailureAxis=FVector::ZeroVector;
    FVector Bearing=FVector::ZeroVector;
    bool HasBearing=false;
    float CookWait=0;
    int32 Crown=INDEX_NONE;
    double CrownHeight=0, CrownDrop=0;
    UPROPERTY() TObjectPtr<class UPhysicalMaterial> WreckMaterial;
    void TrackCollapse();
    void SettleTower(float Dt);
};

UCLASS(meta=(DisplayName="Canton Terrain Brush"))
class ACantonTerrainBrush : public AActor
{
    GENERATED_BODY()
public:
    ACantonTerrainBrush();
    virtual void OnConstruction(const FTransform& Transform) override;
    UPROPERTY(VisibleAnywhere, Category="Terrain")
    TObjectPtr<class USphereComponent> BoundsGuide;
    UPROPERTY(EditAnywhere, Category="Terrain", meta=(ClampMin="300", ClampMax="6000", Units="cm"))
    float Radius=1600;
    UPROPERTY(EditAnywhere, Category="Terrain")
    bool bTunnel=false;
    UPROPERTY(EditAnywhere, Category="Terrain", meta=(EditCondition="!bTunnel", ClampMin="-2400", ClampMax="2400", Units="cm"))
    float Elevation=-520;
    UPROPERTY(EditAnywhere, Category="Terrain")
    bool bEnabled=true;
    UFUNCTION(CallInEditor,Category="Terrain")
    void PreviewTerrain();
};

class ACantonPilot;

UCLASS()
class UMechArmor : public UActorComponent
{
    GENERATED_BODY()
public:
    FCombatFrame Frame;
    void Configure(const FLoadout& Build);
    void Strike(FName Joint,float Amount,bool Thermal=false);
};

UCLASS()
class UMechDrive : public UActorComponent
{
    GENERATED_BODY()
public:
    FVector Speed=FVector::ZeroVector;
    // UE distances are centimetres. Each phase owns its opening allowance.
    float RangeLeft=0;
    void ResetRange();
    void ApplyLegDamage();
    void GrantBoreRange();
    void ExhaustRange() { RangeLeft=0; }
    float RangeBudget() const { return Budget; }
    float RangeFraction() const { return Budget>0?FMath::Clamp(RangeLeft/Budget,0.f,1.f):0.f; }
    int32 Legs() const;
    void Move(FVector Stick,float Yaw,float Pitch,float Dt,bool Underground,bool Boost,bool Light,const FVector& Opponent);
    FVector ConstrainWall(FVector From,FVector To) const;
    void Support(float Dt,bool Suspended);
    DECLARE_MULTICAST_DELEGATE_TwoParams(FLanding,FVector,bool);
    FLanding OnStep;
private:
    float SupportedRange(int32 LegCount) const;
    float Budget=0;
};

enum class EMechAction : uint8
{
    Pulse, Rocket, Gun, Burst, Barrage, Sweep, Hammer, Charge, Wall, Drill, ThrowBit, Scout
};

inline bool TunnelWeapon(EMechAction Action)
{
    using A=EMechAction;
    return Action==A::Pulse||Action==A::Rocket||Action==A::Gun||Action==A::Burst||Action==A::Sweep;
}

UCLASS()
class UMechArmament : public UActorComponent
{
    GENERATED_BODY()
public:
    FLoadout Build;
    int32 AP=3,Energy=3;
    int32 Shells=3,Missiles=4,Salvos=2,Bullets=18;
    EMechAction Selected=EMechAction::Pulse;
    EMechAction LastAction=EMechAction::Pulse;
    float Cooldown=0;
    bool bSpent=false;
    FName LastMount=NAME_None;
    static int32 Cost(EMechAction Action);
    int32 Reserve(EMechAction Action) const;
    bool Equipped(EMechAction Action) const;
    bool CanUse(EMechAction Action) const;
    bool Spend(EMechAction Action);
    void BeginTurn();
    bool TraceShot(bool Heavy,FVector Aim,FVector& Muzzle,FHitResult& Hit);
    FVector Port(bool Heavy) const;
    void BuildRotary();
    void AimRotary(FVector Target,float Dt,bool Fire=false);
    UPROPERTY() TObjectPtr<UProceduralMeshComponent> Receiver;
    UPROPERTY() TObjectPtr<UProceduralMeshComponent> Rotor;
    float RotorAngle=0,Slide=0;
    int32 RoundsFired=0;
    FVector BarrelTip() const;
};

UCLASS()
class AMechPawn : public APawn
{
    GENERATED_BODY()
public:
    AMechPawn();
    UPROPERTY(VisibleAnywhere) TObjectPtr<UMechArmor> Armor;
    UPROPERTY(VisibleAnywhere) TObjectPtr<UMechDrive> Drive;
    UPROPERTY(VisibleAnywhere) TObjectPtr<UMechArmament> Arms;
    UPROPERTY() TObjectPtr<ACantonPlaza> Plaza;
    FCombatFrame& Frame() const {return Armor->Frame;}
    bool BindRig(FName Team,ACantonPlaza* Scene);
    void Animate(float Dt,bool Suspended);
    void SettleFeet(float Dt);
    bool bBoring=false;
    float DownSpeed=0;
    // Only current posed contact causes damage. The visual heat stays on
    // the struck plate when the pilot withdraws or the joint separates.
    struct FImmersion
    {
        FName Joint;
        FVector Point=FVector::ZeroVector;
        float Depth=0,Seconds=0,PreviousSeconds=0;
    };
    TMap<FName,FImmersion> Immersions;
    struct FPlateHeat
    {
        FVector LocalSite=FVector::ZeroVector;
        float Temperature=0,Oxidation=0,Radius=0;
    };
    TMap<FName,FPlateHeat> PlateHeat;
    UPROPERTY() TObjectPtr<class UPointLightComponent> MagmaLight;
    void UpdatePlateHeat(float Dt,int32 Victim);
    float SteamDelay=0;
};

UCLASS()
class ACantonState : public AGameStateBase
{
    GENERATED_BODY()
public:
    UPROPERTY() TObjectPtr<ACantonPilot> Pilot;
    UPROPERTY() TObjectPtr<AMechPawn> Rival;
    UPROPERTY() TObjectPtr<ACantonPlaza> Plaza;
    int32 Turn=1;
    bool bEnemyTurn=false,bEnded=false;
    int32 MagmaVictim=INDEX_NONE;
};

UCLASS()
class ACantonCommander : public APlayerController
{
    GENERATED_BODY()
public:
    FVector MovementAxis() const;
    virtual void PlayerTick(float Dt) override;
};

UCLASS()
class ACantonTactician : public AAIController
{
    GENERATED_BODY()
public:
    virtual void Tick(float Dt) override;
    void Plan();
private:
    FVector Start,Goal;
    FName Focus;
    float Time=0;
    bool bHeavy=false;
    bool bPursue=false;
    float DigClock=0;
};

UCLASS()
class ACantonBattleMode : public AGameModeBase
{
    GENERATED_BODY()
public:
    ACantonBattleMode();
    virtual void StartPlay() override;
    void Pass();
    void Resume();
    void CheckVictory();
};

UCLASS()
class ACantonPilot : public AMechPawn
{
    GENERATED_BODY()
public:
    ACantonPilot();
    void InitializeBattle(ACantonState* Match);
    void Command(ACantonCommander* PC,float Dt);
private:
    friend class UMechDrive;
    friend class ACantonHUD;
    friend class ACantonBattleMode;
    friend class ACantonTactician;
    UPROPERTY() TObjectPtr<ACantonState> Battle;
    void OnBreach(FVector At,float Radius,bool Tower);
    void OnDebrisHit(FVector At);
    void OnRubbleImpact(FVector At);
    void OnGlassBreak(FVector At);
    void OnStructureStress(FVector At,float Strength);
    void OnStructureTear(FVector At,float Strength);
    void OnPavementBreak(FVector At,float Strength);
    void OnShardHit(FVector At,float Strength,bool Metal);
    void OnCollapse();
    void OnFootstep(FVector At,bool Right,bool Local);
    UPROPERTY() TObjectPtr<UCameraComponent> Lens;
    UPROPERTY() TObjectPtr<APointLight> Flash;
    UPROPERTY() TObjectPtr<class USpotLightComponent> ContactLight;
    UPROPERTY() TArray<TObjectPtr<UStaticMeshComponent>> Streaks;
    using Sfx=ECantonSfx;
    UPROPERTY() TArray<TObjectPtr<USoundWave>> Audio;
    FCantonChannel Channels[int32(Sfx::Count)];
    void QueueBreakSound(Sfx Family,FVector At,float Strength);
    void FlushBreakSounds();
    FRandomStream BreakAudioRandom{834829};
    TArray<FCantonVoice> Voices;
    bool bAudioTrace=false, bAudioDevice=false;
    void SetupAudio();
    virtual void EndPlay(const EEndPlayReason::Type Reason) override;
    void StopAudio();
    void UpdateAudio();
    void Loop(Sfx Key,float Gain,float Fade=.30f);
    UAudioComponent* StartVoice(Sfx Key,float Volume,float Rate,TOptional<FVector> At,float Fade=0,Sfx Group=Sfx::Count);
    void Release(Sfx Key,float Fade);
    TArray<FArcParticle> Arcs;
    float ContactAge=0, Shock=0, StepTravel=0, Elapsed=0;
    uint8 Footfall[2][2]={};
    bool bMuted=false, bReduced=false;
    void SetupPresentation();
    void WorldFeedback(float Dt);
    void ReportShot(int32 Who,const FVector& Start,const FVector& End,const FHitResult& Hit);
    void Scar(FFramePiece& Part,const FVector& Point,float Radius);
    void Cue(Sfx Key,float Volume,float Rate=1,TOptional<FVector> At={});
    UPROPERTY() TArray<TObjectPtr<UProceduralMeshComponent>> Fittings;
    FDrillAssembly DrillAssembly, RivalDrill;
    FHammerCarrier Carrier;
    FSupportHand LeftGauntlet;
    float DrillFold=0;
    float SupportLock=0;
    void PlaceHammer(bool Interior);
    UPROPERTY() TObjectPtr<class USkeletalMeshComponent> WhiteSource;
    UPROPERTY() TObjectPtr<class UPoseableMeshComponent> WhiteSkin;
    void BindWhite();
    UPROPERTY() TMap<FName,TObjectPtr<class UAnimSequence>> WhiteMotion;
    TArray<float> BoreWidth;
    float WhiteTime=0;
    float SampleWhite();
    void DressWhite(const FLoadout& Kit,bool Interior);
    float RecordedWeight=0;
    FTransform LivePalm,LiveTool;
    bool ReturnedFromRush=false;
    UPROPERTY() TObjectPtr<UProceduralMeshComponent> RivalBit;
    void PrepareMotion(float Dt);
    UPROPERTY() TArray<TObjectPtr<UStaticMeshComponent>> Smoke;
    UPROPERTY() TArray<TObjectPtr<UProceduralMeshComponent>> Projectiles;
    UPROPERTY() TArray<TObjectPtr<class UPointLightComponent>> BlastLights;
    TArray<FCantonBlastLight> BlastPulses;
    int32 BlastCursor=0,BlastLightCursor=0;
    void SetupProjectiles();
    void TrackProjectile(const FFlight& Flight,bool InFlight);
    void SetPlume(int32 Slot,const FPlume& Plume,FLinearColor Color,float Density);
    void BlastFX(FVector At,float Radius,const FHitResult* Hit,int32 Direct);
    UPROPERTY() TArray<TObjectPtr<APointLight>> WorkLights;
    UPROPERTY() TObjectPtr<UMaterialInterface> ArcSurface;
    UPROPERTY() TObjectPtr<UMaterialInterface> RainSurface;
    UPROPERTY() TObjectPtr<UProceduralMeshComponent> Barrier;
    UPROPERTY() TObjectPtr<UStaticMeshComponent> Beam;
    UPROPERTY() TObjectPtr<UStaticMeshComponent> BeamSource;
    UPROPERTY() TObjectPtr<UStaticMeshComponent> BeamImpact;
    UPROPERTY() TObjectPtr<UNiagaraSystem> MetalSpray;
    FVector PulseEnd=FVector::ZeroVector, PulseNormal=FVector::ZeroVector;
    float PulseAge=0, SprayClock=0;
    void SetupLance();
    void TickLance(float Dt);
    void DrawLance(FVector Start,FVector End,FVector Normal,float Gain,bool Sweep);
    void DrawCut(FVector Start,FVector Goal,float Dt);
    void ChargeLance(FVector At,float Amount);
    void MetalBurst(FVector At,FVector N);
    TArray<FPlume> Plumes;
    TArray<FVector> Targets;
    TArray<FFlight> Rockets;
    void NextVolley();
    void ResolveShot(int32 Who,bool Heavy,bool Burst,const FHitResult& Hit);
    void ReportContact(int32 Who,const FVector& End,const FHitResult& Hit,bool Heavy);
    int32 WakeCursor=0;
    int32 Row=2, PresetIndex=0, Cursor=0, SparkCursor=0, Mode=0, Drilling=0;
    bool bZoom=false;
    float ShieldGuard=0;
    UPROPERTY() TObjectPtr<UProceduralMeshComponent> ShieldHinge;
    TOptional<FVector2D> ZoomTravel, HammerDrag;
    bool HammerInput(ACantonCommander* PC,bool Enabled);
    float Optic=0;
    float Orbit=32, MuzzleTime=0, ToolTime=0;
    float Freeze=0, Dash=0, Spin=0, CutDelay=0, Swing=0;
    float WallLife=0, BayZoom=1;
    bool bBay=true, bSweeping=false, bArmed=false, bSwingHit=false;
    bool bHelp=false;
    bool bDrawingBeam=false;
    FVector BeamFrom=FVector::ZeroVector, BeamTo=FVector::ZeroVector;
    FVector BeamPlaneNormal=FVector::ForwardVector;
    int32 BeamSteps=0, NextBeamStep=0;
    TSet<FName> BeamHits;
    TOptional<FVector> BeamCut;
    static bool IsSweepGesture(double Dot);
    void DrawBeamPath(ACantonCommander* PC);
    void AdvanceBeamPath(float Dt);
    void EndBeam();
    bool MuzzleBlocked(AMechPawn* Shooter,FName Support,FVector End,FHitResult& Obstacle,bool bReport=true) const;
    FVector RocketPort(FName& Support,int32 Index=0,bool Planned=false) const;
    int32 PreviewChoice=INDEX_NONE;
    bool bInspect=false, bBayDragging=false;
    UPROPERTY() TObjectPtr<UProceduralMeshComponent> Gantry;
    FVector2D BayGrab=FVector2D::ZeroVector;
    FLoadout DisplayBuild() const;
    void SetAssemblyView(const FLoadout& Kit);
    void AlignKits(const FLoadout& Kit);
    bool bPickExit=false,bScout=false,bEntry=false;
    FVector Entry=FVector::ZeroVector;
    bool ValidEntry() const;
    int32 BurstLeft=0;
    float BurstClock=0,SweepLeft=0;
    FVector PlanCursor=FVector::ZeroVector;
    FVector WallNormal=FVector::ZeroVector;
    void HitWall(float DamageAmount);
    void PlanSalvo(ACantonCommander* PC,float Dt);
    bool CanMark() const;
    bool Busy() const;
    FVector ExitPoint=FVector::ZeroVector;
    FVector GroundAnchor=FVector::ZeroVector, WallPos=FVector::ZeroVector, ThrowV=FVector::ZeroVector;
    struct FShoulderTrack
    {
        FVector Previous=FVector::ZeroVector;
        float ScrapeDelay=0;
        bool Active=false;
    };
    FShoulderTrack Shoulders[2][2],Paths[2];
    bool Touching[2][2]={};
    void ShoulderContacts(float Dt);
    int32 ContactCount=0;
    float LastContactSpeed=0;
    void SetPilotInputMode(APlayerController* PC,bool Cursor);
    static bool TrialActive();
    void Trial(APlayerController* Controller,float Dt);
    float TestClock=0;
#if !UE_BUILD_SHIPPING
    int32 AvenueCutBegin=INDEX_NONE;
    void BipedTrial(APlayerController* PC,float Old);
    void BipedCamera();
    void FractureTrial(APlayerController* PC,float Old);
    void CaveInTrial(APlayerController* PC,float Old);
    void ThermalTrial(APlayerController* PC,float Old,bool Shaft);
    bool bFractureCamera=false;
    bool bCheckedSweep=false;
#endif

    void Workshop();
    void BayInput(APlayerController* PC,float Dt);
    void Assemble();
    static constexpr int HammerIndex=19, CabinIndex=20, KitCount=21;
    FTransform LastHead=FTransform::Identity;
    float CabSway=0, CabPitch=0;
    void HammerContact(const FTransform& Head);
    void AlignKits();
    void Deploy(APlayerController* PC);
    void Debris(FVector At,FVector Normal,float Radius,bool Metal);
    void RocketWake(FVector At,FVector Axis,bool Planned);
    void Puff(FVector At,FVector Direction,float Radius,float Life,bool Hot=false);
    void Act(ACantonCommander* PC,float Dt);
    void Kinetics(float Dt);
    void CheckMagma(float Dt);
    void RockContact(AMechPawn* Unit,FName Joint,FVector Point,float Speed);
    void Push(FVector Point,FVector Direction,float Amount);
    void Blast(FVector At,float Radius,float Power=0,int32 Direct=-1,FName Joint=NAME_None,const FHitResult* Hit=nullptr);
    void Launch(FVector Aim,int Index,bool Planned);
    FVector AimPoint(FHitResult* OutHit=nullptr) const;
    FVector SightRay() const;
    float SightHeight(float Height) const;
    // Optical views only. Both preserve the helm's aim and the running simulation.
    enum class EObserver : uint8 { Helm, Skyline, Impact };
    EObserver Observer=EObserver::Helm;
    TOptional<FVector> LastRocketTarget;
    float SightLift=0.f;
    FKey DeckKey;
    bool bDeckCursor=false,bDeckConsumed=false;
    void PollDeck(ACantonCommander* PC);
    float HullLoss=0,LossTime=0;
    void Damage(int32 Victim,FName Joint,FVector Point,float Amount,float Radius,bool Thermal=false);
    float Yaw = 0, Pitch = -7, HitPulse = 0;
    bool bReady = false, bCockpit = false;
    void Camera();
    void Fire(int32 Who,FName Focus=NAME_None,bool HeavyAI=false,bool Burst=false);
};

UCLASS()
class ACantonHUD : public AHUD
{
    GENERATED_BODY()
public:
    virtual void BeginPlay() override;
    virtual void DrawHUD() override;
private:
    UPROPERTY() TObjectPtr<UTexture2D> TerrainChart;
    UPROPERTY() TObjectPtr<UTexture2D> Glyphs;
    UPROPERTY() TObjectPtr<UTexture2D> Commands;
    UPROPERTY() TObjectPtr<UTexture2D> Assembly;
    void Icon(int Id,float X,float Y,float Size,FLinearColor Tint);
    void Thumbnail(int Id,float X,float Y,float Size);
    void Telemetry(ACantonPilot* P,float W,float H,float S);
    UPROPERTY() TMap<FName,TObjectPtr<UTexture2D>> Silhouette;
    UPROPERTY() TObjectPtr<UTexture2D> Words;
    void Word(int Id,float X,float Y,float H,FLinearColor Tint);
    void Garage(ACantonPilot* P,float W,float H,float S);
    void Debrief(ACantonPilot* P,float W,float H,float S);
    void DrawTacticalMap(ACantonPilot* P,float W,float H,float S);
    void Instruments(ACantonPilot* P,float W,float H,float S);
    void Label(const FString& Text,float X,float Y,float Height,FLinearColor Tint,float Align=0);
    void Arc(float X,float Y,float Radius,float A,float B,FLinearColor Color,float Width);
    void Plate(float X,float Y,float W,float H,float Cut,FLinearColor Fill,FLinearColor Edge);
};
