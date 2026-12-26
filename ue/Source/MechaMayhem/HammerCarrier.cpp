#include "HammerCarrier.h"
#include "WristLock.h"
#include "Components/StaticMeshComponent.h"
#include "GameFramework/Actor.h"
#include "Materials/MaterialInterface.h"
#include "Math/RotationMatrix.h"
#include "ProceduralMeshComponent.h"

namespace CantonCarrier
{
    constexpr double Tau=UE_DOUBLE_PI*2.;
    const FColor Carbon(30,39,47),Steel(82,96,111),Alloy(150,164,176),
        Edge(199,206,210),Copper(170,66,30),Light(36,209,238);

    struct FStock
    {
        TArray<FVector> V,N;
        TArray<FColor> Tint;
        TArray<int32> Faces;

        // Axial profiles can also run in reverse to form the inside of the jaws.
        void Band(FVector P,FVector Axis,double L,double A,double B,FColor Color,
                  int32 Sides=16,double Start=0.,double Arc=Tau)
        {
            const FVector U=(FMath::Abs(Axis.Z)>.9?FVector::ForwardVector:FVector::UpVector);
            const FVector W=FVector::CrossProduct(Axis,U);
            for(int32 I=0;I<=Sides;++I)
            {
                const double T=Start+Arc*I/Sides;
                const FVector Radial=U*FMath::Cos(T)+W*FMath::Sin(T);
                const FVector Normal=(Axis*(A-B)+Radial*L).GetSafeNormal();
                V.Add(P+Radial*A);
                V.Add(P+Axis*L+Radial*B);
                N.Add(Normal); N.Add(Normal);
                Tint.Add(Color); Tint.Add(Color);
                if(!I)continue;
                const int32 J=V.Num()-4;
                if(B>0.)Faces.Append({J,J+1,J+3});
                if(A>0.)Faces.Append({J,J+3,J+2});
            }
        }

        void Cylinder(FVector P,FVector Axis,double L,double R,FColor Color,int32 Sides=16)
        {
            Band(P,Axis,0,0,R,Color,Sides);
            Band(P,Axis,L,R,R,Color,Sides);
            Band(P+Axis*L,Axis,0,R,0,Color,Sides);
        }

        void Apply(UProceduralMeshComponent& Mesh,int32 Index,UMaterialInterface* Finish) const
        {
            if(V.IsEmpty())return;
            Mesh.CreateMeshSection(Index,V,Faces,N,{},Tint,{},false);
            Mesh.SetMaterial(Index,Finish);
        }
    };
}

void FHammerCarrier::Build(AActor& Pilot,UMaterialInterface* Finish,UMaterialInterface* Bright)
{
    using namespace CantonCarrier;
    const FVector X=FVector::ForwardVector,Y=FVector::RightVector,Z=FVector::UpVector;
    for(int32 I=0;I<Count;++I)
    {
        auto* Mesh=NewObject<UProceduralMeshComponent>(&Pilot);
        Pilot.AddInstanceComponent(Mesh);
        Mesh->SetMobility(EComponentMobility::Movable);
        Mesh->SetCollisionEnabled(ECollisionEnabled::NoCollision);
        Mesh->SetVisibility(false);
        Mesh->RegisterComponent();
        Links[I]=Mesh;
#if !UE_BUILD_SHIPPING
        Mesh->ComponentTags.Add(FName(*FString::Printf(TEXT("Carrier%d"),I)));
#endif
        FStock Metal,Lamps;
        // Recessed rotary dock. Its short shoe folds flat against the receiver.
        if(I==Guide||I==Hook)
        {
            Metal.Cylinder(FVector::ZeroVector,X,980,73,Carbon,8);
            Metal.Cylinder(X*170,X,480,85,Steel,8);
            Metal.Cylinder(X*810,X,70,87,Copper,8);
        }
        else if(I==GunRest)
        {
            Metal.Cylinder(-Y*110,Y,220,120,Steel,8);
            Metal.Cylinder(-Y*52,Y,77,132,Copper,8);
            Metal.Cylinder(-X*150,X,407,96,Carbon,8);
            Lamps.Cylinder(-X*159,X,12,64,Light,8);
        }
        else if(I==BackPlate)
        {
            Metal.Cylinder(-Y*1330,Y,1080,373,Carbon,8);
            Metal.Cylinder(-Y*790,Y,410,402,Steel,8);
            Metal.Cylinder(-Y*420,Y,142,385,Alloy,8);
            Metal.Cylinder(-Y*277,Y,93,342,Copper,8);
        }
        else if(I==LatchL||I==LatchR)
        {
            Metal.Cylinder(-Y*330,Y,590,143,Steel,8);
            Metal.Cylinder(Y*108,Y,108,151,Copper,8);
        }
        else if(I==Palm)
        {
            Metal.Cylinder(-Y*482,Y,313,392,Carbon,8);
            Metal.Cylinder(-Y*450,Y,112,398,Steel,8);
            Metal.Cylinder(-Y*364-X*384,X,768,216,Alloy,12);
            for(double S:{-1.,1.})
            {
                Metal.Cylinder(-Y*364+X*(S*365),X*S,49,162,Copper,12);
                Lamps.Cylinder(-Y*364+X*(S*414),X*S,4,72,Light,12);
            }
        }
        else if(I==Spindle)
        {
            Metal.Cylinder(FVector::ZeroVector,X,680,243,Steel,10);
            Metal.Cylinder(X*84,X,363,269,Carbon,10);
            Metal.Cylinder(X*473,X,45,265,Copper,10);
        }
        else
        {
            const double S=I==Port?-1.:1.;
            for(int Digit=-1;Digit<=1;++Digit)
            {
                const FVector Root=Z*(Digit*208.)-Y*302;
                Metal.Cylinder(Root,Y,495,113,Edge,8);
                Metal.Cylinder(Root+Y*491-X*(S*31),-X*S,198,104,Alloy,8);
                Metal.Cylinder(Root+Y*440,X*S,123,91,Steel,10);
            }
        }
        Metal.Apply(*Mesh,0,Finish);
        Lamps.Apply(*Mesh,1,Bright);
    }
}

void FHammerCarrier::SetSkin(bool Active,bool Rifle)
{
    for(int32 I=0;I<Count;++I)
        if(auto* Mesh=Links[I].Get())Mesh->SetHiddenInGame(I==Guide||I==GunRest||I==Hook?!Rifle:Active);
}

void FHammerCarrier::Pose(const FTransform& Chest,const FTransform& Socket,const FTransform& Hand,
                          FVector Stem,float Fingers,float Unlock,const FTransform& Saddle,FVector Base,FVector Elbow,bool Exterior,bool Attached)
{
    const double K=Chest.GetScale3D().X;
    const auto Set=[&](ELink Id,FVector P,FQuat Q,bool Visible,FVector Size)
    {
        if(auto* M=Links[Id].Get())
        {
            M->SetWorldTransform(FTransform(Q,P,Size*K));
            M->SetVisibility(Exterior&&Visible);
        }
    };
    const FVector One(1);
    const FQuat Hub=Socket.GetRotation(),Grip=Hand.GetRotation();
    const FVector Clamp=Socket.GetLocation()+Hub.GetUpVector()*2400*K;
    const FVector BoltAxis=Elbow-Base;
    const FVector HookAxis=Saddle.GetLocation()-Elbow;
    Set(Hook,Elbow,HookAxis.Rotation().Quaternion(),true,FVector(HookAxis.Size()/(980*K),1,1));
    Set(Guide,Base,BoltAxis.Rotation().Quaternion(),true,FVector(BoltAxis.Size()/(980*K),1,1));
    Set(GunRest,Saddle.GetLocation(),Saddle.GetRotation(),true,One);
    Set(BackPlate,Clamp,Hub,true,One);
    Set(LatchL,Clamp-Hub.GetForwardVector()*(266+300*Unlock)*K,Hub,true,One);
    Set(LatchR,Clamp+Hub.GetForwardVector()*(266+300*Unlock)*K,Hub,true,One);
    const FVector Center=Hand.GetLocation();
    const FVector Pivot=Center-Grip.GetRightVector()*323*K;
    const FVector Bolt=Pivot-Stem;
    Set(Spindle,Stem,Bolt.Rotation().Quaternion(),Attached,FVector(FMath::Max(.01,Bolt.Size()/(680*K)),1,1));
    Set(Palm,Center,Grip,Attached,One);
    const FVector Slide=Grip.GetForwardVector()*(266+246*(1-Fingers))*K;
    Set(Port,Center-Slide,Grip,Attached,One);
    Set(Starboard,Center+Slide,Grip,Attached,One);
}
