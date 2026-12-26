#pragma once

#include "CoreMinimal.h"
#include "Components/ActorComponent.h"
#include "CollapseFX.generated.h"

class UMaterialInstanceDynamic;
class UProceduralMeshComponent;
class UStaticMeshComponent;
class UNiagaraSystem;
class UPointLightComponent;

// Surface struck by the moving structure. Impulse in kg cm/s and both
// position and pre-contact world velocity in Unreal centimetre units.
enum class ECantonImpact : uint8 { Steel, Ground, Concrete, Glass, Water };

UCLASS(Transient)
class UCantonCollapseFX final : public UActorComponent
{
    GENERATED_BODY()

public:
    UCantonCollapseFX();
    static UCantonCollapseFX* Prepare(AActor& Owner);
    static void SetReduced(AActor& Owner,bool Reduced);
    static void Impact(AActor& Owner,FVector Point,FVector Normal,FVector IncomingVelocity,
                       double NormalImpulse,ECantonImpact Surface);
    // The member has actually broken. Size is the full extent in member space.
    static void Spall(AActor& Owner,const FTransform& Pose,FVector Size,FVector Impact,FVector Velocity,
                      ECantonImpact Surface);
    static ECantonImpact Projectile(AActor& Owner,FVector Point,FVector Normal,FVector Incoming,
                                    double Radius,ECantonImpact Surface);
    virtual void TickComponent(float DeltaTime,ELevelTick TickType,FActorComponentTickFunction* TickFunction) override;
    void Report() const;
    virtual void EndPlay(const EEndPlayReason::Type Reason) override;

private:
    enum class EShard : uint8 { Hot, Iron, Masonry, Glass, Spray, Count };
    struct FCloud
    {
        FVector Origin=FVector::ZeroVector,Flow=FVector::ZeroVector,Face=FVector::UpVector;
        double Start=0, Life=0, Width=0, Height=0, Lift=0, Roll=0, Fade=0;
    };
    struct FShard
    {
        FVector Origin=FVector::ZeroVector,Velocity=FVector::ZeroVector,Axis=FVector::UpVector;
        FQuat Facing=FQuat::Identity;
        FVector Size=FVector::ZeroVector;
        FVector LastSample=FVector::ZeroVector;
        double Start=0, Life=0, Spin=0, FlightStart=0;
        uint8 Bounces=0;
    };
    struct FStream
    {
        TArray<FShard> Parts;
        TArray<FVector> Points,Normals;
        int Next=0;
    };
    struct FContact
    {
        FVector Center;
        double Time;
        ECantonImpact Surface;
    };
    UPROPERTY(Transient) TArray<TObjectPtr<UStaticMeshComponent>> Sheets;
    UPROPERTY(Transient) TArray<TObjectPtr<UMaterialInstanceDynamic>> DustMats;
    UPROPERTY(Transient) TArray<TObjectPtr<UProceduralMeshComponent>> Draw;
    UPROPERTY(Transient) TObjectPtr<UPointLightComponent> ContactLight;
    UPROPERTY(Transient) TObjectPtr<UNiagaraSystem> SprayFX;
    UPROPERTY(Transient) TObjectPtr<UNiagaraSystem> MasonryFX;

    FStream Streams[static_cast<int>(EShard::Count)];
    TArray<FCloud> Clouds;
    TArray<FContact> Recent,FreshCuts;
    double Now=0, LightTime=0, LightPower=0;
    int CloudCursor=0, EventId=0, SkidCursor=0;
    int PowderBursts=0, ShardContacts=0, MineralCuts=0, WindowCuts=0;
    double NextPowder=0, NextSkid=0;
    bool bReduced=false, bReady=false;
    void InitPools();
    void Emit(FVector Point,FVector Normal,FVector Velocity,double Impulse,ECantonImpact Surface,
              double ChargeRadius=0.);
    bool UpdateClouds(const FVector& Eye,const FVector& Forward,double Aperture);
    void SkidDust(const FHitResult& Hit,const FVector& Tangent,double Speed);
    bool UpdateShards(const FVector& Eye,double Aperture);
};
