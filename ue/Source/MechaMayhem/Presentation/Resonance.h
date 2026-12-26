#pragma once
#include "CoreMinimal.h"

class UAudioComponent;

enum class ECantonSfx : uint8
{
#define CANTON_SFX(Name, Id, Loop, Interval, Limit) Name,
#include "Resonance.inl"
#undef CANTON_SFX
    Count
};

struct FCantonVoice
{
    TWeakObjectPtr<UAudioComponent> Source;
    ECantonSfx Family;
};

struct FCantonChannel
{
    TWeakObjectPtr<UAudioComponent> Current;
    float Next=0, Gain=0;
    // A burst of hits in one simulation frame gets one dominant source.
    FVector HitAt=FVector::ZeroVector;
    float Strength=0, Priority=0;
    int32 Hits=0, LastTake=INDEX_NONE;
};
