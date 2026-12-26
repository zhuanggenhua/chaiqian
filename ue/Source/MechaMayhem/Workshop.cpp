#include "CantonBattle.h"
#include "Presentation/BayLayout.h"
#include "Engine/World.h"
#include "Engine/Scene.h"
#include "ProceduralMeshComponent.h"
#include "Engine/StaticMeshActor.h"
#include "Engine/DirectionalLight.h"
#include "Engine/ExponentialHeightFog.h"
#include "Engine/SkyLight.h"
#include "Components/SkyLightComponent.h"
#include "Components/SkeletalMeshComponent.h"
#include "Components/DirectionalLightComponent.h"
#include "Components/ExponentialHeightFogComponent.h"
#include "Components/SkyAtmosphereComponent.h"
#include "Components/VolumetricCloudComponent.h"
#include "EngineUtils.h"
#include "Components/PointLightComponent.h"
#include "Engine/PointLight.h"
#include "Camera/CameraComponent.h"
#include "Materials/MaterialInstanceDynamic.h"
#include "GameFramework/PlayerController.h"
#include "GameFramework/PlayerInput.h"
#include "Serialization/MemoryReader.h"
#include "Misc/FileHelper.h"
#include "Misc/Paths.h"
#include "Misc/ConfigCacheIni.h"

static const FName FittingMount[]={"ForeL","ForeL","Rifle","Skull","Skull","Gun","Cells","Gun","Cells","CalfR","CalfL","Body","Body","UpperR","UpperL","FemurR","FemurL","CalfR","CalfL"};

void FLoadout::Preset(int32 Id)
{
    static constexpr int Choices[3][6]={{0,0,0,0,0,0},{0,1,1,0,1,1},{1,0,2,1,2,1}};
    for(int i=0;i<6;i++) Slot[i]=Choices[Id][i];
    Recalculate();
}
int32 FLoadout::Title(int32 Row) const
{
    static constexpr int Names[6]={7,9,11,14,16,19};
    return Names[Row]+Slot[Row];
}
void FLoadout::Recalculate()
{
    static constexpr int Capacity[][3]={{92,90,74},{76,78,82},{56,66,93}};
    Mass=Draw=0;
    for(int i=0;i<6;i++)
    {
        Mass+=CantonBay::Weight[i][Slot[i]];
        Draw+=CantonBay::Power[i][Slot[i]];
    }
    const auto& C=Capacity[Slot[4]];
    Limit=C[0]; Supply=C[1]; Move=C[2]+10*Slot[5]; HP=PartHP(4);
    Error=Mass>Limit?25:Draw>Supply?26:Slot[0]&&Slot[2]==1?27:0;
}
int32 FLoadout::PartHP(int32 Index) const
{
    return CantonBay::Integrity[Index][Slot[Index]];
}
FLoadout ACantonPilot::DisplayBuild() const
{
    FLoadout Preview=Arms->Build;
    if(PreviewChoice!=INDEX_NONE)
    {
        Preview.Slot[Row]=PreviewChoice;
        Preview.Recalculate();
    }
    return Preview;
}
void ACantonPilot::Workshop()
{
    for(auto& Part:Battle->Rival->Frame().Parts)Part.Value.Mesh->SetHiddenInGame(true);
    Arms->Build.Preset(0);
    FString Saved;
    if(!TrialActive()&&GConfig->GetString(TEXT("Workshop"),TEXT("Assembly"),Saved,GGameUserSettingsIni) && Saved.Len()==6)
    {
        FLoadout Trial;
        bool Valid=true;
        for(int i=0;i<6;i++)
        {
            Trial.Slot[i]=Saved[i]-'0';
            Valid&=Trial.Slot[i]>=0 && Trial.Slot[i]<Trial.Options(i);
        }
        if(Valid){Trial.Recalculate(); if(!Trial.Error) Arms->Build=Trial;}
    }
    PresetIndex=Arms->Build.Slot[4];
    TArray<uint8> Bytes;
    if(!FFileHelper::LoadFileToArray(Bytes,*(FPaths::ProjectContentDir()/TEXT("Fabrication/Kits.bin"))) ||
       Bytes.Num()<4 || FMemory::Memcmp(Bytes.GetData(),"KIT2",4)!=0)
    {
        UE_LOG(LogTemp,Error,TEXT("Expected KIT2 surfaces. Rebuild Content/Fabrication/Kits.bin with Tools/Finish/ExportKits.mjs."));
        return;
    }
    FMemoryReader File(Bytes);
    File.Seek(4);
    auto* Finish=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/Finish/Materials/M_Fittings.M_Fittings"));
    if(!Finish)
    {
        UE_LOG(LogTemp,Error,TEXT("Missing M_Fittings. Run Tools/Finish/Closeup.py before cooking."));
        return;
    }
    auto* Bright=UMaterialInstanceDynamic::Create(Finish,this);
    Bright->SetScalarParameterValue(TEXT("Glow"),5.f);
    auto* Console=UMaterialInstanceDynamic::Create(Finish,this);
    Console->SetScalarParameterValue(TEXT("Glow"),1.45f);
    Fittings.SetNum(KitCount);
    while(!File.AtEnd())
    {
        int32 Id=0,Glow=0,N=0;
        File<<Id<<Glow<<N;
        if(File.IsError()||!Fittings.IsValidIndex(Id)||(Glow!=0&&Glow!=1)||N<=0||N%3||N>500000||File.TotalSize()-File.Tell()<32*N)
        {
            Fittings.Reset();
            UE_LOG(LogTemp,Error,TEXT("Corrupt KIT2 section %d, %d vertices"),Id,N);
            return;
        }
        // ExportKits writes the trunnion first, then the independently hinged
        // shield/metal mesh. Only the latter is an intercepting surface.
        const bool Hinge=Id==1&&!ShieldHinge;
        auto& Component=Hinge?ShieldHinge:Fittings[Id];
        if(!Component)
        {
            auto* Mesh=NewObject<UProceduralMeshComponent>(this);
            Mesh->SetCollisionEnabled(ECollisionEnabled::NoCollision);
            if(Id==CabinIndex)
            {
                Mesh->SetLightingChannels(false,false,true);
                Mesh->SetCastShadow(false);
            }
            if(Id<UE_ARRAY_COUNT(FittingMount))Mesh->ComponentTags.Add(FittingMount[Id]);
            if(Id==1&&!Hinge)
            {
                Mesh->SetCollisionResponseToAllChannels(ECR_Ignore);
                Mesh->SetCollisionResponseToChannel(ECC_Visibility,ECR_Block);
                Mesh->SetGenerateOverlapEvents(false);
                Mesh->bUseComplexAsSimpleCollision=true;
            }
            Mesh->RegisterComponent();
            Component=Mesh;
        }
        auto* Mesh=Component.Get();
        TArray<FVector> V,Normals;
        TArray<FVector2D> UV,Surface;
        TArray<int32> Indices;
        TArray<FColor> Colors;
        V.Reserve(N); Normals.Reserve(N); UV.Reserve(N); Surface.Reserve(N);
        Indices.Reserve(N); Colors.Reserve(N);
        for(int i=0;i<N;i++)
        {
            FVector3f P; uint8 C[4]; int8 Normal[4]; float Tex[3];
            File.Serialize(&P,12);
            File.Serialize(C,4);
            File.Serialize(Normal,4);
            File.Serialize(Tex,12);
            V.Add(FVector(P));
            Normals.Add(FVector(Normal[0],Normal[1],Normal[2]).GetSafeNormal());
            UV.Emplace(Tex[0],Tex[1]);
            // UV1.x = 0 is reserved for the lathed barrel and gantry.
            Surface.Emplace((Id==CabinIndex?3.f:1.f)+C[3]/255.f,Tex[2]);
            Colors.Emplace(C[0],C[1],C[2],255);
            Indices.Add(i);
        }
        int32 Section=Mesh->GetNumSections();
        Mesh->CreateMeshSection(Section,V,Indices,Normals,UV,Surface,{},{},Colors,{},Id==1&&!Hinge);
        Mesh->SetMaterial(Section,Glow?(Id==CabinIndex?Console:Bright):Finish);
    }
    if(Fittings.Contains(nullptr)||!ShieldHinge)
    {
        Fittings.Reset();
        UE_LOG(LogTemp,Error,TEXT("Incomplete KIT2 assembly list"));
        return;
    }
    UE_LOG(LogTemp,Display,TEXT("KIT2 surfaces ready assemblies=%d"),Fittings.Num());
    for(int i=0;i<6;i++)
    {
        auto* Lamp=GetWorld()->SpawnActor<APointLight>();
        auto* L=CastChecked<UPointLightComponent>(Lamp->GetLightComponent());
        L->SetMobility(EComponentMobility::Movable);
        L->SetCastShadows(false);
        const bool CockpitLight=i>=3;
        L->SetVolumetricScatteringIntensity(0.f);
        L->SetSourceRadius(CockpitLight?31.f:890.f);
        L->SetAttenuationRadius(CockpitLight?425.f:15200.f);
        if(CockpitLight)
        {
            L->SetLightingChannels(false,false,true);
            L->SetIntensityUnits(ELightUnits::Candelas);
            L->SetIntensity(0.f);
        }
        static const FLinearColor Gel[]={{.86f,.91f,1},{1,.51f,.28f},{.34f,.70f,1},
                                        {.59f,.77f,1},{.26f,.76f,.86f},{.73f,.81f,1.f}};
        L->SetLightColor(Gel[i]);
        WorkLights.Add(Lamp);
    }
    DrillAssembly.Build(*Fittings[0],Finish,Bright);
    Carrier.Build(*this,Finish,Bright);
    LeftGauntlet.Build(this);
    BindWhite();
    RivalBit=NewObject<UProceduralMeshComponent>(Battle->Rival.Get());
    RivalBit->SetCollisionEnabled(ECollisionEnabled::NoCollision);
    RivalBit->SetLightingChannels(true,true,false);
    RivalBit->SetVisibility(false);
    RivalBit->RegisterComponent();
    RivalDrill.Build(*RivalBit,Finish,Bright);
    Arms->BuildRotary();
    if(!GetWorld()->URL.HasOption(TEXT("Rematch")))
        Gantry=CantonBay::BuildStage(this,FTransform(FRotator(0,Frame().Yaw,0),Frame().Base+CantonBay::StageOffset),Finish,Bright);
    Assemble();
}
void ACantonPilot::Assemble()
{
    PreviewChoice=INDEX_NONE;
    Arms->Build.Recalculate();
    const auto* K=Arms->Build.Slot;
    SetAssemblyView(Arms->Build);
    UE_LOG(LogTemp,Display,TEXT("Assembly %d%d%d%d%d%d mass=%d/%d power=%d/%d error=%d"),K[0],K[1],K[2],K[3],K[4],K[5],Arms->Build.Mass,Arms->Build.Limit,Arms->Build.Draw,Arms->Build.Supply,Arms->Build.Error);
}
void ACantonPilot::SetAssemblyView(const FLoadout& Kit)
{
    auto& F=Frame();
    const auto* K=Kit.Slot;
    F.Scale=K[4]==0?1.f:K[4]==1?.9185f:.8152f;
    F.Biped.Fit(K[4],K[5],K[1]==1);
    for(auto& It:F.Parts)
    {
        const FName Key=It.Key;
        const bool Hide=(Key=="Rifle"&&K[0])||(Key=="Coupling"&&K[1])||((Key=="Gun"||Key=="Cells")&&K[2]);
        It.Value.Mesh->SetHiddenInGame(Hide);
        It.Value.Mesh->SetCollisionEnabled(Hide?ECollisionEnabled::NoCollision:ECollisionEnabled::QueryAndPhysics);
        It.Value.Mesh->SetWorldScale3D(FVector(F.Scale));
    }
    F.Pose(0);
    if(bBay)for(auto& It:F.Parts)It.Value.Mesh->AddWorldOffset(CantonBay::StageOffset);
    Arms->AimRotary(FVector::ZeroVector,0);
    AlignKits(Kit);
}
void ACantonPilot::AlignKits()
{
    // Integrate once at the end of Command. Reassembling/hovering a loadout
    // uses the overload below and cannot advance the simulation.
    using A=EMechAction;
    const auto& F=Frame();
    const float Bearing=FRotator::NormalizeAxis((Battle->Rival->Frame().Base-F.Base).Rotation().Yaw-F.Yaw);
    const bool Incoming=Battle->bEnemyTurn&&FMath::Abs(Bearing)<FMath::RadiansToDegrees(1.48f);
    const bool Braced=!Battle->bEnded&&Arms->Equipped(A::Wall)&&
        (Dash>0||Incoming||(!Battle->bEnemyTurn&&(Arms->Selected==A::Charge||Arms->Selected==A::Wall)));
    const float Dt=GetWorld()->GetDeltaSeconds();
    ShieldGuard=FMath::Lerp(ShieldGuard,Braced?1.f:0.f,1.f-FMath::Exp(-(Braced?7.4f:5.7f)*Dt));
    AlignKits(Arms->Build);
}

namespace
{
    // ExportKits maps browser (x,y,z) to Unreal (-z,x,y), at 862 cm/unit.
    // The plate stays upright independently of the upper arm and elbow.
    void PoseShield(FCombatFrame& F,int Core,float Guard,UProceduralMeshComponent* Hinge,UProceduralMeshComponent* Plate)
    {
        auto& Upper=F.Parts.FindChecked("UpperL");
        auto& Fore=F.Parts.FindChecked("ForeL");
        const FQuat Rest=FRotator(0,-90,0).Quaternion();
        const FQuat Torso=F.Parts.FindChecked("Body").Mesh->GetComponentQuat()*Rest.Inverse();
        const auto Angles=[](float X,float Y,float Z)
        {
            return FRotator(FMath::RadiansToDegrees(X),FMath::RadiansToDegrees(-Y),FMath::RadiansToDegrees(-Z)).Quaternion();
        };
        // Kick is normalized. The web rig dampens a guarded strike to
        // (.26 + 11 / 62) * .49 even for the heaviest intercepted shell.
        const float Load=.215f*Fore.Kick;
        const float Swing=-FMath::Sin(F.Stride)*F.Movement;
        const float Lift=(Core==2?-.35f:Core==0?-.161f:-.211f)+.19f+.45f*Guard-.25f*Load-.11f*Swing;
        const FQuat Arm=Torso*Angles(Lift,-.18f*Guard,-.155f-.12f*(Core==2)+.34f*Guard);
        // The UE optical centre is fixed. Lower the grip slightly further
        // while bracing so the upper bevel clears the cockpit across scales.
        const FQuat Wrist=Arm*Angles(-Lift+.06f-.30f*Guard+.13f*Load,.10f-.38f*Guard,0);
        const FVector Shoulder=Upper.Mesh->GetComponentLocation()-FVector::UpVector*(.32f*862*Guard*F.Scale);
        const FVector Elbow=Shoulder+Arm.RotateVector((Fore.Offset-Upper.Offset)*F.Scale);
        Upper.Mesh->SetWorldLocationAndRotation(Shoulder,Arm*Rest);
        Fore.Mesh->SetWorldLocationAndRotation(Elbow,Wrist*Rest);
        const FTransform Grip(Wrist,Elbow,FVector(F.Scale));
        Hinge->SetWorldTransform(Grip);
        const FVector Pivot=FVector(1.74,-.2,-.87)*862;
        const FQuat Facing=Torso*Angles(-.085f+.17f*Load,1.26f*(1-Guard),-.05f-.08f*Guard);
        const FVector Origin=Grip.TransformPosition(Pivot)-Facing.RotateVector(Pivot*F.Scale);
        Plate->SetWorldTransform(FTransform(Facing,Origin,FVector(F.Scale)));
    }
}

// The workshop can pick the rendered attachment without installing a second
// physics shape on top of the arm. Only run this on a click, in local space.
static void PickFitting(UProceduralMeshComponent* Mesh,FName Joint,const FVector& Origin,const FVector& Ray,double& Nearest,FName& Picked)
{
    if(!Mesh||!Mesh->IsVisible()||Mesh->bHiddenInGame)return;
    const FTransform Transform=Mesh->GetComponentTransform();
    const FVector Start=Transform.InverseTransformPosition(Origin);
    const FVector End=Transform.InverseTransformPosition(Origin+Ray*Nearest);
    for(int32 I=0;I<Mesh->GetNumSections();++I)
    {
        auto* Part=Mesh->GetProcMeshSection(I);
        if(!Part||!Part->bSectionVisible||!FMath::LineBoxIntersection(Part->SectionLocalBox,Start,End,End-Start))continue;
        const auto& Vertices=Part->ProcVertexBuffer;
        const auto& Indices=Part->ProcIndexBuffer;
        for(int32 J=0;J+2<Indices.Num();J+=3)
        {
            FVector Hit,Normal;
            if(!FMath::SegmentTriangleIntersection(Start,End,Vertices[Indices[J]].Position,Vertices[Indices[J+1]].Position,
                Vertices[Indices[J+2]].Position,Hit,Normal))continue;
            const double Distance=FVector::Dist(Origin,Transform.TransformPosition(Hit));
            if(Distance<Nearest){Picked=Joint;Nearest=Distance;}
        }
    }
}

void ACantonPilot::AlignKits(const FLoadout& Kit)
{
    auto& F=Frame();

    const auto* K=Kit.Slot;
    auto* Cab=Fittings[CabinIndex].Get();
    const bool Interior=Observer==EObserver::Helm&&!bBay&&!bEntry&&!bScout&&!Mode&&bCockpit&&(!Drilling||Drilling==2);
    Cab->SetVisibility(Interior);
    if(Interior)
    {
        const FQuat View=Lens->GetComponentQuat();
        const FQuat Damping=bReduced?FQuat::Identity:FRotator(CabPitch,CabSway,-CabSway*.56f).Quaternion();
        int W=0,H=0;
        GetWorld()->GetFirstPlayerController()->GetViewportSize(W,H);
        // The instrument camera in cockpit.js is 53.13 degrees vertically.
        // Match its projected aperture while the outside lens zooms independently.
        const float Aspect=W&&H?float(W)/H:16.f/9.f;
        const float Aperture=2.f*FMath::Tan(FMath::DegreesToRadians(.5f*Lens->FieldOfView))/Lens->AspectRatio;
        constexpr float Depth=.10f;
        const float Y=Depth*Aperture*Aspect/(16.f/9.f);
        Cab->SetWorldTransform(FTransform(View*Damping,Lens->GetComponentLocation(),FVector(Depth,Y,Depth*Aperture)));
    }
    auto* Breaker=Fittings[HammerIndex].Get();
    PlaceHammer(Interior);
    if(!F.Parts.FindChecked("Rifle").Detached)
        F.Parts.FindChecked("Rifle").Mesh->SetHiddenInGame(K[0]!=0);
    if(ThrowV.IsNearlyZero()&&!F.Parts.FindChecked("ForeL").Detached)
        DrillAssembly.Deploy(*Fittings[0],F.Biped.Drive);
    auto& Other=Battle->Rival->Frame();
    const bool RivalEquipped=!bBay&&!Battle->Rival->Arms->Build.Slot[1]&&!Battle->Rival->Arms->bSpent;
    RivalBit->SetVisibility(RivalEquipped);
    if(RivalEquipped)
    {
        if(Other.Parts.FindChecked("ForeL").Detached)
        {
            auto* Detached=Other.Parts.FindChecked("ForeL").Mesh.Get();
            if(RivalBit->GetAttachParent()!=Detached)
                RivalBit->AttachToComponent(Detached,FAttachmentTransformRules::KeepWorldTransform);
        }
        else
        {
            RivalDrill.Deploy(*RivalBit,Other.Biped.Drive);
            RivalBit->SetWorldTransform(Other.Biped.Spindle(Other,Other.Biped.DrillRoll));
        }
    }
    for(int i=0;i<HammerIndex;i++)
    {
        auto* M=Fittings[i].Get();
        const bool Thrown=i==0&&!ThrowV.IsNearlyZero();
        if(Thrown)continue;
        if(i==1)
        {
            const auto& Fore=F.Parts.FindChecked("ForeL");
            const bool Held=K[1]==1&&!Arms->bSpent&&!Barrier;
            const bool Query=Held&&!bBay&&!Fore.Detached&&F.Health("ForeL")>0&&F.Hull()>0;
            const auto Collision=Query?ECollisionEnabled::QueryOnly:ECollisionEnabled::NoCollision;
            if(M->GetCollisionEnabled()!=Collision)M->SetCollisionEnabled(Collision);
            ShieldHinge->SetVisibility(Held);
            if(Barrier)continue; // The wall owns the visible plate until destroyed.
            M->SetVisibility(Held);
            if(!Held)continue;
            if(Fore.Detached)
            {
                for(auto* Part:{ShieldHinge.Get(),M})
                    if(Part->GetAttachParent()!=Fore.Mesh.Get())
                        Part->AttachToComponent(Fore.Mesh.Get(),FAttachmentTransformRules::KeepWorldTransform);
            }
            else PoseShield(F,K[4],bBay?0.f:ShieldGuard,ShieldHinge.Get(),M);
            continue;
        }
        const bool On=i<2?(i==K[1]&&!Arms->bSpent):i==2?K[0]==1:i<5?i-3==K[3]:i<9?(i-5)/2+1==K[2]:i<11?K[5]==1:i==12?K[4]==2:K[4]==1;
        if(F.Parts.FindChecked(FittingMount[i]).Detached)
        {
            if(M->GetAttachParent()!=F.Parts.FindChecked(FittingMount[i]).Mesh.Get())
                M->AttachToComponent(F.Parts.FindChecked(FittingMount[i]).Mesh.Get(),FAttachmentTransformRules::KeepWorldTransform);
            continue;
        }
        M->SetVisibility(On);
        if(!On)continue;
        auto& Part=F.Parts.FindChecked(FittingMount[i]);
        FTransform T=Part.Mesh->GetComponentTransform();
        T.SetRotation((T.GetRotation()*FRotator(0,90,0).Quaternion()).GetNormalized());
        if(i==0)
        {
            T=F.Biped.Spindle(F,Spin);
            if(RecordedWeight>0)
            {
                const auto Local=WhiteSource->GetSocketTransform("Bearing").GetRelativeTransform(WhiteSource->GetSocketTransform("Coupling"));
                const auto& Collar=F.Parts.FindChecked("Coupling").Mesh->GetComponentTransform();
                const FTransform Authored=Local*Collar;
                if(Drilling)
                {
                    // Spin continuously, even while the tunnel sample is held.
                    // A shortest-path blend of two spinning frames reverses
                    // the bearing when their rolls cross 180 degrees.
                    const FQuat Tilt=FQuat::FindBetweenNormals(T.GetRotation().GetForwardVector(),
                        Authored.GetRotation().GetForwardVector());
                    T.SetRotation((FQuat::Slerp(FQuat::Identity,Tilt,RecordedWeight)*T.GetRotation()).GetNormalized());
                    T.SetLocation(FMath::Lerp(T.GetLocation(),Authored.GetLocation(),RecordedWeight));
                    // Advance the slide during the transition so the flaring
                    // shoulder clears the inner edge of the forearm casting.
                    const float Stroke=4*RecordedWeight*(1-RecordedWeight);
                    T.AddToTranslation(Collar.TransformVector(FVector(0,180*Stroke,0)));
                }
                else T.BlendWith(Authored,RecordedWeight);
            }
            if(DrillFold>0)
            {
                // Pivot outward around the left cuff before swinging the point
                // back. Keep the drill intact and share this pose with the skin.
                const auto& Fore=F.Parts.FindChecked("ForeL").Mesh->GetComponentTransform();
                const auto Q=Fore.GetRotation()*FRotator(0,90,0).Quaternion();
                const auto Body=F.Parts.FindChecked("Body").Mesh->GetComponentQuat()*FRotator(0,90,0).Quaternion();
                const FVector Hinge=Fore.GetLocation()+Q.RotateVector(FVector(210,-1250,-1120)*F.Scale)
                    +Body.RotateVector(FVector(0,-820,-80)*F.Scale);
                const FVector Out=Body.RotateVector(FVector(-.82,-.62,.28).GetSafeNormal());
                const auto Turn=FQuat::FindBetweenNormals(T.GetUnitAxis(EAxis::X),Out);
                const float SwingOut=FMath::SmoothStep(.18f,1.f,DrillFold);
                T.SetRotation((FQuat::Slerp(FQuat::Identity,Turn,SwingOut)*T.GetRotation()).GetNormalized());
                T.SetLocation(FMath::Lerp(T.GetLocation(),Hinge,DrillFold)
                    +Body.RotateVector(FVector(400,-1200,0)*F.Scale)*(4*DrillFold*(1-DrillFold)));
            }
            if(F.Biped.bCutThisFrame)
            {
                // Use the extended bit at this pose, not the previous frame's fitting.
                F.Biped.bCutThisFrame=false;
                const FVector Axis=T.GetRotation().GetForwardVector();
                const FVector Hub=T.GetTranslation();
                FVector Tip=T.TransformPosition(FVector(DrillAssembly.LengthCm(),0,0));
                if(Drilling==2)Debris(Tip,-Axis+FVector::UpVector,440,true);
                else if(FMath::Min(Hub.Z,Tip.Z)<=0&&FMath::Max(Hub.Z,Tip.Z)>0)
                {
                    Tip=FMath::Lerp(Hub,Tip,Hub.Z/(Hub.Z-Tip.Z));
                    Debris(Tip,FVector::UpVector,440,true);
                }
            }
        }
        M->SetWorldTransform(T);
    }
    LeftGauntlet.Fold(F.Parts.FindChecked("ForeL").Mesh->GetComponentTransform(),Fittings[0]->GetComponentTransform(),
        DrillFold,DrillFold>0&&!K[1]&&!Arms->bSpent,Interior);
    DressWhite(Kit,Interior);
    // OwnerNoSee excludes shadow passes too. Enable hidden casting only after
    // equipment visibility is resolved, or unmounted modules cast ghost shadows.
    const auto OpticMask=[Interior](UPrimitiveComponent* Piece,bool Attached)
    {
        const bool Obscured=Interior&&Attached&&Piece->IsVisible()&&!Piece->bHiddenInGame;
        Piece->SetCastHiddenShadow(Obscured);
        Piece->SetOwnerNoSee(Obscured);
    };
    for(const auto& Pair:F.Parts) OpticMask(Pair.Value.Mesh.Get(),!Pair.Value.Detached);
    OpticMask(Arms->Receiver.Get(),true);
    OpticMask(Arms->Rotor.Get(),true);
    OpticMask(Breaker,true);
    const auto& GripArm=F.Parts.FindChecked("ForeR");
    for(USceneComponent* Child:GripArm.Mesh->GetAttachChildren())
        if(auto* Part=Cast<UProceduralMeshComponent>(Child))OpticMask(Part,!GripArm.Detached);
    for(int i=0;i<HammerIndex;i++)
    {
        const bool Loose=(i==0&&!ThrowV.IsNearlyZero())||(i==1&&Barrier)||F.Parts.FindChecked(FittingMount[i]).Detached;
        OpticMask(Fittings[i].Get(),!Loose);
        if(i==1)OpticMask(ShieldHinge.Get(),!Loose);
    }
    for(int i=0;i<3;i++)
    {
        auto* L=WorkLights[i].Get();
        const FVector Offset=i==0?FVector(4800,-4200,9420):i==1?FVector(-3700,5200,7300):FVector(-5200,-3700,4400);
        L->SetActorLocation(F.Base+FRotator(0,F.Yaw,0).RotateVector(Offset)+(bBay?CantonBay::StageOffset:FVector::ZeroVector));
        static const float Studio[]={27400000.f,9600000.f,23500000.f};
        static const float Field[]={820000.f,560000.f,3280000.f};
        L->GetLightComponent()->SetIntensity(bBay?Studio[i]:Field[i]);
    }
    // Only the cage receives these lights. The firing flash and low-hull alarm
    // keep their local timing without adding another light to the city.
    const float HealthRatio=F.Hull()/FMath::Max(1.f,F.Sections.FindChecked("Body").Max);
    const float Low=FMath::Clamp((.45f-HealthRatio)*2.5f,0.f,1.f);
    const float Pulse=bReduced?.17f*Low:Low*(.4f+.24f*FMath::Sin(Elapsed*8.f))+
        FMath::Clamp(F.Recoil+F.Cannon+MuzzleTime*10.f,0.f,1.f)*1.75f;
    // The side rails sit 1.4–2.1 m forward and outboard of the optic.
    // Put the sources alongside the dash to illuminate its recessed buttons.
    static const FVector Local[]={{74,-95,41},{63,0,-46},{74,95,29}};
    const float Candelas[]={21.f,8.f,17.f+Pulse*5.f};
    for(int i=0;i<3;i++)
    {
        auto* L=WorkLights[3+i].Get();
        if(!Interior){L->GetLightComponent()->SetIntensity(0);continue;}
        if(i==2)
            L->GetLightComponent()->SetLightColor(FMath::Lerp(FLinearColor(.73f,.81f,1.f),FLinearColor(1.f,.23f,.065f),FMath::Min(1.f,Pulse)));
        L->SetActorLocation(Lens->GetComponentTransform().TransformPositionNoScale(Local[i]));
        L->GetLightComponent()->SetIntensity(Candelas[i]);
    }
}
void ACantonPilot::Deploy(APlayerController* PC)
{
    if(Arms->Build.Error){Cue(Sfx::UiError,.25f);return;}
    FString Code;
    for(int v:Arms->Build.Slot)Code+=TCHAR('0'+v);
    if(!TrialActive())
    {
        GConfig->SetString(TEXT("Workshop"),TEXT("Assembly"),*Code,GGameUserSettingsIni);
        GConfig->Flush(false,GGameUserSettingsIni);
    }
    bBay=false;
    // A launch click belongs to the workshop until release. In particular
    // the rocket loadout polls held fire immediately after deployment.
    bDeckConsumed=PC->IsInputKeyDown(EKeys::LeftMouseButton);
    // The hangar and combat share one map. Restore the sun before capturing
    // the outdoor sky, and before adding channel-isolated lights to the rig.
    UDirectionalLightComponent* Sunlight=nullptr;
    USkyLightComponent* Skylight=nullptr;
    for(TActorIterator<ADirectionalLight> Sun(GetWorld());Sun;++Sun)
    {
        // The cockpit sees both the -Y arcade and the -X returns. At 53
        // degrees the two faces receive nearly equal light. Favour the
        // arcade and leave the returns to the sky and reflected street.
        Sun->SetActorRotation(FRotator(-41.f,70.f,0.f));
        auto* Key=CastChecked<UDirectionalLightComponent>(Sun->GetLightComponent());
        Sunlight=Key;
        Key->SetAtmosphereSunLight(true);
        Key->SetLightColor(FLinearColor(1.f,.953f,.884f));
        Key->SetIntensity(12.8f);
        Key->SetLightSourceAngle(.68f);
        Key->SetCastShadows(true);
        // Use a short ray at the scale of a window recess. A screen-sized
        // trace grows to several metres when the observer moves to the roof.
        Key->ContactShadowLengthInWS=true;
        Key->ContactShadowLength=48.f;
        Key->ContactShadowCastingIntensity=.74f;
        // The visible cloud layer should also modulate the direct beam.
        // Bound the projection to the district around the moving camera.
        Key->bCastCloudShadows=true;
        Key->CloudShadowExtent=3.f;
        Key->CloudShadowStrength=.58f;
        Key->CloudShadowOnSurfaceStrength=.66f;
        Key->CloudShadowOnAtmosphereStrength=.32f;
        Key->MarkRenderStateDirty();
    }
    for(TActorIterator<ASkyAtmosphere> Sky(GetWorld());Sky;++Sky)
    {
        auto* Air=Sky->GetComponent();
        Air->SetMobility(EComponentMobility::Movable);
        Air->SetSkyLuminanceFactor(FLinearColor(.91f,.954f,1.f));
    }
    for(TActorIterator<AExponentialHeightFog> Actor(GetWorld());Actor;++Actor)
    {
        auto* Fog=Actor->GetComponent();
        // Keep the nearest block clear, build aerial perspective past it.
        Fog->SetFogDensity(.023f);
        Fog->SetFogHeightFalloff(.17f);
        Fog->SetStartDistance(7600.f);
        Fog->SetFogInscatteringColor(FLinearColor(.54f,.641f,.753f));
        Fog->SetVolumetricFog(true);
        Fog->SetVolumetricFogDistance(48000.f);
    }
    auto* Cloud=NewObject<UVolumetricCloudComponent>(this);
    Cloud->SetMobility(EComponentMobility::Movable);
    UMaterialInterface* CloudCover=LoadObject<UMaterialInterface>(nullptr,
        TEXT("/Engine/EngineSky/VolumetricClouds/m_SimpleVolumetricCloud_Inst.m_SimpleVolumetricCloud_Inst"));
    if(ensureAlwaysMsgf(CloudCover,TEXT("Missing cooked volumetric cloud material")))Cloud->SetMaterial(CloudCover);
    Cloud->SetLayerBottomAltitude(1.07f);
    Cloud->SetLayerHeight(4.45f);
    Cloud->SetViewSampleCountScale(.82f);
    Cloud->SetReflectionViewSampleCountScale(.72f);
    Cloud->RegisterComponent();
    for(TActorIterator<ASkyLight> Sky(GetWorld());Sky;++Sky)
    {
        auto* Fill=Sky->GetLightComponent();
        Skylight=Fill;
        // The live capture already has the sun colour. Applying a second
        // warm gel here turned the window and shadow reflections beige.
        Fill->SetIntensity(2.28f);
        Fill->SetLightColor(FLinearColor(1.f,.99f,.976f));
    }
    if(ensureAlways(Sunlight&&Skylight))
    {
        const FRotator SunAngles=Sunlight->GetComponentRotation();
        UE_LOG(LogTemp,Display,TEXT("Canton daylight sun=%.1f elevation=%.1f yaw=%.1f sky=%.2f clouds=%s contactCm=%.1f cloudShadow=%d"),
            Sunlight->Intensity,-SunAngles.Pitch,SunAngles.Yaw,Skylight->Intensity,*GetNameSafe(Cloud->GetMaterial()),
            Sunlight->ContactShadowLength,int32(Sunlight->bCastCloudShadows));
    }
    // Soft reflected light on both machines. Restrict this to channel 1 so
    // window lights, road reflections and the distant city remain independent.
    // The three moving studio lamps also follow the pilot in the field.
    // Without isolation their unshadowed blue rim follows him across walls.
    for(int32 i=0;i<3;++i)
        CastChecked<UPointLightComponent>(WorkLights[i]->GetLightComponent())->SetLightingChannels(false,true,false);
    for(auto* Rig:{&Frame(),&Battle->Rival->Frame()})
        for(const auto& Pair:Rig->Parts)Pair.Value.Mesh->SetLightingChannels(true,true,false);
    for(int i=0;i<CabinIndex;i++)Fittings[i]->SetLightingChannels(true,true,false);
    ShieldHinge->SetLightingChannels(true,true,false);
    Arms->Receiver->SetLightingChannels(true,true,false);
    Arms->Rotor->SetLightingChannels(true,true,false);
    for(int i=0;i<2;i++)
    {
        auto* Bounce=GetWorld()->SpawnActor<ADirectionalLight>();
        auto* Source=CastChecked<UDirectionalLightComponent>(Bounce->GetLightComponent());
        Source->SetMobility(EComponentMobility::Movable);
        Source->SetLightingChannels(false,true,false);
        Source->SetCastShadows(false);
        Source->SetAtmosphereSunLight(false);
        Source->SetVolumetricScatteringIntensity(0.f);
        Source->SetLightSourceAngle(i?7.f:4.f);
        Source->SetLightColor(i?FLinearColor(.79f,.85f,1.f):FLinearColor(.33f,.73f,1.f));
        Source->SetIntensity(i?2.1f:3.2f);
        Bounce->SetActorRotation(FRotator(i?-31.f:-17.f,Yaw+(i?32.f:145.f),0));
    }
    PreviewChoice=INDEX_NONE;
    if(Gantry){Gantry->DestroyComponent();Gantry=nullptr;}
    SetAssemblyView(Arms->Build);
    for(auto& Part:Battle->Rival->Frame().Parts)Part.Value.Mesh->SetHiddenInGame(false);
    SetPilotInputMode(PC,false);
    Armor->Configure(Arms->Build);
    Drive->ResetRange();
    Arms->Selected=Arms->Build.Slot[0]?EMechAction::Rocket:EMechAction::Pulse;
    Lens->SetFieldOfView(80);
    Camera();
    Cue(Sfx::Deploy,.40f,GetWorld()->URL.HasOption(TEXT("Rematch"))?1.06f:1.f);
    UE_LOG(LogTemp,Display,TEXT("Deploy %s range=%.0f"),*Code,Drive->RangeLeft);
}
void ACantonPilot::BayInput(APlayerController* PC,float Dt)
{
    if(!bReady&&GetWorld()->URL.HasOption(TEXT("Rematch")))
    {
        Deploy(PC);
        return;
    }
    auto Key=[&](FKey K){return PC->WasInputKeyJustPressed(K);};
    int Width=0,Height=0;
    PC->GetViewportSize(Width,Height);
    const float S=FMath::Max(.01f,FMath::Min(Width/1560.f,Height/900.f));
    const CantonBay::FLayout Layout{float(Width),float(Height),S};
    float MX=0,MY=0;
    const bool Pointer=PC->GetMousePosition(MX,MY);
    const bool Click=Pointer&&Key(EKeys::LeftMouseButton);
    const bool Right=PC->IsInputKeyDown(EKeys::RightMouseButton);
    auto Over=[&](CantonBay::FRect Box){return Pointer&&Box.Contains(MX,MY);};
    auto ResetView=[&]()
    {
        bInspect=false;
        BayZoom=1;
        Orbit=32;
    };
    auto Inspect=[&]()
    {
        if(bInspect){ResetView();return;}
        static constexpr float Angles[6]={57,-44,54,16,30,18};
        bInspect=true;
        BayZoom=1;
        Orbit=Angles[Row];
    };
    auto Focus=[&](int Index)
    {
        if(Row==Index)Inspect();
        else
        {
            Row=Index;
            if(bInspect)ResetView();
        }
        Cue(Sfx::UiSelect,.16f);
    };

    const auto LastPreview=DisplayBuild();
    PreviewChoice=INDEX_NONE;
    int Delta=int(Key(EKeys::Right)||Key(EKeys::D))-int(Key(EKeys::Left)||Key(EKeys::A));
    const int Vertical=int(Key(EKeys::Down)||Key(EKeys::S))-int(Key(EKeys::Up)||Key(EKeys::W));
    if(Vertical)Focus((Row+Vertical+6)%6);
    if(Key(EKeys::I)||(Click&&Over(Layout.Inspect()))){Inspect();Cue(Sfx::UiSelect,.16f);}
    if(Key(EKeys::Home)||Key(EKeys::Escape)){ResetView();Cue(Sfx::UiSelect,.16f,.88f);}

    int Preset=Key(EKeys::Tab)?(PresetIndex+1)%3:INDEX_NONE;
    if(Click)
    {
        for(int I=0;I<3;++I)if(Over(Layout.Preset(I)))Preset=I;
        for(int I=0;I<6;++I)
        {
            const auto Box=Layout.Slot(I);
            if(!Over(Box))continue;
            if(MX<Box.X+34*S||MX>=Box.X+Box.W-34*S)
            {
                Row=I;
                Delta=MX<Box.X+34*S?-1:1;
            }
            else Focus(I);
            break;
        }
    }
    const bool InStudio=Pointer&&MX>432*S&&MX<Width-386*S&&MY>86*S&&MY<Height-130*S&&!Over(Layout.Inspect());
    if(Click&&InStudio)
    {
        const auto* State=PC->PlayerInput?PC->PlayerInput->GetKeyState(EKeys::LeftMouseButton):nullptr;
        const bool DoubleClick=State&&!State->EventCounts[IE_DoubleClick].IsEmpty()&&
            FVector2D::Distance(FVector2D(MX,MY),BayGrab)<FMath::Max(6.f,6*S);
        BayGrab=FVector2D(MX,MY);
        bBayDragging=!DoubleClick;
        if(DoubleClick)ResetView();
    }
    if(bBayDragging&&!PC->IsInputKeyDown(EKeys::LeftMouseButton))
    {
        bBayDragging=false;
        const FVector2D CursorPos(MX,MY);
        if(InStudio&&FVector2D::Distance(CursorPos,BayGrab)<6*S)
        {
            FHitResult Pick;
            FVector Origin,Ray;
            if(PC->DeprojectScreenPositionToWorld(MX,MY,Origin,Ray))
            {
                FName Picked=NAME_None;
                double Nearest=200000.;
                if(PC->GetHitResultAtScreenPosition(CursorPos,ECC_Visibility,true,Pick))
                {
                    Nearest=FVector::Distance(Origin,Pick.ImpactPoint);
                    if(Pick.GetActor()==this&&Pick.GetComponent()&&!Pick.GetComponent()->ComponentTags.IsEmpty())
                        Picked=Pick.GetComponent()->ComponentTags[0];
                }
                static_assert(UE_ARRAY_COUNT(FittingMount)==HammerIndex);
                for(int I=0;I<HammerIndex;++I)PickFitting(Fittings[I],FittingMount[I],Origin,Ray,Nearest,Picked);
                PickFitting(ShieldHinge,FittingMount[1],Origin,Ray,Nearest,Picked);
                if(Frame().Parts.Contains(Picked))Focus(CantonBay::SlotFor(Picked));
            }
        }
    }
    auto& Equipped=Arms->Build;
    if(Preset!=INDEX_NONE)
    {
        PresetIndex=Preset;
        Equipped.Preset(Preset);
        ResetView();
        Assemble();
        Cue(Sfx::Latch,.33f,.90f);
    }
    else if(Delta)
    {
        Equipped.Slot[Row]=(Equipped.Slot[Row]+Delta+Equipped.Options(Row))%Equipped.Options(Row);
        Assemble();
        Cue(Sfx::Latch,.30f);
    }
    else if(!bBayDragging&&!Right&&!Vertical)
    {
        for(int I=0;I<Equipped.Options(Row);++I)
        {
            if(!Over(Layout.Choice(I))||I==Equipped.Slot[Row])continue;
            if(Click)
            {
                Equipped.Slot[Row]=I;
                Assemble();
                Cue(Sfx::Latch,.30f);
            }
            else PreviewChoice=I;
            break;
        }
    }
    if(Key(EKeys::Enter)||(Click&&Over(Layout.Launch())))
    {
        Deploy(PC);
        if(!bBay)return;
    }
    const auto Visible=DisplayBuild();
    if(FMemory::Memcmp(Visible.Slot,LastPreview.Slot,sizeof(Visible.Slot))!=0)
    {
        if(PreviewChoice!=INDEX_NONE)Cue(Sfx::UiSelect,.12f,1.1f);
        SetAssemblyView(Visible);
    }

    float DX=0,DY=0;
    PC->GetInputMouseDelta(DX,DY);
    Orbit+=Dt*48*(PC->IsInputKeyDown(EKeys::E)-PC->IsInputKeyDown(EKeys::Q));
    if(Right||bBayDragging)Orbit+=DX*.28f;
    BayZoom=FMath::Clamp(BayZoom+.08f*(Key(EKeys::MouseScrollDown)-Key(EKeys::MouseScrollUp)),.68f,1.35f);

    const auto& F=Frame();
    FVector Center=F.Base+CantonBay::StageOffset+FVector(0,0,3620*F.Scale);
    float Distance=20400*F.Scale;
    const FRotator View(bInspect?7.f:2.5f,F.Yaw+Orbit,0);
    if(bInspect)
    {
        static const FName Mount[]={"Rifle","ForeL","Gun","Skull","Body","CalfL"};
        static constexpr float Reach[]={10500,14600,13300,6700,11500,11700};
        const auto* K=Visible.Slot;
        const UPrimitiveComponent* Part=F.Parts.FindChecked(Mount[Row]).Mesh.Get();
        if(Row==0&&K[0])Part=Fittings[2].Get();
        if(Row==1)Part=Fittings[K[1]].Get();
        if(Row==2&&K[2])Part=Fittings[5+(K[2]-1)*2].Get();
        Center=Part->Bounds.Origin;
        if(Row==5)Center=(Center+F.Parts.FindChecked("CalfR").Mesh->Bounds.Origin)*.5;
        Distance=Reach[Row]*F.Scale;
    }
    else
    {
        // Keep the long auger clear of the status column as the frame turns.
        // Pan only across the lens to keep the selected orbit and target scale.
        const FVector Across=FRotator(0,View.Yaw-90,0).Vector();
        double Pan=-340*F.Scale;
        if(Visible.Slot[1]==0)
        {
            const auto* Drill=Fittings[0].Get();
            const auto Bounds=Drill->CalcBounds(FTransform::Identity);
            const FVector Tip=Drill->GetComponentTransform().TransformPosition(FVector(Bounds.Origin.X+Bounds.BoxExtent.X,0,0));
            // The light chassis also carries a swept pair of rear fins.
            Pan+=(Visible.Slot[4]==2?.29:.37)*FVector::DotProduct(Tip-Center,Across);
        }
        Center+=Across*Pan;
    }
    const float Aspect=FMath::Max(.1f,Width/float(FMath::Max(Height,1)));
    // Keep the vertical framing stable on ultrawide screens without orbiting outside the bay.
    const float Range=FMath::Min(20400.f,Distance*BayZoom);
    const bool WideKit=Visible.Slot[1]==0&&Visible.Slot[4]==2;
    const float HalfWidth=Distance*BayZoom*(bInspect?.555f:WideKit?.65f:.577f)*FMath::Max(1.f,Aspect/1.77778f);
    Lens->SetFieldOfView(2.f*FMath::RadiansToDegrees(FMath::Atan(HalfWidth/Range)));
    const FVector Eye=Center+View.Vector()*Range;
    Lens->SetWorldLocationAndRotation(Eye,(Center-Eye).Rotation());
}
