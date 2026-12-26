#pragma once

#include "CoreMinimal.h"
#include "Components/ActorComponent.h"
#include "Physics/Experimental/ChaosEventType.h"
#include "CantonBreakField.generated.h"

class UGeometryCollectionComponent;
class UGeometryCollection;
class UPrimitiveComponent;

// The source surface and its collision have a single owner. These are the
// discrete members removed by a hit, never the supported or released bays.
enum class ECantonMember : uint8 { Pier, DeckSmall, DeckLarge, Diagrid, Hoop, Count };

namespace CantonFracture
{
    // Preserve the steel allowance during a simultaneous tower/avenue hit.
    // Concrete shares a larger near-camera pool across both deck sizes.
    inline constexpr int32 NearSteel=12;
    inline constexpr int32 NearConcrete=24;
    struct FServiceContact
    {
        FVector Point,Normal,Relative;
        FName Struck,Surface;
        TWeakObjectPtr<UPrimitiveComponent> Receiver;
        double Impulse=0.;
    };
    struct FPlateCounts
    {
        int32 Requested=0,Physical=0,Proxy=0,Active=0,Reused=0,Retired=0;
        static constexpr int32 Slots=24;
    };
    struct FShape
    {
        const TCHAR* Name;
        FVector Size;
        float MassKg;
        bool bSteel;
    };
    inline const FShape Shapes[]={
        { TEXT("GC_Pier"),       {69,69,326},   2000,false },
        { TEXT("GC_DeckSmall"),  {398,273,34},  7000,false },
        { TEXT("GC_DeckLarge"),  {648,523,34},  7000,false },
        { TEXT("GC_Diagrid"),    {58,58,1200},  3300,true  },
        { TEXT("GC_Hoop"),       {90,90,800},   4800,true  }
    };
    static_assert(UE_ARRAY_COUNT(Shapes)==int(ECantonMember::Count));
    inline FString Path(const TCHAR* Name)
    {
        return FString::Printf(TEXT("/Game/Canton/Fracture/%s"),Name);
    }
}

UCLASS()
class UCantonBreakField final : public UActorComponent
{
    GENERATED_BODY()

public:
    UCantonBreakField();
    UFUNCTION(BlueprintCallable, Category="Canton|Editor")
    static bool BakeCollections();
    static UCantonBreakField* Prepare(AActor& Owner);
    DECLARE_MULTICAST_DELEGATE_OneParam(FServiceStep,float);
    FServiceStep AfterSolve,ResolveLoads,Settle;
    // Retain an independent contact per (moving body, receiving component).
    TConstArrayView<CantonFracture::FServiceContact> Bearing(UPrimitiveComponent* Body) const;
    struct FLoad
    {
        CantonFracture::FServiceContact Hit;
        double Closing;
    };
    TArray<FLoad> Loads;
    void WatchService(UPrimitiveComponent* Body);
    const CantonFracture::FServiceContact* Contact(UPrimitiveComponent* Body) const;
    static void Release(AActor& Owner, ECantonMember Kind, const FTransform& World,
                        FVector Impact, FVector InheritedVelocity=FVector::ZeroVector,
                        FVector Spin=FVector::ZeroVector,bool Crush=false);
    static void Report(AActor& Owner, bool bTower);
    // Signed difference of the pre-impact paving and the excavation at this hit.
    static void EjectPaving(AActor& Owner,FVector At,double Radius,FVector Incoming,int Seed,
                            TConstArrayView<FVector4> OldCuts,TConstArrayView<FVector4> NewCuts,
                            TConstArrayView<FVector4> OldMounds);
    static void WakeDebris(AActor& Owner,FVector Impact,float Radius);
    static void ReleaseCladding(AActor& Owner,const FTransform& Pose,FVector Size,int32 Finish,
                                FVector Impact,FVector Velocity,FVector Spin,bool Crush=false);
    static CantonFracture::FPlateCounts ReleasePlate(AActor& Owner,const FTransform& Pose,FVector Size,
                                                     FVector Velocity,FVector Spin);

private:
    UPROPERTY(Transient)
    TArray<TObjectPtr<UGeometryCollection>> Rest;
    TSharedPtr<struct FCantonRubble> Rubble;
    struct FPiece
    {
        TWeakObjectPtr<UGeometryCollectionComponent> Body;
        TArray<FTransform> Before;
        TArray<FTransform> Sample;
        double SampleTime=0.,Still=0.;
        FVector Impact, Velocity, Spin;
        double Age=0;
        int32 Root=INDEX_NONE;
        int32 Events=0;
        ECantonMember Kind=ECantonMember::Pier;
        bool bApplied=false;
        bool bProven=false;
    };
    struct FStats { int32 Requested=0, Applied=0, Events=0, Proven=0, Proxy=0, Retired=0; };
    FStats Stats[2];
    TArray<FPiece> Pieces;
    TMap<TWeakObjectPtr<UPrimitiveComponent>,CantonFracture::FServiceContact> Contacts;
    TMap<TWeakObjectPtr<UPrimitiveComponent>,TArray<CantonFracture::FServiceContact>> Bearings;
    int32 PeakConcrete=0,PeakSteel=0;
    void Retire(int32 Index);

    UFUNCTION()
    void ServiceHit(UPrimitiveComponent* Body,AActor* Other,UPrimitiveComponent* OtherComp,FVector Impulse,const FHitResult& Hit);

    UFUNCTION()
    void OnBreak(const FChaosBreakEvent& Event);

    virtual void TickComponent(float DeltaTime, ELevelTick TickType,
                               FActorComponentTickFunction* TickFunction) override;
};
