#include "BayLayout.h"
#include "ProceduralMeshComponent.h"
#include "Materials/MaterialInterface.h"

// Model the inspection deck independently from the destructible playfield.
// All girders, gratings and lamps are batched into two non-colliding sections.
namespace CantonBay
{
    struct FDeckSection
    {
        TArray<FVector> V,N;
        TArray<FColor> C;
        TArray<int32> I;
        void Quad(FVector A,FVector B,FVector D,FVector E,FColor Paint)
        {
            const int32 K=V.Num();
            const FVector Normal=FVector::CrossProduct(B-A,D-A).GetSafeNormal();
            V.Append({A,B,D,E});
            for(int J=0;J<4;++J){N.Add(Normal);C.Add(Paint);}
            I.Append({K,K+2,K+1,K,K+3,K+2});
        }
        void Box(double Angle,FVector P,FVector Size,FColor Paint)
        {
            const FQuat R(FVector::UpVector,Angle);
            const FVector X=R.GetAxisX()*Size.X*.5,Y=R.GetAxisY()*Size.Y*.5,Z=FVector::UpVector*Size.Z*.5;
            P=R.RotateVector(P);
            for(double Side:{-1.,1.})
            {
                auto Face=[&](FVector Out,FVector Right,FVector Up)
                {
                    const FVector At=P+Out*Side;
                    Right*=Side;
                    Quad(At-Right-Up,At+Right-Up,At+Right+Up,At-Right+Up,Paint);
                };
                Face(X,Y,Z);Face(Y,Z,X);Face(Z,X,Y);
            }
        }
        void Band(double Inner,double Outer,double Z,FColor Paint)
        {
            for(int J=0;J<128;++J)
            {
                const double T=2.*PI*J/128.,T1=T+2.*PI/128.;
                const FVector A(FMath::Cos(T),FMath::Sin(T),0),B(FMath::Cos(T1),FMath::Sin(T1),0),H(0,0,Z);
                Quad(A*Inner+H,A*Outer+H,B*Outer+H,B*Inner+H,Paint);
            }
        }
    };

    UProceduralMeshComponent* BuildStage(AActor* Owner,const FTransform& Placement,UMaterialInterface* Finish,UMaterialInterface* Light)
    {
        const FColor Iron(19,34,48),Dark(5,10,17),Rail(44,65,80),Safety(184,65,10);
        const FColor Cool(63,148,204),Warm(250,85,15);
        FDeckSection Steel,Lamps;
        Steel.Box(0,{0,0,-281},{55000,55000,160},Dark);
        Steel.Box(0,{0,0,15500},{55000,55000,120},Dark);
        Steel.Band(0,5550,-5,Rail);
        Steel.Band(2680,2720,-2,Dark);
        Steel.Band(4210,4300,-2,Safety);
        Lamps.Band(4780,4798,-1,Cool);
        Steel.Band(5410,5495,-2,Safety);
        constexpr int Bays=24;
        constexpr double Cell=2.*PI/Bays;
        for(int J=0;J<Bays;++J)
        {
            const double A=J*Cell;
            Steel.Box(A,{24400,0,7300},{450,6510,16000},Iron);
            Steel.Box(A,{23300,3100,7300},{2100,680,16000},Dark);
            Steel.Box(A,{22200,3100,7300},{140,440,16000},Rail);
            for(int I=0;I<18;++I)
                Steel.Box(A,{24100,0,260.+I*830},{220,5650,785},I%3?Iron:Dark);
            for(double Z:{1450.,6170.,10500.})
            {
                Steel.Box(A,{22500,0,Z},{2860,6000,380},Rail);
                Steel.Box(A,{21060,0,Z},{80,6000,65},Safety);
                for(int I=-5;I<=5;++I)
                    Steel.Box(A,{21100,I*525.,Z+560},{42,45,990},Rail);
                for(double Rise:{615.,1020.})
                    Steel.Box(A,{21100,0,Z+Rise},{56,5650,41},Safety);
                for(int I=-2;I<=2;++I)
                    Lamps.Box(A,{21030,I*1140.,Z-130},{60,820,70},J%4?Cool:Warm);
                Lamps.Box(A,{22100,3100,Z+2230},{90,165,2450},J%4?Cool:Warm);
            }
            Steel.Box(A,{13700,1600,13800},{17500,580,850},Iron);
            Lamps.Box(A,{12000,1600,13340},{11000,235,80},Cool);
            for(int I=0;I<4;++I)
            {
                const double T=A+I*Cell*.25;
                Steel.Box(T,{5100,0,1},{I?195.:380.,I?46.:125.,7},I?Dark:Safety);
                Steel.Box(T,{5660,0,-140},{302,318,314},I?Iron:Safety);
                Steel.Box(T,{10100,0,-165},{8600,345,77},Iron);
                if(!I)Lamps.Box(T,{5800,0,-30},{120,219,42},Warm);
            }
        }
        auto* Stage=NewObject<UProceduralMeshComponent>(Owner);
        Stage->SetCollisionEnabled(ECollisionEnabled::NoCollision);
        Stage->SetCastShadow(false);
        Stage->SetWorldTransform(Placement);
        Stage->RegisterComponent();
        Stage->CreateMeshSection(0,Steel.V,Steel.I,Steel.N,{},Steel.C,{},false);
        Stage->CreateMeshSection(1,Lamps.V,Lamps.I,Lamps.N,{},Lamps.C,{},false);
        Stage->SetMaterial(0,Finish);
        Stage->SetMaterial(1,Light);
        return Stage;
    }
}
