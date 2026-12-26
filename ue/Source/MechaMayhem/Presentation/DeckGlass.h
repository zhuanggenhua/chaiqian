#pragma once
#include "CoreMinimal.h"

class UCanvas;
class FCanvas;

// CSS-compatible plane projection. The same matrix takes the drawing to the
// screen and the pointer back into the control's undeformed hit rectangle.
namespace CantonGlass
{
    struct FPlaneMap
    {
        FMatrix Matrix=FMatrix::Identity;
        FPlaneMap()=default;
        FPlaneMap(float CenterX,float CenterY,float Perspective,float Yaw,float Skew,
            float Pitch=0,float ShiftX=0,float ShiftY=0);
        FVector2D Local(float X,float Y)const;
        FVector2D Screen(float X,float Y)const;
    };

    struct FScope
    {
        FScope(UCanvas* Canvas,const FPlaneMap& Transform);
        ~FScope();
        FScope(const FScope&)=delete;
        FScope& operator=(const FScope&)=delete;
    private:
        FCanvas* Target;
    };

    FLinearColor SRGB(uint32 Color,float Alpha=1.f);
    void Panel(UCanvas* Canvas,float X,float Y,float Width,float Height,float Scale,float Corner=9.f);
    void Console(UCanvas* Canvas,float X,float Y,float Width,float Height,float Scale,
        float Side,float Lift,float Sway,float Pitch,float Depth);
    void Gradient(UCanvas* Canvas,float X,float Y,float Width,float Height,FLinearColor Start,FLinearColor End,float Degrees=90.f);
    void Bevel(UCanvas* Canvas,float X,float Y,float Width,float Height,float Corner,FLinearColor Fill,FLinearColor Edge,float Stroke);
    void Triangle(UCanvas* Canvas,FVector2D A,FVector2D B,FVector2D C,FLinearColor Color);
    void Stroke(UCanvas* Canvas,FVector2D A,FVector2D B,float Width,FLinearColor Color);
}
