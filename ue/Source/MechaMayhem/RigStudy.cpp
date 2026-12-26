#include "CantonBattle.h"
#if !UE_BUILD_SHIPPING
#include "Animation/AnimSequence.h"
#include "Camera/CameraComponent.h"
#include "Components/SkeletalMeshComponent.h"
#include "Components/DirectionalLightComponent.h"
#include "Components/PoseableMeshComponent.h"
#include "ProceduralMeshComponent.h"
#include "Components/StaticMeshComponent.h"
#include "Engine/SkeletalMesh.h"
#include "Engine/StaticMesh.h"
#include "GameFramework/HUD.h"
#include "HAL/FileManager.h"
#include "Misc/CommandLine.h"
#include "Misc/FileHelper.h"
#include "Misc/Paths.h"
#include "Materials/MaterialInstanceDynamic.h"
#include "UnrealClient.h"

// Standalone development turntable: one submitted image per source frame, no game clock drift.
void RecordCantonRig(ACantonPilot& Pilot,ACantonCommander& PC,UCameraComponent& Camera,const FString& Clip)
{
    static TWeakObjectPtr<USkeletalMeshComponent> Component;
    static TWeakObjectPtr<UPoseableMeshComponent> OpenSkin;
    static TWeakObjectPtr<UProceduralMeshComponent> Cutter;
    static TWeakObjectPtr<UStaticMeshComponent> Receiver;
    static FDrillAssembly Assembly;
    static TArray<FString> Width;
    static int32 Index=-30;
    static TArray<FString> Views;
    static FString Folder;
    static int32 Count=0;
    static bool White=false;
    static float Rate=0;
    const FVector Origin(0,0,285000);
    if(!Component.IsValid())
    {
        White=Clip==TEXT("Rush")||Clip==TEXT("Turn")||Clip==TEXT("Fall")||Clip==TEXT("Bore");
        Rate=White&&Clip!=TEXT("Turn")&&Clip!=TEXT("Fall")?24:30;
        const FString Asset=White?TEXT("/Game/ZH01/White/SK_White"):TEXT("/Game/ZH01/Armor/SK_Shell");
        const FString Motion=White?(Clip==TEXT("Rush")?Asset+TEXT("_Anim"):TEXT("/Game/ZH01/White/Motion/")+Clip):Asset+TEXT("_Anim_")+Clip;
        auto* Mesh=LoadObject<USkeletalMesh>(nullptr,*Asset);
        auto* Take=LoadObject<UAnimSequence>(nullptr,*Motion);
        if(!Mesh||!Take||!Mesh->GetSkeleton()||Take->GetSkeleton()!=Mesh->GetSkeleton())
        {
            UE_LOG(LogTemp,Fatal,TEXT("Study missing or incompatible rig %s"),*Motion);
            return;
        }
        Count=FMath::RoundToInt(Take->GetPlayLength()*Rate)+1;
        FString Name=Clip;
        FParse::Value(FCommandLine::Get(),TEXT("RigTake="),Name);
        Folder=FPaths::ConvertRelativePathToFull(FPaths::ProjectSavedDir()/TEXT("Screenshots/Migration")/FPaths::MakeValidFileName(Name));
        IFileManager::Get().MakeDirectory(*Folder,true);
        if(Clip==TEXT("Rush")||Clip==TEXT("Bore"))
        {
            const FString Track=FPaths::ProjectContentDir()/TEXT("Fabrication")/(Clip+TEXT("Camera.csv"));
            if(!FFileHelper::LoadFileToStringArray(Views,*Track)||Views.Num()!=Count)
            {
                UE_LOG(LogTemp,Fatal,TEXT("Study lost its original camera track %s"),*Track);
                return;
            }
        }
        auto* Rig=NewObject<USkeletalMeshComponent>(&Pilot);
        Pilot.AddInstanceComponent(Rig);
        Rig->SetCollisionEnabled(ECollisionEnabled::NoCollision);
        Rig->SetSkeletalMeshAsset(Mesh);
        Rig->bEnableUpdateRateOptimizations=false;
        Rig->VisibilityBasedAnimTickOption=EVisibilityBasedAnimTickOption::AlwaysTickPoseAndRefreshBones;
        Rig->RegisterComponent();
        Rig->SetWorldTransform(FTransform(FQuat::Identity,Origin,FVector(White?1.:10.)));
        Rig->SetAnimationMode(EAnimationMode::AnimationSingleNode);
        Rig->SetAnimation(Take);
        Rig->Stop();
        Rig->SetBoundsScale(10);
        Component=Rig;
        if(Clip==TEXT("Turn")||Clip==TEXT("Fall")||Clip==TEXT("Bore"))
        {
            auto* Rifle=NewObject<UStaticMeshComponent>(&Pilot);
            Rifle->SetStaticMesh(LoadObject<UStaticMesh>(nullptr,TEXT("/Game/ZH01/Meshes/ZH01_SM_ZH_Rifle")));
            Rifle->SetCollisionEnabled(ECollisionEnabled::NoCollision);
            Rifle->RegisterComponent();
            Receiver=Rifle;
        }
        if(Clip==TEXT("Bore"))
        {
            if(!FFileHelper::LoadFileToStringArray(Width,*(FPaths::ProjectContentDir()/TEXT("Fabrication/BoreWidth.csv")))||Width.Num()!=Count)
                UE_LOG(LogTemp,Fatal,TEXT("Bore shape keys missing"));
            Rig->SetVisibility(false);
            auto* Shell=NewObject<UPoseableMeshComponent>(&Pilot);
            Shell->SetSkinnedAssetAndUpdate(Mesh);
            Shell->SetCollisionEnabled(ECollisionEnabled::NoCollision);
            Shell->SetBoundsScale(16);
            Shell->RegisterComponent();
            Shell->SetWorldTransform(Rig->GetComponentTransform());
            OpenSkin=Shell;
            auto* Steel=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/Finish/Materials/M_Fittings"));
            auto* Glow=UMaterialInstanceDynamic::Create(Steel,&Pilot);
            Glow->SetScalarParameterValue(TEXT("Glow"),5.f);
            auto* Tool=NewObject<UProceduralMeshComponent>(&Pilot);
            Tool->SetCollisionEnabled(ECollisionEnabled::NoCollision);
            Tool->RegisterComponent();
            Assembly.Build(*Tool,Steel,Glow);
            Cutter=Tool;
        }
        auto* Deck=NewObject<UStaticMeshComponent>(&Pilot);
        Pilot.AddInstanceComponent(Deck);
        Deck->SetStaticMesh(LoadObject<UStaticMesh>(nullptr,TEXT("/Engine/BasicShapes/Cube.Cube")));
        Deck->SetCollisionEnabled(ECollisionEnabled::NoCollision);
        Deck->RegisterComponent();
        auto* Finish=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/ZH01/White/Materials/M_Rigid_White"));
        auto* Paint=UMaterialInstanceDynamic::Create(Finish,&Pilot);
        Paint->SetVectorParameterValue("Paint",FLinearColor(.13f,.22f,.31f));
        Paint->SetScalarParameterValue("Roughness",.82f);
        Paint->SetScalarParameterValue("Metallic",.06f);
        Paint->SetVectorParameterValue("Glow",FLinearColor(.024f,.043f,.064f));
        Deck->SetMaterial(0,Paint);
        Deck->SetWorldTransform(FTransform(FQuat::Identity,Origin+FVector(0,0,Clip==TEXT("Bore")?-15500:-105),FVector(7600,7600,2)));
        for(int32 Side=0;Side<4;++Side)
        {
            auto* Wall=NewObject<UStaticMeshComponent>(&Pilot);
            Pilot.AddInstanceComponent(Wall);
            Wall->SetStaticMesh(Deck->GetStaticMesh());
            Wall->SetCollisionEnabled(ECollisionEnabled::NoCollision);
            Wall->SetMaterial(0,Paint);
            Wall->SetCastShadow(false);
            Wall->RegisterComponent();
            const FRotator Angle(0,90.*Side,0);
            Wall->SetWorldTransform(FTransform(Angle,Origin+FVector(15000,0,0)+Angle.RotateVector(FVector(75000,0,0)),FVector(10,1550,1500)));
        }
        Camera.SetProjectionMode(ECameraProjectionMode::Orthographic);
        Camera.bConstrainAspectRatio=false;
        Camera.bOverrideAspectRatioAxisConstraint=true;
        Camera.AspectRatioAxisConstraint=EAspectRatioAxisConstraint::AspectRatio_MaintainXFOV;
        Camera.SetAspectRatio(1.6f);
        Camera.PostProcessSettings=FPostProcessSettings();
        auto& P=Camera.PostProcessSettings;
        P.bOverride_AutoExposureMethod=true;
        P.AutoExposureMethod=AEM_Manual;
        P.bOverride_AutoExposureApplyPhysicalCameraExposure=true;
        P.AutoExposureApplyPhysicalCameraExposure=false;
        P.bOverride_AutoExposureBias=true;
        P.AutoExposureBias=-.87f;
        P.bOverride_VignetteIntensity=true;
        P.VignetteIntensity=0;
        auto Light=[&](FRotator Angle,float Lux,bool Shadows)
        {
            auto* L=NewObject<UDirectionalLightComponent>(&Pilot);
            Pilot.AddInstanceComponent(L);
            L->SetMobility(EComponentMobility::Movable);
            L->SetWorldRotation(Angle);
            L->SetCastShadows(Shadows);
            L->SetIntensity(Lux);
            L->RegisterComponent();
        };
        Light(FRotator(-48,-120,0),9,true);
        Light(FRotator(-23,48,0),6,false);
        Light(FRotator(-15,-20,0),5,false);
        Light(FRotator(23,145,0),3,false);
        Camera.bAutoCalculateOrthoPlanes=false;
        Camera.OrthoNearClipPlane=1;
        Camera.OrthoFarClipPlane=230000;
        Camera.PostProcessSettings.bOverride_MotionBlurAmount=true;
        Camera.PostProcessSettings.MotionBlurAmount=0;
        PC.bShowMouseCursor=false;
        if(auto* HUD=PC.GetHUD())HUD->bShowHUD=false;
        UE_LOG(LogTemp,Display,TEXT("Study start %s frames=%d bones=%d slots=%d"),*Motion,Count,Rig->GetNumBones(),Rig->GetNumMaterials());
    }
    if(Index>=Count)
    {
        UE_LOG(LogTemp,Display,TEXT("Study complete %s frames=%d"),*Clip,Count);
        PC.ConsoleCommand(TEXT("quit"));
        return;
    }
    const int32 Frame=FMath::Max(Index,0);
    auto* Rig=Component.Get();
    Rig->SetPosition(Frame/Rate,false);
    Rig->TickAnimation(0,false);
    Rig->RefreshBoneTransforms();
    if(Receiver.IsValid())Receiver->SetWorldTransform(Rig->GetSocketTransform("ForeR"));
    if(OpenSkin.IsValid())
    {
        OpenSkin->CopyPoseFromSkeletalComponent(Rig);
        OpenSkin->BoneSpaceTransforms[Rig->GetBoneIndex("Bearing")].SetScale3D(FVector::ZeroVector);
        OpenSkin->MarkRefreshTransformDirty();
        OpenSkin->RefreshBoneTransforms();
        Assembly.Deploy(*Cutter.Get(),FCString::Atof(*Width[Frame]));
        Cutter->SetWorldTransform(Rig->GetSocketTransform("Bearing"));
        if(Index>=0)
        {
            double Radius=0;
            const auto& V=Cutter->GetProcMeshSection(0)->ProcVertexBuffer;
            for(const auto& Vertex:V) Radius=FMath::Max(Radius,FVector2D(Vertex.Position.Y,Vertex.Position.Z).Size());
            UE_LOG(LogTemp,Display,TEXT("Study flare %d %.7f %.4f %.4f"),Index,Assembly.Flare(),Radius,Assembly.LengthCm());
        }
    }
    if(!Views.IsEmpty())
    {
        TArray<FString> Fields;
        Views[Frame].ParseIntoArray(Fields,TEXT(","),false);
        check(Fields.Num()==17);
        const auto At=[&](int32 K){return FCString::Atod(*Fields[K]);};
        const FVector View(At(3),-At(7),At(11));
        const FVector Forward(-At(2),At(6),-At(10));
        const FVector Up(At(1),-At(5),At(9));
        Camera.SetOrthoWidth(At(16));
        Camera.SetWorldLocationAndRotation(Origin+View,FRotationMatrix::MakeFromXZ(Forward,Up).Rotator());
    }
    else
    {
        const FVector Eye=White?FVector(13500,36000,7200):FVector(13000,34000,8050);
        const FVector Hip=Rig->GetSocketLocation(White?TEXT("Basin"):TEXT("Pelvis"));
        const FVector Aim=White?Hip+FVector(0,0,4480):Hip+FVector(0,0,320);
        Camera.SetOrthoWidth(White?21900:18900);
        Camera.SetWorldLocationAndRotation(Aim+Eye,(-Eye).Rotation());
    }
    if(Index>=0)
    {
        for(int32 J=0;J<Rig->GetNumBones();++J)
        {
            const auto& Pose=Rig->GetComponentSpaceTransforms()[J];
            const auto P=Pose.GetLocation();
            const auto Q=Pose.GetRotation();
            const auto S=Pose.GetScale3D();
            UE_LOG(LogTemp,Display,TEXT("Study bone %d %s %.6f %.6f %.6f %.9f %.9f %.9f %.9f %.7f %.7f %.7f"),
                Index,*Rig->GetBoneName(J).ToString(),P.X,P.Y,P.Z,Q.X,Q.Y,Q.Z,Q.W,S.X,S.Y,S.Z);
        }
        if(FParse::Param(FCommandLine::Get(),TEXT("TrialStills")))
            FScreenshotRequest::RequestScreenshot(Folder/FString::Printf(TEXT("Frame-%04d.png"),Index),false,false);
    }
    ++Index;
}
#endif
