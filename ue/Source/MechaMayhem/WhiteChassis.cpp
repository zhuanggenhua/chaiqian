#include "CantonBattle.h"
#include "Animation/AnimSequence.h"
#include "Animation/AnimSingleNodeInstance.h"
#include "Components/SkeletalMeshComponent.h"
#include "Components/PoseableMeshComponent.h"
#include "Components/StaticMeshComponent.h"
#include "Engine/SkeletalMesh.h"
#include "Rendering/SkeletalMeshRenderData.h"
#include "Materials/MaterialInterface.h"
#include "ProceduralMeshComponent.h"
#include "Misc/FileHelper.h"
#include "Misc/Paths.h"

// One source of authored poses. The visible skin and gameplay hit shapes use
// the same sample, including the substeps taken during a slow impact frame.
void ACantonPilot::BindWhite()
{
    USkeletalMesh* Mesh=LoadObject<USkeletalMesh>(nullptr,TEXT("/Game/ZH01/White/SK_White"));
    UAnimSequence* Take=LoadObject<UAnimSequence>(nullptr,TEXT("/Game/ZH01/White/SK_White_Anim"));
    if(!Mesh||!Take||Mesh->GetSkeleton()!=Take->GetSkeleton()||!FMath::IsNearlyEqual(Take->GetPlayLength(),266.f/24,.0001f))
    {
        UE_LOG(LogTemp,Fatal,TEXT("Missing or incompatible ZH01 white chassis / Rush take"));
        return;
    }
    WhiteMotion.Add("Rush",Take);
    for(FName Clip:{FName("Turn"),FName("Bore"),FName("Fall")})
    {
        const FString Path=TEXT("/Game/ZH01/White/Motion/")+Clip.ToString();
        auto* Sequence=LoadObject<UAnimSequence>(nullptr,*Path);
        if(!Sequence||Sequence->GetSkeleton()!=Mesh->GetSkeleton())
            UE_LOG(LogTemp,Fatal,TEXT("Incompatible white motion %s"),*Path);
        WhiteMotion.Add(Clip,Sequence);
    }
    TArray<FString> Keys;
    if(!FFileHelper::LoadFileToStringArray(Keys,*(FPaths::ProjectContentDir()/TEXT("Fabrication/BoreWidth.csv")))||Keys.Num()!=241)
        UE_LOG(LogTemp,Fatal,TEXT("Missing Bore flare shape keys"));
    for(const auto& Key:Keys)BoreWidth.Add(FCString::Atof(*Key));
    WhiteSource=NewObject<USkeletalMeshComponent>(this);
    WhiteSource->SetCollisionEnabled(ECollisionEnabled::NoCollision);
    WhiteSource->SetSkeletalMeshAsset(Mesh);
    WhiteSource->SetVisibility(false);
    WhiteSource->SetCastShadow(false);
    WhiteSource->RegisterComponent();
    WhiteSource->SetAnimationMode(EAnimationMode::AnimationSingleNode);
    WhiteSource->SetAnimation(Take);
    WhiteSource->Stop();
    WhiteSource->SetComponentTickEnabled(false);
    WhiteSkin=NewObject<UPoseableMeshComponent>(this);
    WhiteSkin->SetSkinnedAssetAndUpdate(Mesh);
    WhiteSkin->SetCollisionEnabled(ECollisionEnabled::NoCollision);
    WhiteSkin->SetLightingChannels(true,true,false);
    WhiteSkin->SetBoundsScale(3);
    WhiteSkin->RegisterComponent();

    // Every face on this chassis is rigidly skinned and casts opaque, two-sided
    // depth. Keep the 27 surface materials on the visible mesh, submit their
    // original triangles once to VSM with exactly the same pose and transform.
    auto* Depth=LoadObject<USkeletalMesh>(nullptr,TEXT("/Game/ZH01/White/Shadow/SK_White_Shadow"));
    if(!Depth||Depth->GetSkeleton()!=Mesh->GetSkeleton()||
       Mesh->GetRefSkeleton().GetNum()!=Depth->GetRefSkeleton().GetNum()||
       !Depth->GetResourceForRendering()||!Mesh->GetResourceForRendering())
        UE_LOG(LogTemp,Fatal,TEXT("Chassis depth asset is missing or has a different skeleton"));
    const auto& Shape=Mesh->GetResourceForRendering()->LODRenderData[0];
    const auto& DepthShape=Depth->GetResourceForRendering()->LODRenderData[0];
    if(DepthShape.RenderSections.Num()!=1||!DepthShape.RenderSections[0].bCastShadow||
       DepthShape.GetTotalFaces()!=Shape.GetTotalFaces())
        UE_LOG(LogTemp,Fatal,TEXT("Chassis depth sections or triangle count differ"));
    auto* Caster=NewObject<USkeletalMeshComponent>(this,TEXT("WhiteShadow"));
    Caster->SetupAttachment(WhiteSkin);
    Caster->SetCollisionEnabled(ECollisionEnabled::NoCollision);
    Caster->SetGenerateOverlapEvents(false);
    Caster->SetCanEverAffectNavigation(false);
    Caster->SetSkeletalMeshAsset(Depth);
    Caster->SetLeaderPoseComponent(WhiteSkin);
    Caster->SetLightingChannels(true,true,false);
    Caster->bUseAttachParentBound=true;
    Caster->SetCastShadow(true);
    Caster->SetRenderInMainPass(false);
    Caster->SetRenderInDepthPass(false);
    Caster->SetVisibleInRayTracing(false);
    Caster->SetAffectDistanceFieldLighting(false);
    Caster->SetAffectDynamicIndirectLighting(false);
    auto* Surface=Caster->GetMaterial(DepthShape.RenderSections[0].MaterialIndex);
    if(!Surface||!Surface->IsTwoSided()||Surface->GetBlendMode()!=BLEND_Opaque)
        UE_LOG(LogTemp,Fatal,TEXT("Chassis depth must be opaque and two-sided"));
    Caster->RegisterComponent();
    WhiteSkin->SetCastShadow(false);
    UE_LOG(LogTemp,Display,TEXT("Canton chassis depth sections=%d shadows=%d faces=%d depthFaces=%d bones=%d"),
        Shape.RenderSections.Num(),DepthShape.RenderSections.Num(),Shape.GetTotalFaces(),
        DepthShape.GetTotalFaces(),Depth->GetRefSkeleton().GetNum());
    UE_LOG(LogTemp,Display,TEXT("White chassis %s bones=%d slots=%d motion=%s"),*Mesh->GetPathName(),
        WhiteSkin->GetNumBones(),WhiteSkin->GetNumMaterials(),*Take->GetPathName());
}

float ACantonPilot::SampleWhite()
{
    auto& F=Frame();
    const auto& Rig=F.Biped;
    const float Clock=Rig.Draw*104;
    const bool Air=Rig.Hammer.Powered()&&Rig.Strike>0;
    const float Progress=FMath::Clamp((Clock-39)/65.f,0.f,1.f);
    const float N=Air?57+128*Rig.Strike:ReturnedFromRush?266-81*Progress:57*Progress;
    const float Weight=FMath::SmoothStep(26.f,43.f,Clock)*(1-FMath::SmoothStep(.02f,.24f,F.Movement))*
        (1-FMath::SmoothStep(0.f,.12f,F.Fall));
    // Finish drawing into a low lateral guard. Keep the same rig through
    // anticipation, contact and recovery, with no mid-swing pose swap.
    const float DrawMix=1-FMath::SmoothStep(76.f,103.f,Clock);
    const float ReturnMix=1-FMath::SmoothStep(0.f,.25f,Rig.Strike)+FMath::SmoothStep(.74f,1.f,Rig.Strike);
    float Mix=Air?1-Rig.GripAmount():Weight*DrawMix*(ReturnedFromRush?ReturnMix:1.f);
    FName Motion="Rush";
    float Seconds=N/24.f;
    if(!bBay&&Rig.Draw<=0)
    {
        if(F.Fall>0)
        {
            Motion="Fall";
            // A destroyed frame stops at the grounded pose, never the rise.
            const float T=FMath::Clamp(1-F.Fall/2.3f,0.f,F.Hull()>0?1.f:.35f);
            Seconds=T*6;
            Mix=FMath::SmoothStep(0.f,.06f,T)-FMath::SmoothStep(.89f,1.f,T);
        }
        else if(Drilling&&Rig.Drive>0&&!Rig.bShield&&!Arms->bSpent)
        {
            Motion="Bore";
            Seconds=WhiteTime/24;
            Mix=FMath::SmoothStep(5.f,30.f,WhiteTime)-FMath::SmoothStep(213.f,231.f,WhiteTime);
        }
        else if(Rig.JetTime>0)
        {
            Motion="Turn";
            const float T=FMath::Clamp(1-Rig.JetTime/1.08f,0.f,1.f);
            Seconds=(98+75*T)/30;
            Mix=FMath::SmoothStep(0.f,.17f,T)-FMath::SmoothStep(.81f,1.f,T);
        }
    }
    auto* Sequence=WhiteMotion.FindChecked(Motion).Get();
    if(WhiteSource->GetSingleNodeInstance()->GetCurrentAsset()!=Sequence)
    {
        WhiteSource->SetAnimation(Sequence);
        WhiteSource->Stop();
        UE_LOG(LogTemp,Display,TEXT("White gameplay take %s"),*Motion.ToString());
    }
    WhiteSource->SetPosition(Seconds,false);
    WhiteSource->TickAnimation(0,false);
    WhiteSource->RefreshBoneTransforms();
    const FQuat Heading=FRotator(0,F.Yaw,0).Quaternion();
    // Keep the original takeoff/landing and vertical track. Only horizontal
    // travel is owned by the drive, which stops at walls and other machines.
    const FVector Hip=WhiteSource->GetSocketTransform("Basin",RTS_Component).GetTranslation();
    const double Flight=FMath::SmoothStep(78.f,88.f,N)-FMath::SmoothStep(142.f,151.f,N);
    const double X=FMath::Lerp(N<115?0.:29600.,Hip.X,Flight);
    FVector Travel(X,0,0);
    FQuat Alignment=Heading;
    if(Motion=="Turn")
    {
        const auto Local=WhiteSource->GetSocketTransform("Basin",RTS_Component);
        const auto Rotation=Local.GetRotation()*FRotator(0,90,0).Quaternion();
        Alignment=Heading*FRotator(0,-Rotation.Rotator().Yaw,0).Quaternion();
        Travel=FVector::ZeroVector;
    }
    else if(Motion=="Fall")Travel=FVector(-1300*Seconds/6,0,0);
    else if(Motion=="Bore")
    {
        // Base already follows the tunnel. Keep the original joint angles
        // and takeoff, while removing only the authored route.
        const float Depth=FMath::SmoothStep(84.f,123.f,WhiteTime)-FMath::SmoothStep(192.f,216.f,WhiteTime);
        Travel=FVector(Hip.X,Hip.Y,Depth*(Hip.Z+420));
    }
    WhiteSource->SetWorldTransform(FTransform(Alignment,F.Base-Alignment.RotateVector(Travel)*F.Scale,FVector(F.Scale)));
    if(Mix>0)
    {
        for(auto& Pair:F.Parts)
        {
            if(Pair.Key=="Rifle"||Pair.Value.Detached)continue;
            auto* Shape=Pair.Value.Mesh.Get();
            FTransform World=Shape->GetComponentTransform();
            World.BlendWith(WhiteSource->GetSocketTransform(Pair.Key),Mix);
            Shape->SetWorldLocationAndRotation(World.GetLocation(),World.GetRotation());
        }
        // A blend between two rigid chains shortens the line between the
        // anchors. Re-solve the two link lengths, retaining the blended twist.
        for(const auto& Limb:Rig.Side)
        {
            auto Part=[&](FName Id){return F.Parts.FindChecked(Id).Mesh.Get();};
            const auto Intact=[&](FName Id){return !F.Parts.FindChecked(Id).Detached;};
            if(Motion=="Bore"&&Limb.Tool=="Rifle")
            {
                // Keep the firing arm on the diving torso. Layer pitch and
                // recoil on the recorded mount instead of a standing shoulder.
                const float Aim=FMath::SmoothStep(98.f,120.f,WhiteTime)-FMath::SmoothStep(120.f,142.f,WhiteTime);
                auto AimMount=[&](FName Id,float Pitch,float Yaw)
                {
                    if(!Intact(Id))return;
                    auto* Mounted=Part(Id);
                    const FQuat Delta=Heading*FRotator(Pitch*Aim,Yaw*Aim,0).Quaternion()*Heading.Inverse();
                    Mounted->SetWorldRotation(Delta*Mounted->GetComponentQuat());
                };
                AimMount("UpperR",F.ArmLift-7*F.Recoil,F.ArmYaw);
                AimMount("ForeR",F.AimPitch+2*F.Recoil,F.ArmYaw);
                AimMount("Gun",F.AimPitch+6*F.Cannon,0);
            }
            if(Intact(Limb.Fore)&&Intact(Limb.Upper))
                Part(Limb.Fore)->SetWorldLocation(Part(Limb.Upper)->GetComponentTransform().TransformPosition(
                    FRotator(0,90,0).RotateVector(Limb.Humerus)));
            // The receiver and the coupling share their respective elbow pivots.
            if(Intact(Limb.Fore)&&Intact(Limb.Tool)&&(Limb.Tool=="Coupling"||Motion!="Rush"))
                Part(Limb.Tool)->SetWorldTransform(Part(Limb.Fore)->GetComponentTransform());
            if(!Intact(Limb.Thigh)||!Intact(Limb.Shin)||!Intact(Limb.Foot))continue;
            auto* Upper=Part(Limb.Thigh);
            auto* Lower=Part(Limb.Shin);
            const FVector H=Upper->GetComponentLocation(),End=Part(Limb.Foot)->GetComponentLocation();
            const FVector Axis=(End-H).GetSafeNormal();
            const double A=Limb.ThighLength*F.Scale,B=Limb.ShinLength*F.Scale;
            const double Len=FMath::Clamp((End-H).Size(),FMath::Abs(A-B)+.001,A+B-.001);
            const double Along=(A*A-B*B+Len*Len)/(2*Len);
            const FVector Bend=FVector::VectorPlaneProject(Lower->GetComponentLocation()-H,Axis).GetSafeNormal();
            const FVector Knee=H+Axis*Along+Bend*FMath::Sqrt(FMath::Max(0.,A*A-Along*Along));
            auto Align=[](UStaticMeshComponent* PartMesh,const FVector& Bind,const FVector& Aim)
            {
                const FQuat Q=PartMesh->GetComponentQuat();
                const FVector From=Q.RotateVector(FRotator(0,90,0).RotateVector(Bind));
                PartMesh->SetWorldRotation((FQuat::FindBetweenVectors(From,Aim)*Q).GetNormalized());
            };
            Align(Upper,Limb.Femur,Knee-H);
            Lower->SetWorldLocation(Knee);
            Align(Lower,Limb.Tibia,H+Axis*Len-Knee);
            Part(Limb.Foot)->SetWorldLocation(H+Axis*Len);
        }
    }
    return Mix;
}

void ACantonPilot::DressWhite(const FLoadout& Kit,bool Interior)
{
    auto& F=Frame();
    bool Enabled=Kit.Slot[1]==0&&Kit.Slot[2]==0&&Kit.Slot[4]==0&&Kit.Slot[5]==0&&!Arms->bSpent&&ThrowV.IsNearlyZero();
    for(auto& Pair:F.Parts)Enabled&=!Pair.Value.Detached;
    for(auto& Pair:F.Parts)
        if(Pair.Key!="Rifle")Pair.Value.Mesh->SetVisibility(!Enabled);
    Carrier.SetSkin(Enabled,Kit.Slot[0]==0&&!F.Parts.FindChecked("Rifle").Detached);
    // Propagate removal to the shadow child too. OwnerNoSee is deliberately
    // local to the visible skin, so cockpit views still see its cast shadow.
    if(WhiteSkin->IsVisible()!=Enabled)WhiteSkin->SetVisibility(Enabled,true);
    Fittings[HammerIndex]->SetVisibility(!Enabled);
    if(!Enabled)return;
    WhiteSkin->SetOwnerNoSee(Interior);
    const FTransform Base(FRotator(0,F.Yaw,0),F.Parts.FindChecked("Basin").Mesh->GetComponentLocation(),FVector(F.Scale));
    WhiteSkin->SetWorldTransform(Base);
    auto& Locals=WhiteSkin->BoneSpaceTransforms;
    const auto& Reference=WhiteSkin->GetSkinnedAsset()->GetRefSkeleton();
    TArray<FTransform,TInlineAllocator<48>> Bones;
    Bones.SetNum(Locals.Num());
    // Default to the sampled local animation (digits, jaws, exhaust and mounts).
    // Replace only the controlled world channels. All matrices are rigid.
    const auto& Sample=WhiteSource->GetComponentSpaceTransforms();
    for(int32 I=0;I<Locals.Num();++I)
    {
        const FName Id=Reference.GetBoneName(I);
        const int32 Parent=Reference.GetParentIndex(I);
        FTransform& Pose=Bones[I];
        if(Parent==INDEX_NONE)Pose=FTransform::Identity;
        else Pose=Sample[I].GetRelativeTransform(Sample[Parent])*Bones[Parent];
        if(const auto* Part=F.Parts.Find(Id))Pose=Part->Mesh->GetComponentTransform().GetRelativeTransform(Base);
        else if(Id=="Maul")Pose=LiveTool.GetRelativeTransform(Base);
        else if(Id=="Palm")Pose=LivePalm.GetRelativeTransform(Base);
        else if(Id=="Wrist_piston")
        {
            // Blender models this as a one-metre, Z-aligned ram. Recompute
            // both ends after aiming, clearance corrections and handoff blends.
            const FVector A=Base.InverseTransformPosition(F.Parts.FindChecked("ForeR").Mesh->
                GetComponentTransform().TransformPosition(FVector(-100,-100,-1420)));
            const FVector B=Base.InverseTransformPosition(LivePalm.GetLocation());
            const FVector Link=B-A;
            Pose=FTransform(FRotationMatrix::MakeFromZ(Link).ToQuat(),(A+B)*.5,FVector(1,1,1+Link.Size()/100));
        }
        else if(Id=="Bearing")
        {
            FTransform Drill=Fittings[0]->GetComponentTransform();
            Pose=Drill.GetRelativeTransform(Base);
        }
        Locals[I]=Parent==INDEX_NONE?Pose:Pose.GetRelativeTransform(Bones[Parent]);
        if(Parent!=INDEX_NONE&&Reference.GetBoneName(Parent)=="Palm"&&F.Biped.Draw*104<25)
        {
            // Close the existing digits around the gun until the latch holds it.
            FVector Offset=Locals[I].GetTranslation();
            Offset.X=FMath::Sign(Offset.X)*FMath::Lerp(260.,550.,double(FMath::SmoothStep(19.f,25.f,F.Biped.Draw*104)));
            Locals[I].SetTranslation(Offset);
        }
    }
    // Deployable drill sections carry their own procedural width deformation.
    const bool Extended=F.Biped.Drive>0;
    Fittings[0]->SetVisibility(Extended);
    if(Extended)Locals[WhiteSkin->GetBoneIndex("Bearing")].SetScale3D(FVector::ZeroVector);
    WhiteSkin->MarkRefreshTransformDirty();
    WhiteSkin->RefreshBoneTransforms();
}
