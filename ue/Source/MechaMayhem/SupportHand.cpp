#include "SupportHand.h"
#include "GameFramework/Actor.h"
#include "Materials/MaterialInterface.h"
#include "Math/RotationMatrix.h"
#include "ProceduralMeshComponent.h"

namespace CantonSupport
{
    // Centimetres in the unscaled white chassis. The straight grip on kit 19
    // has a 155 cm radius. Each finger follows three tangents to this circle.
    constexpr double Radius=224.;
    constexpr double RootY=-207.;
    constexpr double Corner=Radius*(UE_DOUBLE_SQRT_2-1.);
    constexpr double FingerLengths[]={Corner-RootY,2.*Corner,Corner+28.};
    constexpr double ThumbLengths[]={Corner-RootY,Corner+23.};
    constexpr double BarrelLength=760.,PistonLength=900.,CapOffset=230.;
    const FVector X(1,0,0),Y(0,1,0),Z(0,0,1);
    enum EFinish : int32 { Gasket, Titanium, Porcelain, Chrome, Cinder, Lamp, FinishCount };

    struct FSurface
    {
        TArray<FVector> Vertices,Normals;
        TArray<FVector2D> UV;
        TArray<int32> Faces;

        void Quad(FVector A,FVector B,FVector C,FVector D)
        {
            const int32 I=Vertices.Num();
            const FVector N=FVector::CrossProduct(B-A,D-A).GetSafeNormal();
            Vertices.Append({A,B,C,D});
            Normals.Append({N,N,N,N});
            const double U=(B-A).Size()/180.,V=(D-A).Size()/180.;
            UV.Append({FVector2D(0,0),FVector2D(U,0),FVector2D(U,V),FVector2D(0,V)});
            Faces.Append({I,I+2,I+1,I,I+3,I+2});
        }

        // Hard bevels on each cover and seal. The flat normals and separate UV
        // islands let the original white chassis finishes read at arm's length.
        void Plate(FVector Center,FVector Half,double Trim)
        {
            const double A=Half.X,B=Half.Y,H=Half.Z;
            const double T=FMath::Min(Trim,.6*FMath::Min(A,B));
            const double Lip=FMath::Min(.45*T,.42*H);
            const FVector Ring[]={{A-T,B,0},{-A+T,B,0},{-A,B-T,0},{-A,-B+T,0},
                                  {-A+T,-B,0},{A-T,-B,0},{A,-B+T,0},{A,B-T,0}};
            const FVector Cut(1.-Lip/A,1.-Lip/B,1.);
            const FVector Upper=Center+Z*(H-Lip),Lower=Center-Z*(H-Lip);
            const FVector Top=Center+Z*H,Bottom=Center-Z*H;
            for(int32 I=0;I<8;++I)
            {
                const FVector P=Ring[I],Q=Ring[(I+1)%8];
                Quad(Lower+P,Lower+Q,Upper+Q,Upper+P);
                Quad(Upper+P,Upper+Q,Top+Q*Cut,Top+P*Cut);
                Quad(Bottom+P*Cut,Bottom+Q*Cut,Lower+Q,Lower+P);
            }
            for(int32 I=0;I<8;I+=2)
            {
                const FVector A0=Ring[I]*Cut,A1=Ring[I+1]*Cut,A2=Ring[(I+2)%8]*Cut;
                Quad(Top,Top+A0,Top+A1,Top+A2);
                Quad(Bottom,Bottom+A2,Bottom+A1,Bottom+A0);
            }
        }

        void Pin(FVector Base,FVector Axis,double Length,double R)
        {
            const FVector U=Axis.Z==0.?Z:X,V=FVector::CrossProduct(Axis,U);
            const FVector End=Base+Axis*Length;
            constexpr int32 Sides=12;
            FVector Ring[Sides];
            for(int32 I=0;I<Sides;++I)
            {
                const double A=I*UE_DOUBLE_TWO_PI/Sides;
                Ring[I]=R*(U*FMath::Cos(A)+V*FMath::Sin(A));
            }
            for(int32 I=0;I<Sides;++I)
            {
                const FVector P=Ring[I],Q=Ring[(I+1)%Sides];
                Quad(Base+P,Base+Q,End+Q,End+P);
                if(I%2)continue;
                const FVector W=Ring[(I+2)%Sides];
                Quad(End,End+P,End+Q,End+W);
                Quad(Base,Base+W,Base+Q,Base+P);
            }
        }
    };

    void Digit(FSurface* Skin,double Length,double Width,bool End)
    {
        // Local X points down the phalanx and +Y faces the handle.
        const double Mid=Length*.5;
        Skin[Gasket].Pin(-Z*Width,Z,Width*2,58);
        Skin[Titanium].Plate(X*Mid,FVector(Mid,50,Width-8),17);
        Skin[Gasket].Plate(X*Mid+Y*56,FVector(Mid-9,13,Width-10),9);
        Skin[Porcelain].Plate(X*Mid-Y*55,FVector(Mid-10,21,Width-4),15);
        for(double Side:{-1.,1.})
            Skin[Chrome].Pin(Z*(Side*Width),Z*Side,6,33);
        if(End)Skin[Titanium].Pin(X*(Length-18)-Z*(Width-7),Z,2*(Width-7),43);
    }
}

void FSupportHand::Build(AActor* Owner)
{
    using namespace CantonSupport;
    if(!Owner||Parts[Palm].IsValid())return;
    const TCHAR* Suffixes[]={TEXT("Gasket"),TEXT("Titanium"),TEXT("Porcelain"),
                             TEXT("Chrome"),TEXT("Cinder"),TEXT("Lamp")};
    static_assert(UE_ARRAY_COUNT(Suffixes)==FinishCount);
    UMaterialInterface* Materials[FinishCount];
    for(int32 I=0;I<FinishCount;++I)
    {
        const FString Path=FString(TEXT("/Game/ZH01/White/Materials/MI_White_ZH_"))+Suffixes[I];
        Materials[I]=LoadObject<UMaterialInterface>(nullptr,*Path);
        if(!Materials[I])
        {
            UE_LOG(LogTemp,Error,TEXT("Missing white left-hand material %s"),*Path);
            return;
        }
    }
    for(int32 I=0;I<Count;++I)
    {
        FSurface Skin[FinishCount];
        if(I==Sleeve)
        {
            Skin[Gasket].Pin(-X*80,X,450,190);
            Skin[Titanium].Pin(X*20,X,278,208);
            Skin[Cinder].Pin(X*268,X,43,212);
            Skin[Chrome].Pin(X*350,X,33,192);
        }
        else if(I==Rod)
        {
            Skin[Chrome].Pin(FVector::ZeroVector,X,700,124);
            Skin[Titanium].Pin(X*601,X,99,145);
        }
        else if(I==Palm)
        {
            Skin[Gasket].Plate(-Y*235,FVector(229,80,317),45);
            Skin[Titanium].Plate(-Y*302,FVector(279,76,338),46);
            Skin[Porcelain].Plate(-Y*382,FVector(250,52,314),53);
            Skin[Gasket].Pin(-Y*413-X*262,X,524,134);
            for(double Side:{-1.,1.})
            {
                const FVector Pin=-Y*413+X*(Side*262);
                Skin[Titanium].Pin(Pin,X*Side,32,109);
                Skin[Cinder].Pin(Pin+X*(Side*32),X*Side,14,74);
                Skin[Lamp].Pin(Pin+X*(Side*46),X*Side,6,36);
            }
            for(int32 J=0;J<4;++J)
                Skin[Titanium].Plate(X*213-Y*246+Z*(166.*(1.5-J)),FVector(77,68,72),23);
            Skin[Titanium].Plate(-X*218-Y*248+Z*107,FVector(78,64,105),31);
        }
        else if(I==ThumbBase||I==ThumbTip)
            Digit(Skin,ThumbLengths[I-ThumbBase],92,I==ThumbTip);
        else if(I==FoldMount)
        {
            // The elbow-facing cheek sits inside the outer forearm plating.
            Skin[Titanium].Plate(-X*122,FVector(233,218,199),72);
            Skin[Gasket].Pin(-Z*247,Z,494,210);
            for(double Side:{-1.,1.})
            {
                const FVector End=Z*(Side*247);
                Skin[Porcelain].Pin(End,Side*Z,47,201);
                Skin[Titanium].Pin(End+Z*(Side*47),Side*Z,28,120);
                Skin[Cinder].Pin(End+Z*(Side*75),Side*Z,15,76);
            }
        }
        else if(I==FoldSleeve)
        {
            Skin[Gasket].Pin(FVector::ZeroVector,X,BarrelLength,159);
            Skin[Porcelain].Plate(X*372,FVector(260,181,175),65);
            Skin[Titanium].Pin(X*635,X,95,184);
            Skin[Cinder].Pin(X*664,X,32,190);
            for(double Side:{-1.,1.})
                Skin[Titanium].Plate(X*378+Z*(Side*174),FVector(180,58,14),24);
        }
        else if(I==FoldRod)
        {
            // Local X points from the drill cap back into the arm sleeve.
            Skin[Chrome].Pin(FVector::ZeroVector,X,PistonLength,118);
            Skin[Titanium].Pin(X*58,X,103,138);
            Skin[Gasket].Pin(X*87,X,29,145);
        }
        else if(I==BearingCap)
        {
            // The rear face of the existing bearing is 157 cm behind its
            // origin. Seat a fixed trunnion under that face, clear of the bit.
            Skin[Gasket].Pin(-X*65,X,CapOffset+65,322);
            Skin[Titanium].Pin(-X*39,X,78,338);
            Skin[Porcelain].Pin(-X*110,X,63,254);
            Skin[Cinder].Pin(-X*121,X,21,157);
            Skin[Titanium].Pin(-X*143,X,34,122);
        }
        else
        {
            const int32 Joint=(I-FirstDigit)%3;
            Digit(Skin,FingerLengths[Joint],(I-FirstDigit)/3==3?63:72,Joint==2);
        }

        auto* Mesh=NewObject<UProceduralMeshComponent>(Owner);
        Owner->AddInstanceComponent(Mesh);
        Mesh->SetMobility(EComponentMobility::Movable);
        Mesh->SetCollisionEnabled(ECollisionEnabled::NoCollision);
        Mesh->SetGenerateOverlapEvents(false);
        Mesh->SetCanEverAffectNavigation(false);
        Mesh->SetLightingChannels(true,true,false);
        Mesh->SetVisibility(false);
        Mesh->ComponentTags.Add(FName(*FString::Printf(TEXT("SupportHand%d"),I)));
        Mesh->RegisterComponent();
        Parts[I]=Mesh;
        for(int32 J=0;J<FinishCount;++J)
        {
            const FSurface& S=Skin[J];
            if(S.Vertices.IsEmpty())continue;
            const int32 Section=Mesh->GetNumSections();
            Mesh->CreateMeshSection(Section,S.Vertices,S.Faces,S.Normals,S.UV,{},{},false);
            Mesh->SetMaterial(Section,Materials[J]);
        }
    }
}

void FSupportHand::Pose(const FTransform& Fore,const FTransform& Grip,float Reveal,
                        float Clench,bool Visible,bool Interior)
{
    using namespace CantonSupport;
    if(!Parts[Palm].IsValid())return;
    if(!Visible||Reveal<=0.f)
    {
        for(int32 I=0;I<FoldMount;++I)
            if(auto* Mesh=Parts[I].Get())Mesh->SetVisibility(false);
        return;
    }
    const double K=Fore.GetScale3D().X;
    const double Open=FMath::Clamp(double(Reveal),0.,1.);
    const double Close=FMath::Clamp(double(Clench),0.,1.);
    const auto Set=[&](int32 I,const FVector& P,const FQuat& Q,double Stretch=1.)
    {
        auto* M=Parts[I].Get();
        M->SetWorldTransform(FTransform(Q,P,FVector(Stretch*K,K,K)));
        M->SetOwnerNoSee(Interior);
        M->SetVisibility(true);
    };
    const FVector SocketWorld=Fore.TransformPosition(Socket());
    const FVector GripWorld=Grip.GetLocation();
    const FVector Shaft=Grip.GetRotation().GetUpVector();
    const FVector Radial=FVector::VectorPlaneProject(GripWorld-SocketWorld,Shaft);
    // The palm rides the near side of the cylinder. Its normal points from
    // the wrist towards the grip, independently of the striking face.
    const FQuat Locked=Radial.IsNearlyZero()?Grip.GetRotation():
        FRotationMatrix::MakeFromZY(Shaft,Radial).ToQuat();
    const FQuat Stowed=Fore.GetRotation()*FQuat(X,-UE_DOUBLE_HALF_PI);
    const FQuat Hand=FQuat::Slerp(Stowed,Locked,Open);
    const FVector Center=FMath::Lerp(Fore.TransformPosition(Socket()+Z*590),GripWorld,Open);
    Set(Palm,Center,Hand);
    // The cylinder and its rod overlap, with axial stroke only. Keep the
    // end of the rod centred on the palm's visible through-pin.
    const FVector Ram=Center-Hand.GetRightVector()*(413.*K)-SocketWorld;
    const double Stroke=Ram.Size()/K;
    const FQuat Axis=Ram.IsNearlyZero()?Fore.GetRotation():FRotationMatrix::MakeFromX(Ram).ToQuat();
    Set(Sleeve,SocketWorld,Axis,FMath::Clamp(Stroke/410.,.01,1.));
    Set(Rod,SocketWorld,Axis,FMath::Max(.01,Stroke/700.));

    // A single hinge chain per finger keeps every knuckle joined throughout
    // the motion. The four fingers close first, then the opposing thumb locks.
    for(int32 DigitIndex=0;DigitIndex<=4;++DigitIndex)
    {
        const bool Thumb=DigitIndex==4;
        const int32 First=Thumb?ThumbBase:FirstDigit+3*DigitIndex;
        const double Height=Thumb?107.:166.*(1.5-DigitIndex);
        const FVector Base(Thumb?-Radius:Radius,RootY,Height);
        FVector Joint=Center+Hand.RotateVector(Base*K);
        const double Delay=Thumb?.2:.035*DigitIndex;
        // Keep the digits folded while still passing through the wrist.
        const double Loose=(1.-FMath::SmoothStep(Delay,1.,Close))*FMath::SmoothStep(.24,.78,Open);
        FQuat Link=Hand*FQuat(Z,UE_DOUBLE_HALF_PI);
        if(Thumb)Link=Link*FQuat(X,UE_DOUBLE_PI);
        for(int32 J=0;J<(Thumb?2:3);++J)
        {
            const double Angle=J==0?-24.*Loose:45.-36.*Loose;
            Link=Link*FQuat(Z,FMath::DegreesToRadians(Angle));
            Set(First+J,Joint,Link);
            Joint+=Link.GetForwardVector()*(K*(Thumb?ThumbLengths[J]:FingerLengths[J]));
        }
    }
}

void FSupportHand::Fold(const FTransform& Fore,const FTransform& Drill,float Amount,
                        bool Visible,bool Interior)
{
    using namespace CantonSupport;
    if(!Parts[FoldMount].IsValid())return;
    if(!Visible||Amount<=0.f)
    {
        for(int32 I=FoldMount;I<Count;++I)
            if(auto* Mesh=Parts[I].Get())Mesh->SetVisibility(false);
        return;
    }
    // Read the two resolved transforms. This also follows deployment, pitch
    // and hit reactions without copying the spindle's trajectory or roll.
    const double K=Fore.GetScale3D().X;
    const FVector Base=Fore.TransformPosition(FVector(570,555,-1135));
    const FVector Center=Drill.TransformPosition(-X*CapOffset);
    const FVector Shaft=Drill.GetRotation().GetForwardVector();
    const FVector Up=Fore.GetRotation().GetUpVector();
    const FVector Span=Center-Base;
    const double L=Span.Size()/K;
    const auto Set=[&](EPart I,FVector P,FQuat Rotation,double Stretch)
    {
        auto* M=Parts[I].Get();
        M->SetWorldTransform(FTransform(Rotation,P,FVector(K*Stretch,K,K)));
        M->SetOwnerNoSee(Interior);
        M->SetVisibility(true);
    };
    Set(FoldMount,Base,Fore.GetRotation(),1.);
    Set(BearingCap,Center,FRotationMatrix::MakeFromXZ(Shaft,Up).ToQuat(),1.);
    // The outer sleeve stays fixed once extended. The inner piston is
    // anchored to the cap and always enters the sleeve by at least one seal.
    const double Outer=FMath::Clamp(.75*L,1.,BarrelLength);
    const double Inner=FMath::Max(L-Outer+110.,FMath::Clamp(.77*L,1.,PistonLength));
    const FVector Axis=Span.IsNearlyZero()?Fore.GetRotation().GetForwardVector():Span.GetSafeNormal();
    Set(FoldSleeve,Base,FRotationMatrix::MakeFromXZ(Axis,Up).ToQuat(),Outer/BarrelLength);
    Set(FoldRod,Center,FRotationMatrix::MakeFromXZ(-Axis,Up).ToQuat(),Inner/PistonLength);
}
