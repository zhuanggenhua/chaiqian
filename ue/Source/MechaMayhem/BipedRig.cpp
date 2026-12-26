#include "BipedRig.h"
#include "WristLock.h"
#include "CantonBattle.h"
#include "Components/StaticMeshComponent.h"

namespace BipedMotion
{
    static float Ramp(float X,float A,float B)
    {
        const float T=FMath::Clamp((X-A)/(B-A),0.f,1.f);
        return T*T*T*(10.f+T*(-15.f+6.f*T));
    }
    static float Pulse(float X,float A,float B,float C,float D)
    {
        return Ramp(X,A,B)-Ramp(X,C,D);
    }
    static FQuat Rot(double Pitch,double Yaw=0,double Roll=0)
    {
        return FRotator(Pitch,Yaw,Roll).Quaternion();
    }
}

FHammerAttack::FArc::FArc(const FHammerAttack& Attack,float Phase)
{
    // Coil over the trailing leg. The pelvis reverses before the shoulder,
    // and the tool keeps travelling after the elbow reaches full extension.
    const float T=Attack.Powered()?0.f:Phase;
    auto Reach=[T](float Start,float Peak,float End,float Stop)
    {
        return FMath::SmoothStep(Start,Peak,T)-FMath::SmoothStep(End,Stop,T);
    };
    auto Pass=[T](float Start,float End,float Release)
    {
        return 2.f*FMath::SmoothStep(Start,End,T)-FMath::SmoothStep(0.f,Start,T)
            -FMath::SmoothStep(Release,1.f,T);
    };
    // Fixed-foot attack. Hip reverses just before the palms. The head moves
    // through the dummy at 46% and the loaded shoulder settles after the hit.
    Base=Pass(.22f,.535f,.65f);
    Chest=Pass(.302f,.582f,.685f);
    Arm=Pass(.338f,.593f,.69f);
    Head=Pass(.362f,.598f,.705f);
    Load=Reach(0,.29f,.332f,.50f);
    Drive=Reach(.34f,.53f,.66f,.985f);
    Side=Attack.Direction.X;
    Slope=Attack.Direction.Y;
    // Low targets are swept obliquely across the flank, never over the crown.
    if(Slope<0 && !Attack.Powered())
    {
        // Constrain downward gestures to lateral sweeps below the waist.
        // Straight down selects the same forehand as a tap.
        Slope*=.32f;
        Side=(Side>0?1.f:-1.f)*FMath::Sqrt(1.f-Slope*Slope);
    }
}

FQuat FHammerAttack::FArc::Grip(double Height) const
{
    // Z follows the shaft. Orient the striking face in the plane of travel.
    const double Rise=FMath::Max(0.f,Slope);
    const double Level=FMath::Abs(Side);
    const double Wind=FMath::Max(0.f,-Head),Pass=FMath::Max(0.f,Head);
    const double Span=Wind+Pass;
    const double Downward=FMath::Max(0.f,-Slope);
    const double Center=-26.+6.*Side;
    // Do not steer back toward guard at the crossover between leg load and drive.
    const double Engaged=FMath::Clamp(double(Load+Drive),0.,1.);
    const double Angle=FMath::Lerp(39.,Center,Engaged)
        +Side*(Head*87.-Wind*14.)+21.*Span;
    const double Tilt=FMath::Lerp(7.,-4.,Engaged)
        +Wind*(27.*Downward-22.*Rise)+Pass*(51.*Rise-15.*Downward+7.);
    const double Twist=FMath::RadiansToDegrees(FMath::Atan2(double(Slope)*(Side>0?-1.:1.),Level+.10))
        *Engaged;
    const auto Face=FRotationMatrix::MakeFromZX(FVector::ForwardVector,FVector(0,-1,0)).ToQuat();
    const auto Roll=FRotator(0,0,-Twist).Quaternion()*Face;
    // Use both cap extents to keep a low outward scoop clear of the floor.
    const double Half=1804.*FMath::Abs(Roll.GetAxisX().Z)+963.*FMath::Abs(Roll.GetAxisY().Z);
    const double Limit=FMath::Asin(FMath::Clamp((Height-160.)/FMath::Sqrt(5745.*5745.+Half*Half),0.,1.))
        -FMath::Atan2(Half,5745.);
    return FRotator(FMath::Max(Tilt,-FMath::RadiansToDegrees(Limit)),Angle,0).Quaternion()*Roll;
}

bool FBipedRig::Bind(const FCombatFrame& F)
{
    // The socket convention is independent of which shell or weapons are installed.
    Side[0]={ "UpperL","ForeL","Coupling","FemurL","CalfL","FootL","MountL","Cells", {},{},{} };
    Side[1]={ "UpperR","ForeR","Rifle","FemurR","CalfR","FootR","MountR","Gun", {},{},{} };
    TSet<FName> Bound={ "Body","Basin","Skull" };
    for(const auto& S:Side)
        for(FName Id:{S.Upper,S.Fore,S.Tool,S.Thigh,S.Shin,S.Foot,S.Rail,S.Payload})Bound.Add(Id);
    for(FName Id:Bound)
        if(!F.Parts.Contains(Id))
        {
            UE_LOG(LogTemp,Error,TEXT("Biped missing joint %s"),*Id.ToString());
            return false;
        }
    if(Bound.Num()!=F.Parts.Num())return false;
    const auto P=[&](FName Id){return F.Parts.FindChecked(Id).Offset;};
    Hip=(P(Side[0].Thigh)+P(Side[1].Thigh))*.5;
    Neck=(P(Side[0].Upper)+P(Side[1].Upper))*.5;
    Neck.Z+=.4*(P(Side[0].Rail).Z-Neck.Z);
    for(auto& S:Side)
    {
        S.Humerus=P(S.Fore)-P(S.Upper);
        S.Femur=P(S.Shin)-P(S.Thigh);
        S.Tibia=P(S.Foot)-P(S.Shin);
        S.ThighLength=S.Femur.Size();
        S.ShinLength=S.Tibia.Size();
        if(S.ThighLength<1||S.ShinLength<1||S.Humerus.IsNearlyZero())return false;
    }
    UE_LOG(LogTemp,Display,TEXT("Biped bind joints=%d hip=%.1f thigh=%.1f shin=%.1f"),Bound.Num(),Hip.Z,Side[0].ThighLength,Side[0].ShinLength);
    return true;
}

void FBipedRig::Fit(int Core,int Legs,bool Shield)
{
    Stance=Core==0?1.f:Core==1?.91f:.79f;
    Cycle=(Legs?.326f:.395f)*(.55f+.45f*Stance);
    bShield=Shield;
}

float FBipedRig::Turn(float Yaw,float Target,float Dt,bool CanJet)
{
    using namespace BipedMotion;
    float Gap=FMath::FindDeltaAngleDegrees(Yaw,Target);
    if(CanJet&&JetTime<=0&&FMath::Abs(Gap)>104)
    {
        JetStart=Yaw;
        JetArc=Gap;
        JetTime=1.08f;
    }
    if(!CanJet)JetTime=0;
    JetLift=Wind=0;
    if(JetTime>0)
    {
        JetTime=FMath::Max(0.f,JetTime-Dt);
        const float T=1.08f-JetTime;
        const float H=FMath::Clamp((T-.20f)/.58f,0.f,1.f);
        JetLift=390*4*H*(1-H);
        Wind=Pulse(T,0,.17f,.2f,.35f)+Pulse(T,.71f,.83f,.85f,1.08f);
        Lead=FMath::Sign(JetArc)*(20*Pulse(T,0,.23f,.25f,.65f)-7*Pulse(T,.58f,.76f,.8f,1.08f));
        return FRotator::NormalizeAxis(JetStart+JetArc*Ramp(T,.2f,.78f));
    }
    Lead=FMath::FInterpTo(Lead,FMath::Clamp(.46f*Gap,-19.f,19.f),Dt,9);
    return FMath::FixedTurn(Yaw,Target,64*Dt);
}

float FBipedRig::InterceptLift() const
{
    return Hammer.Powered()?BipedMotion::Pulse(Strike,.16f,.41f,.68f,.897f):0.f;
}

void FBipedRig::Solve(FCombatFrame& F,float Dt)
{
    using namespace BipedMotion;
    const auto Part=[&](FName Id)->FFramePiece&{return F.Parts.FindChecked(Id);};
    const auto P=[&](FName Id){return Part(Id).Offset;};
    const FQuat Heading=Rot(0,F.Yaw), Import=Rot(0,-90);
    auto Place=[&](FName Name,FVector Point,FQuat Orientation)
    {
        auto& Piece=Part(Name);
        if(!Piece.Detached)
            Piece.Mesh->SetWorldLocationAndRotation(F.Base+Heading.RotateVector(Point)*F.Scale,
                (Heading*Orientation*Import).GetNormalized());
    };
    Idle=FMath::Fmod(Idle+Dt,60.f);
    F.Fall=FMath::Max(F.Hull()<=0?1.12f:0.f,F.Fall-Dt);
    const float T=2.3f-F.Fall;
    const float Down=Pulse(T,.08f,.69f,1.18f,2.16f);
    const float Hit=Pulse(T,0,.16f,.19f,.55f);
    const float Bounce=Pulse(T,.63f,.76f,.79f,1.f);
    const float Rise=Pulse(T,1.25f,1.73f,1.9f,2.27f);
    const float Kneel=Pulse(T,1.46f,1.94f,2.f,2.3f);
    const float Step=F.FreeFoot>=0?FMath::Square(FMath::Sin(PI*F.StepClock)):0;
    Shift=FMath::FInterpTo(Shift,(F.FreeFoot==0?1.f:-1.f)*Step,Dt,13);
    Land=FMath::Max(0.f,Land-5.8f*Dt);
    const float Planted=1-Ramp(JetLift,0,120);
    const float Swing=FMath::Sin(F.Stride)*F.Movement*Planted;
    const float Spring=FMath::Sin(PI*Land);
    const float Fire=FMath::Square(F.Recoil),Heavy=FMath::Square(F.Cannon);
    const float Leap=InterceptLift();
    const FHammerAttack::FArc Arc(Hammer,Strike);
    const float Follow=Hammer.Powered()?Pulse(Strike,.07f,.36f,.385f,.635f):Arc.Load;
    const float Impact=Hammer.Powered()?Pulse(Strike,.395f,.645f,.697f,.985f):Arc.Drive;
    const float Cross=Hammer.Powered()?float(Hammer.Direction.X)*(Impact-Follow):Arc.Chest*Arc.Side;
    const float High=Hammer.Powered()?float(Hammer.Direction.Y)*(Impact-Follow):Arc.Chest*Arc.Slope;
    const float WeightShift=Arc.Base*Arc.Side;
    const float Plant=Hammer.Powered()?Pulse(Strike,.83f,.91f,.925f,.99f):0.f;
    const float Sway=Shift*Stance;
    const float Float=FMath::Sin(Idle*PI*.8f)*(1-F.Movement);
    const float Air=JetLift/390.f+Leap;
    const float Low=F.Sink+Stance*(62*F.Movement+56*Spring+121*Heavy+230*Wind+165*Follow+125*Impact-115*High+Arc.Load*(195+145*FMath::Max(0.f,Arc.Slope))+Arc.Drive*96+340*Plant+145*Drive+140*Brace);
    Heave=FMath::Lerp(-Low+JetLift+3360*Leap+10*Float,-float(Hip.Z)*.565f+110*Bounce,Down)-224*Hit-436*Kneel;
    FVector Pivot=Hip+FVector(-1875*Down+263*Rise+285*Impact-130*Follow+166*Arc.Drive-85*Arc.Load+178*Drive-132*Heavy,
        Sway*168+136*Rise+174*Cross+166*WeightShift,Heave);
    const float Work=Hammer.Powered()?((27+12*Leap)*Cross-11*Impact+6*Follow):
        (53.f*Cross+7*Arc.Load+10*Arc.Drive+8*Arc.Arm*Arc.Side);
    const float Waist=Lead+4.1f*Swing+Work+9*Drive-6*Release+F.ArmYaw*.27f;
    // Lift with the legs and casting arm. Leaning the thorax farther back
    // would sweep its rear skirt through the holstered rifle.
    const float Tip=F.Lean-3.2f*F.Movement-8*Wind+4*Heavy+2*Fire+8*High-7*Impact-8*Arc.Load+6*Arc.Drive*FMath::Min(0.f,Arc.Slope)-9*Leap-6*Plant-5*Brace+.42f*Float;
    const float Pitch=FMath::Lerp(Tip,68.f,Down)+12*Hit-5*Bounce-28*Rise-14*Kneel;
    const float Roll=F.Twist+F.Bank-2.6f*Sway-7*Cross+5*Leap+7*Bounce-10*Rise;
    const FQuat Pelvis=Rot(25*Down-9*Kneel,Waist*.23f+10*WeightShift,Roll*.32f);
    const CantonWrist::FExchange Exchange(*this);
    const FQuat Torso=FQuat::Slerp(Rot(Pitch,Waist,Roll),Exchange.Pose.Chest,
        (1-Down)*(Exchange.Turn+Exchange.Jet));
    auto UpperPoint=[&](FVector Bind){return Pivot+Torso.RotateVector(Bind-Hip);};
    Place("Basin",Pivot+Pelvis.RotateVector(P("Basin")-Hip),Pelvis);
    Place("Body",UpperPoint(P("Body")),Torso);
    const FQuat Gaze=Torso*Rot(-.58f*Tip-12*Down+F.AimPitch*.19f,Lead*.46f+F.ArmYaw*.15f-28*Cross*(Hammer.Powered()?0:1),-Roll*.3f);
    Place("Skull",UpperPoint(Neck)+Gaze.RotateVector(P("Skull")-Neck),Gaze);
    for(int i=0;i<2;i++)
    {
        const auto& S=Side[i];
        const float Sign=i?1.f:-1.f;
        const float Kick=Part(S.Upper).Kick+Part(S.Fore).Kick*.45f;
        const FVector Rail=UpperPoint(P(S.Rail));
        const float Slide=i?Heavy:Salvo;
        Place(S.Rail,Rail-Torso.GetForwardVector()*Slide*84,Torso);
        const FQuat Gun=Torso*Rot(i?(F.AimPitch-Tip+6*F.Cannon)*(1-Down):Salvo*8,i?-Waist*(1-Down):0);
        Place(S.Payload,Rail+Gun.RotateVector(P(S.Payload)-P(S.Rail))-Gun.GetForwardVector()*Slide*(i?441:168),Gun);
        // Each rigid segment has exactly one pivot. Elbows move on shoulder arcs.
        float Raise=-Sign*Swing*7-8*Wind+7*Air-8*Kick+Down*(i?32:17)+Rise*(i?-41:25);
        float Bend=-Raise*.55f+3*Spring;
        float Lift=0,Out=4*Air+7*Down;
        if(i)
        {
            Raise+=F.ArmLift-7*Fire-8*Drive;
            Bend+=F.AimPitch-F.ArmLift+9*Fire;
            Lift=F.ArmYaw*.73f;
        }
        else
        {
            Raise+=30*Drive+F.DigAngle*.39f+18*Brace+24*Throw-8*Follow+13*Impact;
            Bend+=17*Drive+F.DigAngle*.25f+7*Brace-11*Throw;
            // Counter the yaw that would pull the heavy drill bearing through
            // the planted left knee when the right shoulder winds backwards.
            const float Clear=FMath::Max(0.f,Cross);
            Out+=8+10*FMath::Sqrt(Step)+Drive*6+Brace*3+18*Clear+19*Exchange.Turn;
            Lift=-4-5*Drive-14*Follow-22*Impact-12*Cross-23*Clear-35*Exchange.Turn;

        }
        const FVector Shoulder=UpperPoint(P(S.Upper));
        FQuat Hinge=Torso*Rot(Raise,Lift,-Sign*Out);
        FQuat Wrist=Hinge*Rot(Bend);
        if(i&&Draw>0)Exchange.Apply(Hinge,Wrist,Torso,*this);
        const FVector Elbow=Shoulder+Hinge.RotateVector(S.Humerus);
        Place(S.Upper,Shoulder,Hinge);
        Place(S.Fore,Elbow,Wrist);
        // The docked rifle is resolved once, after the final chest/hip sample.
        if(!i||!Exchange.Dock)Place(S.Tool,Elbow+Wrist.RotateVector(P(S.Tool)-P(S.Fore))-Wrist.GetForwardVector()*(i?Fire*139:0),Wrist);
        // Solve to a world-locked sole. Change the pole with the planted foot,
        // keep the original spar lengths even if the goal is unreachable.
        const FVector H=Pivot+Pelvis.RotateVector(P(S.Thigh)-Hip);
        FVector End=P(S.Foot);
        float Toe=0;
        if(F.bAnchored&&!Part(S.Foot).Detached)
        {
            End=Heading.UnrotateVector(F.Feet[i]-F.Base)/F.Scale;
            Toe=FMath::FindDeltaAngleDegrees(F.Yaw,F.FootYaw[i]);
        }
        End+=FVector(Down*(i?730:1260)+Rise*(i?590:-350)+Air*(i?-238:241)-Leap*(i?1150:380)-Tuck*(i?340:670),
            Sign*(140*Down+86*Kneel-72*Air),JetLift+3360*Leap+Leap*(i?660:150)+Air*(i?297:385)+Tuck*(i?418:574)+Down*(i?196:311));
        const double A=S.ThighLength,B=S.ShinLength;
        const FVector Axis=(End-H).GetSafeNormal();
        const double Len=FMath::Clamp((End-H).Size(),FMath::Abs(A-B)+1,A+B-1);
        const double Along=(A*A-B*B+Len*Len)/(2*Len);
        const FVector Pole=Rot(0,.63f*Toe+Sign*(4+Down*11)+WeightShift*9).GetForwardVector();
        const FVector BendAxis=FVector::VectorPlaneProject(Pole,Axis).GetSafeNormal();
        const FVector Knee=H+Axis*Along+BendAxis*FMath::Sqrt(FMath::Max(0.,A*A-Along*Along));
        const FVector Ankle=H+Axis*Len;
        const auto Bone=[](const FVector& From,const FVector& To){return FQuat::FindBetweenNormals(From.GetSafeNormal(),To.GetSafeNormal());};
        Place(S.Thigh,H,Bone(S.Femur,Knee-H));
        Place(S.Shin,Knee,Bone(S.Tibia,Ankle-Knee));
        const float Peel=i==F.FreeFoot?-10*Step*FMath::Cos(F.StepClock*PI):0;
        Place(S.Foot,Ankle,Rot(Peel+Down*26-17*Tuck-12*Air-Leap*(i?34:10),Toe+Sign*Down*12));
    }
    for(auto& Pair:F.Parts)Pair.Value.Kick=FMath::Max(0.f,Pair.Value.Kick-5*Dt);
    F.Recoil=FMath::Max(0.f,F.Recoil-5.3f*Dt);
    F.Cannon=FMath::Max(0.f,F.Cannon-3.1f*Dt);
    F.Twist=FMath::FInterpTo(F.Twist,0.f,Dt,6.f);
}

float FBipedRig::GripAmount() const
{
    // Release the support wrist for the independently authored booster attack.
    const float Air=Hammer.Powered()?FMath::SmoothStep(0.f,.15f,Strike)-FMath::SmoothStep(.82f,1.f,Strike):0.f;
    return FMath::SmoothStep(76.f,103.f,Draw*104)*(1-Air);
}

FTransform FBipedRig::Spindle(const FCombatFrame& F,float Roll) const
{
    const auto& Mount=F.Parts.FindChecked(Side[0].Tool).Mesh->GetComponentTransform();
    const FQuat Socket=Mount.GetRotation()*BipedMotion::Rot(0,90);
    const FQuat Carry=Socket*BipedMotion::Rot(-15+Throw*25,-3,Roll);
    const FQuat Bore=BipedMotion::Rot(F.DigAngle,F.Yaw,Roll);
    const FQuat Facing=FQuat::Slerp(Carry,Bore,Drive).GetNormalized();
    // Follow the bearing angle relative to the wrist. During the dive the
    // carriage clears the forearm without pulling out of the coupling.
    const double Slide=1000.*FMath::Max(0.,-Socket.UnrotateVector(Facing.GetForwardVector()).Z-.20);
    const FVector Origin=Mount.GetLocation()+Socket.RotateVector(FVector(915+Slide,-667,-1415)*F.Scale);
    return FTransform(Facing,Origin,FVector(F.Scale));
}
