#pragma once
#include "CoreMinimal.h"

struct FCombatFrame;

enum class EHammerMove : uint8 { Sweep, Intercept };

struct FHammerAttack
{
    EHammerMove Move=EHammerMove::Sweep;
    FVector2D Direction=FVector2D(-1,0);
    bool Powered() const { return Move==EHammerMove::Intercept; }
    float Duration() const { return Powered()?1.76f:1.36f; }
    // One phase drives the loaded leg, chest, elbow, wrist and collision samples.
    struct FArc
    {
        float Base,Chest,Arm,Head,Load,Drive,Side,Slope;
        FArc(const FHammerAttack& Attack,float Phase);
        FQuat Grip(double Height) const;
    };
    static FVector2D Resolve(FVector2D Travel)
    {
        return Travel.SizeSquared()>=25.?Travel.GetSafeNormal():FVector2D(-1,0);
    }
};

// One articulation per chassis. Bind locations belong to the equipped meshes.
// World locomotion belongs to the drive, not to the animation.
struct FBipedRig
{
    struct FLimb
    {
        FName Upper, Fore, Tool, Thigh, Shin, Foot, Rail, Payload;
        FVector Humerus, Femur, Tibia;
        double ThighLength=0, ShinLength=0;
    };
    FLimb Side[2];
    FVector Hip=FVector::ZeroVector, Neck=FVector::ZeroVector;
    float Stance=1, Cycle=.39f, Heave=0, Shift=0, Lead=0, Land=0, Idle=0;
    float JetTime=0, JetStart=0, JetArc=0, JetLift=0, Wind=0;
    float Drive=0, Tuck=0, Brace=0, Release=0, Salvo=0, Throw=0;
    float Draw=0, Strike=0, DrillRoll=0;
    bool bCutThisFrame=false;
    bool bShield=false;
    bool Bind(const FCombatFrame& F);
    void Fit(int Core,int Legs,bool Shield);
    float Turn(float Yaw,float Target,float Dt,bool CanJet);
    void Solve(FCombatFrame& F,float Dt);
    FTransform Spindle(const FCombatFrame& F,float Roll) const;
    FHammerAttack Hammer;
    float InterceptLift() const;
    float GripAmount() const;
    static constexpr double GripSpacing=1680.;
};
