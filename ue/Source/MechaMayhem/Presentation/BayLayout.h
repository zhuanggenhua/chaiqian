#pragma once
#include "../CantonBattle.h"

// All pointer targets use the same physical viewport coordinates as AHUD.
namespace CantonBay
{
    struct FRect
    {
        float X,Y,W,H;
        bool Contains(float U,float V) const {return U>=X&&U<X+W&&V>=Y&&V<Y+H;}
    };
    struct FLayout
    {
        float W,H,S;
        FRect Slot(int I) const {return {48*S,(108+I*41+(I>=3?29:0))*S,370*S,39*S};}
        FRect Choice(int I) const {return {48*S,(430+I*94)*S,370*S,91*S};}
        FRect Preset(int I) const {return {(48+I*254)*S,H-108*S,246*S,84*S};}
        FRect Launch() const {return {W-306*S,H-106*S,258*S,80*S};}
        FRect Inspect() const {return {W*.513f,H-157*S,78*S,37*S};}
    };

    struct FDialogLayout
    {
        float W,H,S;
        FRect Close()const{return {W*.5f+300*S,H*.5f-317*S,146*S,43*S};}
        FRect Return()const{return {W*.5f-257*S,H*.5f+60*S,225*S,60*S};}
        FRect Replay()const{return {W*.5f+10*S,H*.5f+60*S,247*S,60*S};}
    };

    inline constexpr int Weight[][3]={{8,6},{11,8},{17,9,10},{4,2},{31,22,14},{17,10}};
    inline constexpr int Power[][3]={{28,11},{12,5},{22,13,20},{13,6},{0,0,0},{7,15}};
    inline constexpr int Integrity[][3]={{40,46},{40,65},{46,42,52},{38,48},{100,86,72},{60,44}};
    inline const TCHAR* Series(int Frame) {return Frame==0?TEXT("ZH-01"):Frame==1?TEXT("MV-02"):TEXT("LV-03");}
    inline int SlotFor(FName Joint)
    {
        const FName Section=FCombatFrame::Section(Joint);
        if(Section=="ArmR")return 0;
        if(Section=="ArmL")return 1;
        if(Section=="Cannon")return 2;
        if(Section=="Head")return 3;
        if(Section=="Body")return 4;
        return 5;
    }
    // The city and the battle origin remain untouched during inspection.
    inline const FVector StageOffset(0,0,106000);
    UProceduralMeshComponent* BuildStage(AActor* Owner,const FTransform& Placement,UMaterialInterface* Finish,UMaterialInterface* Light);
}
