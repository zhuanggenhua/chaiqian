#pragma once
#include "CoreMinimal.h"
struct FCantonBlocks;
using FVisitCantonZone=TFunctionRef<void(FVector2D,FVector2D,FVector2D,FVector2D,double)>;
void VisitCantonBlocks(const FCantonBlocks& Blocks,FVisitCantonZone Visit);
