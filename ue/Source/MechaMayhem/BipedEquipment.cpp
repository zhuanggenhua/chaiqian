#include "CantonBattle.h"
#include "WristLock.h"
#include "Components/SkeletalMeshComponent.h"
#include "Components/StaticMeshComponent.h"
#include "ProceduralMeshComponent.h"

void ACantonPilot::PrepareMotion(float Dt)
{
    auto& A=Frame();
    auto& Rig=A.Biped;
    auto& E=Battle->Rival->Frame();
    auto Ease=[](float V,float L,float H){return FMath::SmoothStep(L,H,V);};
    const bool Alive=A.Hull()>0;
    const bool Left=Alive&&!A.Parts.FindChecked("ForeL").Detached;
    const bool Right=Alive&&!A.Parts.FindChecked("ForeR").Detached;
    const bool Drill=Left&&!Rig.bShield&&!Arms->bSpent;
    if(Drill&&Drilling)
    {
        // Enter, steer underground for as long as the pilot wants, then exit.
        WhiteTime=Drilling==1?120*FMath::Clamp(ToolTime/2.46f,0.f,1.f):
            Drilling==2?120.f:120+120*FMath::Clamp(ToolTime/2.65f,0.f,1.f);
        const int32 Key=FMath::Min(239,int32(WhiteTime));
        Rig.Drive=FMath::Lerp(BoreWidth[Key],BoreWidth[Key+1],WhiteTime-Key);
        Rig.Tuck=Drilling==1?Ease(ToolTime,.23f,.61f):Drilling==2?1.f:1-Ease(ToolTime,1.65f,2.51f);
        if(Drilling==3&&ToolTime>2.32f)Rig.Land=1-Ease(ToolTime,2.32f,2.65f);
    }
    else
    {
        Rig.Drive=FMath::FInterpConstantTo(Rig.Drive,0.f,Dt,3);
        Rig.Tuck=FMath::FInterpConstantTo(Rig.Tuck,0.f,Dt,3);
    }
    Rig.Throw=FMath::FInterpConstantTo(Rig.Throw,Drill&&Arms->Selected==EMechAction::ThrowBit?1.f:0.f,Dt,3.8f);
    Rig.Brace=FMath::FInterpTo(Rig.Brace,Dash>0?1.f:.46f*ShieldGuard,Dt,10);
    Rig.Release=FMath::FInterpTo(Rig.Release,!ThrowV.IsNearlyZero()?1.f:0.f,Dt,9);
    Rig.Salvo=FMath::Max(0.f,Rig.Salvo-Dt*3.8f);
    const bool Want=Right&&!Drilling&&!bEntry&&!Mode&&!bScout&&!Battle->bEnemyTurn&&Arms->Selected==EMechAction::Hammer;
    if(!Right)Swing=0;
    if(!Swing&&Rig.Strike>0&&Rig.Hammer.Powered())ReturnedFromRush=true;
    if(Rig.Draw==0)ReturnedFromRush=false;
    Rig.Strike=Swing>0?1-Swing/Rig.Hammer.Duration():0;
    Rig.Draw=Right?FMath::FInterpConstantTo(Rig.Draw,Want||Swing>0?1.f:0.f,Dt,1.f/1.72f):0.f;
    auto& AI=E.Biped;
    const bool Boring=Battle->Rival->bBoring&&Battle->Rival->Arms->Equipped(EMechAction::Drill);
    AI.Drive=FMath::FInterpConstantTo(AI.Drive,Boring?1.f:0.f,Dt,2.8f);
    AI.Tuck=AI.Drive;
    AI.DrillRoll=FMath::Fmod(AI.DrillRoll+660.f*Dt*AI.Drive,360.f);
    if(Boring)E.DigAngle=FMath::FInterpTo(E.DigAngle,FMath::Clamp(float((A.Base-E.Base).Rotation().Pitch),-57.f,63.f),Dt,5);
    else E.DigAngle=FMath::FInterpTo(E.DigAngle,0,Dt,5);
}

void ACantonPilot::PlaceHammer(bool Interior)
{
    auto& F=Frame();
    const auto& Rig=F.Biped;
    auto* Hammer=Fittings[HammerIndex].Get();
    const auto& Arm=F.Parts.FindChecked("ForeR");
    RecordedWeight=SampleWhite();
    const FTransform Body=F.Parts.FindChecked("Body").Mesh->GetComponentTransform();
    const FQuat Chest=Body.GetRotation()*FRotator(0,90,0).Quaternion();
    const FTransform Torso(Chest,Body.GetLocation(),FVector(F.Scale));
    const CantonWrist::FExchange X(Rig);
    const FVector RootShoulder=F.Parts.FindChecked("UpperR").Offset;
    const FVector Socket=Torso.TransformPosition(RootShoulder+CantonWrist::Socket);
    const FQuat Rest=Chest*CantonWrist::Rest;
    const float T=Rig.Strike;
    const auto Ease=[](float V,float L,float H){return FMath::SmoothStep(L,H,V);};
    const FTransform Fore=Arm.Mesh->GetComponentTransform();
    // The palm stays on this forearm through the entire swap. Its fingers
    // release the gun before reaching behind the shoulder for the shaft.
    const FVector Grip=Fore.TransformPosition(FMath::Lerp(FVector(-235,128,-1690),X.Pose.Pin,X.Reach));
    const FQuat Ready=FQuat::Slerp(Fore.GetRotation()*FRotator(0,-90,0).Quaternion(),Chest*X.Pose.Palm,X.Reach);
    FQuat Hand=Ready;
    if(X.Held)
    {
        const FHammerAttack::FArc Arc(Rig.Hammer,T);
        const FQuat Heading=FRotator(0,F.Yaw,0).Quaternion();
        const double Height=(Grip.Z-F.Base.Z)/F.Scale;
        Hand=Heading*Arc.Grip(Height);
    }
    FTransform Palm(Hand,Grip,FVector(F.Scale));
    if(RecordedWeight>0)
    {
        const FTransform SourcePalm=Rig.Draw>0?WhiteSource->GetSocketTransform("Palm"):
            WhiteSource->GetSocketTransform("Palm").GetRelativeTransform(WhiteSource->GetSocketTransform("ForeR"))*Fore;
        Palm.BlendWith(SourcePalm,RecordedWeight);
    }
    // Extra forward clearance for the physical shoulder cannon and upper arm.
    const float Margin=Rig.Hammer.Powered()?Ease(T,.33f,.36f)-Ease(T,.39f,.42f):0.f;
    Palm.AddToTranslation(Chest.GetForwardVector()*(95*Margin*F.Scale));
    // Solve both arms about a single rigid handle in chest space. The rear
    // grip carries the weapon through the rack exchange. Only after release
    // does the folding wrist take load at the second point on the same shaft.
    auto& Left=F.Parts.FindChecked("ForeL");
    const bool CanBrace=!Rig.bShield&&!Left.Detached&&!Arm.Detached&&!F.Parts.FindChecked("UpperL").Detached
        &&!Arms->bSpent&&ThrowV.IsNearlyZero()&&!Drilling;
    const float Pair=CanBrace?Rig.GripAmount():0.f;
    const float Clock=104*Rig.Draw;
    const float Flight=Rig.Hammer.Powered()?Ease(T,0,.15f)-Ease(T,.82f,1.f):0;
    DrillFold=CanBrace?Ease(Clock,35,72)*(1-Flight):0;
    SupportLock=CanBrace?Ease(Clock,97,103)*(1-Ease(Flight,0,.25f)):0;
    if(Pair>0)
    {
        const FHammerAttack::FArc Arc(Rig.Hammer,T);
        const double Cast=Arc.Head*Arc.Side;
        const double Lift=Arc.Head*Arc.Slope;
        const double Load=Arc.Load,Thrust=Arc.Drive;
        // At guard the grip line runs across the waist. Lock the hands in
        // front of the rib plates, with the leading shoulder open at impact.
        const double Active=Ease(T,0,.275f)-Ease(T,.71f,1.f);
        const double Through=Ease(T,.31f,.45f)-Ease(T,.50f,.65f);
        const double YawLocal=-56.+Active*26.+31.*Cast+18.*Through;
        const double PitchLocal=6.+4.*Load-8.*Thrust+Lift*(Lift<0?12.:36.);
        const FQuat Aim=FRotator(PitchLocal,YawLocal,0).Quaternion();
        const FQuat Face=FRotationMatrix::MakeFromZX(FVector::ForwardVector,-FVector::RightVector).ToQuat();
        const double Bank=FMath::RadiansToDegrees(FMath::Atan2(double(Arc.Slope)*(Arc.Side>0?-1.:1.),FMath::Abs(double(Arc.Side))+.12));
        const FQuat Axis=Aim*FRotator(0,0,Active*Bank).Quaternion()*Face;
        const FVector Mid(2180+210*Through-120*Load,100+300*Arc.Arm*Arc.Side,
            4150+255*Load-50*Thrust+Lift*320);
        const FVector Rear=Mid-Axis.GetUpVector()*(FBipedRig::GripSpacing*.5);
        const FVector Front=Mid+Axis.GetUpVector()*(FBipedRig::GripSpacing*.5);
        const FTransform Desired(Chest*Axis,Torso.TransformPosition(Rear),FVector(F.Scale));
        Palm.BlendWith(Desired,Pair);
        const FQuat Import=FRotator(0,-90,0).Quaternion();
        for(int32 Index=0;Index<2;++Index)
        {
            const auto& Limb=Rig.Side[Index];
            auto* Upper=F.Parts.FindChecked(Limb.Upper).Mesh.Get();
            auto* Lower=F.Parts.FindChecked(Limb.Fore).Mesh.Get();
            const FVector Joint=Torso.InverseTransformPosition(Upper->GetComponentLocation());
            const FVector Delta=(Index?Rear:Front)-Joint;
            const FVector Ray=Delta.GetSafeNormal();
            const double Sign=Index?1.:-1.;
            const FVector Pole=FVector::VectorPlaneProject(FVector(-.18,Sign,-.55),Ray).GetSafeNormal();
            const double A=Limb.Humerus.Size();
            const double B=FMath::Clamp(Delta.Size()*.87+175,2050.,2840.);
            const double Along=FMath::Clamp((Delta.SizeSquared()+A*A-B*B)/(2*Delta.Size()),-A,A);
            const FVector Link=Along*Ray+Pole*FMath::Sqrt(FMath::Max(0.,A*A-Along*Along));
            const FQuat Root=FQuat::FindBetweenNormals(Limb.Humerus.GetSafeNormal(),Link.GetSafeNormal());
            const FQuat Shoulder=FQuat::Slerp(Upper->GetComponentQuat(),Chest*Root*Import,Pair);
            const FVector Hinge=Upper->GetComponentLocation()+Shoulder.RotateVector(Import.UnrotateVector(Limb.Humerus)*F.Scale);
            const FVector Distal=(Delta-Link).GetSafeNormal();
            const FQuat Wrist=FRotationMatrix::MakeFromZY(-Distal,FVector::RightVector).ToQuat();
            const FQuat JointAxis=FQuat::Slerp(Lower->GetComponentQuat(),Chest*Wrist*Import,Pair);
            Upper->SetWorldRotation(Shoulder);
            Lower->SetWorldLocationAndRotation(Hinge,JointAxis);
            if(!Index)F.Parts.FindChecked("Coupling").Mesh->SetWorldTransform(Lower->GetComponentTransform());
        }
    }
    // Keep the tool exactly on its owner, even between imported animation keys.
    const bool Held=Rig.Draw>0&&RecordedWeight>0?WhiteSource->GetPosition()>(29.f/24)&&WhiteSource->GetPosition()<(229.f/24):X.Held;
    const FTransform Tool=Held?Palm:FTransform(Rest,Socket,FVector(F.Scale));
    LivePalm=Palm;
    LiveTool=Tool;
    const FTransform Guide(Tool.GetRotation(),Tool.TransformPosition(FVector(0,0,FBipedRig::GripSpacing)),Tool.GetScale3D());
    LeftGauntlet.Pose(Left.Mesh->GetComponentTransform(),Guide,Ease(Clock,73,98)*(1-Ease(Flight,0,.68f)),
        SupportLock,CanBrace,Interior);
    Hammer->SetVisibility(true);
    Hammer->SetWorldTransform(Tool);
    // The old carrier now consists of two fixed holsters and the one actual hand.
    const FVector Axle=Arm.Mesh->GetComponentTransform().TransformPosition(CantonWrist::Stem);
    const float Clench=FMath::Max(X.Fingers,1-X.Release);
    const auto& Basin=F.Parts.FindChecked("Basin").Mesh->GetComponentTransform();
    const FTransform Back(Basin.GetRotation()*FRotator(0,90,0).Quaternion(),Basin.GetLocation(),FVector(F.Scale));
    const FTransform Receiver=X.Gun(RootShoulder,Rig,Back.GetRelativeTransform(Torso))*Torso;
    if(X.Dock&&!F.Parts.FindChecked("Rifle").Detached)
        F.Parts.FindChecked("Rifle").Mesh->SetWorldLocationAndRotation(Receiver.GetLocation(),
            Receiver.GetRotation()*FRotator(0,-90,0).Quaternion());
    const FTransform Saddle(Receiver.GetRotation(),Receiver.TransformPosition(CantonWrist::Seat),FVector(F.Scale));
    const FVector Pivot=FMath::Lerp(Torso.TransformPosition(FVector(-1750,750,4770)),
        Back.TransformPosition(CantonWrist::Pivot),Ease(X.Fold,.61f,.90f))
        +Torso.TransformVector(FVector(0,-400,800))*(Ease(X.Fold,.60f,.76f)-Ease(X.Fold,.86f,.97f));
    const FVector Elbow=Saddle.TransformPosition(FMath::Lerp(FVector(-210,150,935),FVector(690,815,70),
        X.Transfer>=1?Ease(X.Fold,.68f,.91f):0.f));
    Carrier.Pose(Torso,FTransform(Rest,Socket),Palm,Axle,Clench,X.Unlock,Saddle,Pivot,Elbow,
        !Interior,!Arm.Detached);
    if(Swing>0&&Rig.Draw>=1.f)HammerContact(Tool);
    else LastHead=Tool;
}
