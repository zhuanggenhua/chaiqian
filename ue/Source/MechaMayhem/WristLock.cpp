#include "WristLock.h"
#include "BipedRig.h"

namespace CantonWrist
{
    static const FPose Track[]={
#include "RushTrack.inl"
    };
    static const FQuat ParkUpper=FRotator(-23,0,-24).Quaternion();
    static const FQuat ParkFore=FRotator(-48,3,6).Quaternion();
    static FPose Sample(double Frame)
    {
        const int32 I=FMath::Clamp(int32(Frame),0,UE_ARRAY_COUNT(Track)-2);
        const double T=FMath::Clamp(Frame-I,0.,1.);
        const auto& A=Track[I];
        const auto& B=Track[I+1];
        return {FQuat::Slerp(A.Chest,B.Chest,T),FQuat::Slerp(A.Upper,B.Upper,T),
                FQuat::Slerp(A.Fore,B.Fore,T),FQuat::Slerp(A.Palm,B.Palm,T),FMath::Lerp(A.Pin,B.Pin,T)};
    }

    FExchange::FExchange(const FBipedRig& Rig)
    {
        const float Clock=104*Rig.Draw;
        const float Frame=FMath::Max(0.f,Clock-26);
        auto Ramp=[](float X,float A,float B){return FMath::SmoothStep(A,B,X);};
        // Hold the arm at the saddle across the ownership change, in either direction.
        Transfer=Ramp(Clock,0,18);
        Dock=Clock>=20;
        Release=Ramp(Clock,19,25);
        Fold=1-Ramp(Clock,0,18)+Ramp(Clock,25,59);
        Reach=Ramp(Clock,26,46);
        Fingers=Ramp(Frame,23,27);
        Unlock=Ramp(Frame,27,29);
        Held=Frame>=29;
        const float Phase=Rig.Strike;
        Jet=Rig.Hammer.Powered()?Ramp(Phase,.01f,.24f)-Ramp(Phase,.78f,1.f):0;
        Sweep=Rig.Hammer.Powered()?0:Ramp(Phase,0.f,.27f)-Ramp(Phase,.74f,1.f);
        Turn=(Ramp(Frame,7,24)-Ramp(Frame,49,78))*.79f;
        Pose=Sample(Frame);
        if(Jet>0)
        {
            // Map contact onto the gameplay sweep. The drive owns world travel.
            const double N=Phase<.4?78+80*Phase:Phase<.65?110+60*(Phase-.4):125+155*(Phase-.65);
            const auto Air=Sample(N);
            Pose.Chest=Air.Chest;
            Pose.Upper=FQuat::Slerp(Pose.Upper,Air.Upper,Jet);
            Pose.Fore=FQuat::Slerp(Pose.Fore,Air.Fore,Jet);
            Pose.Palm=FQuat::Slerp(Pose.Palm,Air.Palm,Jet);
            Pose.Pin=FMath::Lerp(Pose.Pin,Air.Pin,Jet);
        }
        // Keep the butt outside the forearm even at rest. Follow the wrist
        // ram's guide during release, then retract into the flight take.
        const float Flight=Rig.Hammer.Powered()?Ramp(Phase,0,.15f):0.f;
        const float Guard=Ramp(Clock,89,104)*(1-Flight);
        Pose.Pin+=FVector(-440,-1010,-585)*Guard;
        if(Rig.Hammer.Powered())
            Pose.Pin+=FVector(-360,-340,-300)*(Ramp(Phase,.06f,.23f)-Ramp(Phase,.425f,.51f));
    }
    void FExchange::Apply(FQuat& Hinge,FQuat& Wrist,const FQuat& Torso,const FBipedRig& Rig) const
    {
        FQuat Shoulder=FQuat::Slerp(Hinge,Torso*ParkUpper,Transfer);
        FQuat Elbow=FQuat::Slerp(Wrist,Torso*ParkFore,Transfer);
        Hinge=FQuat::Slerp(Shoulder,Torso*Pose.Upper,Reach);
        Wrist=FQuat::Slerp(Elbow,Torso*Pose.Fore,Reach);
        if(Sweep>0)
        {
            const FHammerAttack::FArc Arc(Rig.Hammer,Rig.Strike);
            const double ReachOut=Arc.Arm*Arc.Side,Height=Arc.Arm*Arc.Slope;
            const auto Lead=FRotator(8+14*Height,-8+14*ReachOut,4*Arc.Load).Quaternion();
            const auto Cast=FRotator(5+17*Height,-9+24*ReachOut,0).Quaternion();
            Hinge=FQuat::Slerp(Hinge,Torso*Lead*Pose.Upper,Sweep);
            Wrist=FQuat::Slerp(Wrist,Torso*Cast*Pose.Fore,Sweep);
        }
    }
    FTransform FExchange::Gun(FVector Shoulder,const FBipedRig& Rig,const FTransform& Back) const
    {
        const FVector Start=Shoulder+ParkUpper.RotateVector(Rig.Side[1].Humerus);
        const FQuat Park=FRotator(0,-90,0).Quaternion();
        const float PivotTime=FMath::SmoothStep(.38f,.95f,Fold);
        const float Hip=FMath::SmoothStep(.60f,1.f,Fold);
        const FVector Balance(1340,365,-970);
        const FVector Last=FVector(-1650,0,3460)+Park.RotateVector(Seat-Balance);
        const FVector First=Start+ParkFore.RotateVector(Seat);
        const FVector Corner(-4250,4250,4040);
        FQuat Axis=FQuat::Slerp(FQuat::Identity,Back.GetRotation(),Hip)*FQuat::Slerp(ParkFore,Park,PivotTime);
        FVector Pin=FMath::Lerp(FMath::Lerp(First,Corner,FMath::SmoothStep(0.f,.58f,Fold)),
            Last,FMath::SmoothStep(.57f,1.f,Fold))+(Back.TransformPosition(Last)-Last)*Hip;
        if(Transfer<1)Pin=FMath::Lerp(FVector(-2490,1270,3510),First,Transfer);
        // Fold the receiver up around its bore to clear the shin at full tuck.
        const float Roll=Rig.Hammer.Powered()?FMath::SmoothStep(.28f,.39f,Rig.Strike)
            -FMath::SmoothStep(.55f,.70f,Rig.Strike):0;
        const FVector Center=Pin+Axis.RotateVector(Balance-Seat);
        Axis=Axis*FRotator(0,0,40*Roll).Quaternion();
        return FTransform(Axis,Center-Axis.RotateVector(Balance)+Back.TransformVector(FVector(-40,0,286)*Roll));
    }
}
