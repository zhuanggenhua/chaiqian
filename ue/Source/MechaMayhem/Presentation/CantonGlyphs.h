#pragma once
#include "Engine/Engine.h"
#include "Engine/Canvas.h"
#include "GameFramework/HUD.h"

namespace CantonHUDArt
{
    // Short dynamic captions use the packaged engine font and its CJK fallback.
    void Caption(UCanvas* Canvas,const FString& Text,float X,float Y,float H,FLinearColor Color,float Align=0);
    // The module key matches FLoadout::Title and the existing T_Bay atlas.
    void Module(AHUD& HUD,int Id,float X,float Y,float Size,FLinearColor Tint);
}
