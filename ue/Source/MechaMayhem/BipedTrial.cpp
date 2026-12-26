#include "CantonBattle.h"

#if !UE_BUILD_SHIPPING
#include "Camera/CameraComponent.h"
#include "Components/PoseableMeshComponent.h"
#include "Engine/SkeletalMesh.h"
#include "Components/StaticMeshComponent.h"
#include "ProceduralMeshComponent.h"
#include "Engine/GameViewportClient.h"
#include "Engine/World.h"
#include "HAL/FileManager.h"
#include "InputKeyEventArgs.h"
#include "Misc/CommandLine.h"
#include "Misc/Parse.h"
#include "Misc/Paths.h"
#include "UnrealClient.h"

namespace CantonBipedTake
{
    // Clear of the tower, its collision volumes and the arena boundary.
    const FVector Start(-1350,24000,0), Target(12600,24100,0);
    const FVector SweepStart(-4700,12300,0);
    constexpr int32 Rate=30, First=54, Count=519;
    constexpr float Impact=16.f;
}

void ACantonPilot::BipedTrial(APlayerController* PC,float Old)
{
    using namespace CantonBipedTake;
    auto At=[&](float T){return Old<T&&TestClock>=T;};
    auto Key=[&](FKey K,float T,float Hold=.15f)
    {
        if(!At(T)&&!At(T+Hold))return;
        PC->InputKey(FInputKeyEventArgs(GetWorld()->GetGameViewport()->Viewport,
            FInputDeviceId::CreateFromInternalId(0),K,At(T)?IE_Pressed:IE_Released,
            At(T)?1.f:0.f,false,FPlatformTime::Cycles64()));
    };
    auto& A=Frame();
    auto& E=Battle->Rival->Frame();
    Key(EKeys::Enter,1.25f);
    if(At(1.55f))
    {
        if(auto* HUD=PC->GetHUD())HUD->bShowHUD=false;
        A.Base=Start;
        E.Base=Target;
        A.Base.Z=Plaza->Ground(A.Base);
        E.Base.Z=Plaza->Ground(E.Base);
        A.bAnchored=E.bAnchored=false;
        E.Yaw=180.f;
        A.Yaw=Yaw=20.f;
        Pitch=-1.f;
        UE_LOG(LogTemp,Display,TEXT("Biped setup pass=%d floor=%.0f foeFloor=%.0f"),
            !bBay&&Arms->Equipped(EMechAction::Drill)&&Arms->Equipped(EMechAction::Hammer)
            &&Drive->Legs()==2&&Battle->Rival->Drive->Legs()==2,A.Base.Z,E.Base.Z);
    }
    const bool Breaker=FParse::Param(FCommandLine::Get(),TEXT("HammerTrial"));
    const bool Exchange=Breaker&&FParse::Param(FCommandLine::Get(),TEXT("ExchangeTrial"));
    if(Breaker)
    {
        if(At(1.55f))
        {
            A.Yaw=Yaw=0;
            A.Base=SweepStart;
            A.Base.Z=Plaza->Ground(A.Base);
            E.Base=SweepStart+FVector(7930,700,0);
            E.Base.Z=Plaza->Ground(E.Base);
            if(auto* HUD=PC->GetHUD())HUD->bShowHUD=FParse::Param(FCommandLine::Get(),TEXT("HammerHUD"));
            Lens->NotifyCameraCut();
        }
        auto Drag=[&](float Begin,float X,float Y)
        {
            Key(EKeys::LeftMouseButton,Begin,.46f);
            if(TestClock>=Begin+.05f&&TestClock<Begin+.4f)
                for(auto V:{TPair<FKey,float>(EKeys::MouseX,X),TPair<FKey,float>(EKeys::MouseY,Y)})
                    PC->InputKey(FInputKeyEventArgs(GetWorld()->GetGameViewport()->Viewport,
                        FInputDeviceId::CreateFromInternalId(0),V.Key,V.Value,TestClock-Old,1,FPlatformTime::Cycles64()));
        };
        if(Exchange)
        {
            // Both shots and the drag go through the same controller as live play.
            Key(EKeys::One,1.85f);
            Key(EKeys::LeftMouseButton,2.15f,.12f);
            Key(EKeys::F,3.f);
            Drag(4.98f,-13.f,0.f);
            Key(EKeys::One,6.98f);
            Key(EKeys::LeftMouseButton,9.13f,.12f);
            if(At(2.8f)||At(6.9f)||At(9.85f))
            {
                UE_LOG(LogTemp,Display,TEXT("Exchange ap=%d travel=%.1f draw=%.4f hit=%d"),
                    Arms->AP,FVector::Dist2D(A.Base,SweepStart),A.Biped.Draw,bSwingHit);
            }
        }
        else
        {
            Key(EKeys::F,2.f);
            Key(EKeys::LeftMouseButton,2.22f,.27f);
            Key(EKeys::RightMouseButton,2.37f,.07f);
            const bool Reverse=FParse::Param(FCommandLine::Get(),TEXT("ReverseSweep"));
            const bool Tap=FParse::Param(FCommandLine::Get(),TEXT("HammerTap"));
            if(Tap)Key(EKeys::LeftMouseButton,4.05f,.46f);
            else Drag(4.05f,Reverse?13.f:-13.f,0.f);
            Drag(6.13f,Tap?0.f:Reverse?-5.f:5.f,Tap?-13.f:Reverse?-12.f:12.f);
            if(At(3.84f)||At(8.09f)||At(10.39f))Lens->NotifyCameraCut();
            Key(EKeys::LeftShift,8.19f,.4f);
            Key(EKeys::LeftMouseButton,8.37f);
            // Let hit pauses on both sweeps and the boost finish, still
            // before the rifle request. The backhand can land a second hit.
            Key(EKeys::One,10.55f);
            if(At(2.65f)||At(6.04f)||At(8.17f)||At(10.51f))
            {
                const int Expected=TestClock<3?3:TestClock<6.10f?2:TestClock<9?1:0;
                const double Travel=FVector::Dist2D(SweepStart,A.Base);
                const bool Valid=Arms->AP==Expected&&!HammerDrag&&!Swing&&FMath::Abs(Yaw)<.01&&
                    (Expected>0?Travel<1.:Travel>4800.);
                UE_LOG(LogTemp,Display,TEXT("Breaker check ap=%d travel=%.1f yaw=%.2f hit=%d pass=%d"),
                    Arms->AP,Travel,Yaw,bSwingHit,Valid);
            }
        }
    }
    else
    {
        // The pilot supplies movement and action input. Only the camera cuts, the
        // initial marks, one abrupt view change and the final impact are staged.
        Key(EKeys::W,2.20f,1.20f);
        Key(EKeys::E,3.50f,.68f);
        Key(EKeys::F,4.40f);
        Key(EKeys::LeftMouseButton,5.f);
        Key(EKeys::One,6.32f);
        if(At(6.65f))Yaw+=132.f;
        Key(EKeys::Three,8.40f);
        Key(EKeys::LeftMouseButton,8.80f);
        Key(EKeys::W,11.46f,1.20f);
        Key(EKeys::SpaceBar,12.90f);
        if(At(Impact))
        {
            // Use a hull hit, not the underground foot-loss attack. Both legs
            // must still be available for the recovery and replant check.
            const bool Ready=!Drilling&&E.Hull()>24&&Battle->Rival->Drive->Legs()==2;
            UE_LOG(LogTemp,Display,TEXT("Biped impact setup pass=%d"),Ready);
            if(Ready)Push(E.Parts.FindChecked("Basin").Mesh->Bounds.Origin,FVector::ForwardVector,24.f);
        }
        if(At(18.90f))
        {
            const bool BackOnFeet=!Drilling&&E.Fall<=0&&E.bAnchored&&E.Hull()>0&&Battle->Rival->Drive->Legs()==2;
            UE_LOG(LogTemp,Display,TEXT("Biped recovery pass=%d legs=%d fall=%.3f"),BackOnFeet,Battle->Rival->Drive->Legs(),E.Fall);
        }
        for(float Cut:{1.55f,4.25f,6.45f,8.25f,11.30f,12.90f,15.76f})
            if(At(Cut))Lens->NotifyCameraCut();

    }
    const int32 Index=FMath::RoundToInt(TestClock*Rate)-First;
    if(Index>=0&&Index<Count)
    {
        const auto& B=A.Biped;
        UE_LOG(LogTemp,Display,TEXT("Biped frame=%d t=%.3f travel=%.1f foot=%d yaw=%.2f lift=%.1f swing=%.3f draw=%.3f strike=%.3f phase=%d drive=%.3f length=%.3f fall=%.3f hip=%.1f"),
            Index,TestClock,FVector::Dist2D(A.Base,Breaker?SweepStart:Start),A.FreeFoot,A.Yaw,B.JetLift,Swing,B.Draw,B.Strike,
            Drilling,B.Drive,DrillAssembly.LengthCm()/FDrillAssembly::CmPerMetre,E.Fall,
            .5*(E.Parts.FindChecked("FemurR").Mesh->GetComponentLocation().Z+E.Parts.FindChecked("FemurL").Mesh->GetComponentLocation().Z)-E.Base.Z);
        if(FParse::Param(FCommandLine::Get(),TEXT("TrialStills")))
        {
            FString Take;
            FParse::Value(FCommandLine::Get(),TEXT("BipedTake="),Take);
            const FString Folder=FPaths::ConvertRelativePathToFull(
                FPaths::ProjectSavedDir()/TEXT("Screenshots/Biped")/FPaths::MakeValidFileName(Take));
            if(Index==0)IFileManager::Get().MakeDirectory(*Folder,true);
            FScreenshotRequest::RequestScreenshot(Folder/FString::Printf(TEXT("Pose-%04d.png"),Index),false,false);
        }
    }
    if(At(Exchange?10.25f:Breaker?12.9f:19.32f))
    {
        UE_LOG(LogTemp,Display,TEXT("Biped take complete frames=%d fps=%d"),Breaker?Index+1:Count,Rate);
        PC->ConsoleCommand(TEXT("quit"));
    }
}

void ACantonPilot::BipedCamera()
{
    if(!FParse::Param(FCommandLine::Get(),TEXT("BipedTrial"))||bBay||TestClock<1.55f)return;
    using namespace CantonBipedTake;
    const int32 Index=FMath::RoundToInt(TestClock*Rate)-First;
    if(Index>=0&&Index<Count)
    {
        const double Flare=DrillAssembly.Flare();
        auto Link=[&](FName Joint,const UPrimitiveComponent* Mesh)
        {
            const FTransform World=Mesh->GetComponentTransform();
            const FVector P=World.GetTranslation();
            const FQuat Q=World.GetRotation();
            const FVector E=Mesh->Bounds.BoxExtent,C=Mesh->Bounds.Origin;
            UE_LOG(LogTemp,Display,TEXT("Biped link frame=%d name=%s pos=%.6f,%.6f,%.6f quat=%.9f,%.9f,%.9f,%.9f scale=%.6f drive=%.6f extent=%.3f,%.3f,%.3f center=%.3f,%.3f,%.3f"),
                Index,*Joint.ToString(),P.X,P.Y,P.Z,Q.X,Q.Y,Q.Z,Q.W,World.GetScale3D().X,Flare,E.X,E.Y,E.Z,C.X,C.Y,C.Z);
        };
        for(const auto& Joint:Frame().Parts)Link(Joint.Key,Joint.Value.Mesh.Get());
        Link("Drill",Fittings[0].Get());
        Link("Hammer",Fittings[HammerIndex].Get());
        if(WhiteSkin&&WhiteSkin->IsVisible())
        {
            double Gap=0,Angle=0;
            auto Match=[&](FName Bone,const FTransform& Anchor)
            {
                const FTransform T=WhiteSkin->GetSocketTransform(Bone);
                Gap=FMath::Max(Gap,FVector::Dist(T.GetLocation(),Anchor.GetLocation()));
                Angle=FMath::Max(Angle,FMath::RadiansToDegrees(T.GetRotation().AngularDistance(Anchor.GetRotation())));
            };
            for(const auto& Part:Frame().Parts)
                if(Part.Key!="Rifle")Match(Part.Key,Part.Value.Mesh->GetComponentTransform());
            Match("Maul",Fittings[HammerIndex]->GetComponentTransform());
            Match("Palm",LivePalm);
            auto* Rifle=Frame().Parts.FindChecked("Rifle").Mesh.Get();
            UE_LOG(LogTemp,Display,TEXT("White skin frame=%d anchorCm=%.5f angle=%.5f visibleRifle=%d hiddenTool=%d mesh=%s"),
                Index,Gap,Angle,Rifle->IsVisible()&&!Rifle->bHiddenInGame,!Fittings[HammerIndex]->IsVisible(),
                *GetNameSafe(WhiteSkin->GetSkinnedAsset()));
        }
        for(const auto& Joint:Battle->Rival->Frame().Parts)
            Link(FName(*(FString(TEXT("Foe"))+Joint.Key.ToString())),Joint.Value.Mesh.Get());
        Link("FoeDrill",RivalBit.Get());
        UProceduralMeshComponent* Rack[10]={};
        TInlineComponentArray<UProceduralMeshComponent*> Equipment(this);
        for(auto* Mesh:Equipment)
        {
            if(Mesh->ComponentTags.IsEmpty())continue;
            const FString Tag=Mesh->ComponentTags[0].ToString();
            if(Tag.StartsWith(TEXT("SupportHand")))
            {
                const auto W=Mesh->GetComponentTransform();
                const FVector Pin=W.GetLocation(),X=W.GetUnitAxis(EAxis::X),Z=W.GetUnitAxis(EAxis::Z);
                UE_LOG(LogTemp,Display,TEXT("Glove frame=%d id=%d shown=%d p=%.4f,%.4f,%.4f x=%.6f,%.6f,%.6f z=%.6f,%.6f,%.6f length=%.6f"),
                    Index,FCString::Atoi(*Tag.Mid(11)),Mesh->IsVisible(),Pin.X,Pin.Y,Pin.Z,X.X,X.Y,X.Z,Z.X,Z.Y,Z.Z,W.GetScale3D().X);
                continue;
            }
            if(!Tag.StartsWith(TEXT("Carrier"))||Tag.Len()!=8)continue;
            const int32 Which=Tag[7]-'0';
            if(Which>=0&&Which<int32(UE_ARRAY_COUNT(Rack)))Rack[Which]=Mesh;
        }
        for(auto* Piece:Rack)
        {
            if(!Piece){UE_LOG(LogTemp,Error,TEXT("Biped missing carrier sample"));return;}
            Link(Piece->ComponentTags[0],Piece);
        }
        if(Index==0)
        {
            FString Take;
            FParse::Value(FCommandLine::Get(),TEXT("BipedTake="),Take);
            const FString Folder=FPaths::ProjectSavedDir()/TEXT("Screenshots/Biped")/FPaths::MakeValidFileName(Take);
            IFileManager::Get().MakeDirectory(*Folder,true);
            TUniquePtr<FArchive> File(IFileManager::Get().CreateFileWriter(*(Folder/TEXT("Drill.bin"))));
            if(!File){UE_LOG(LogTemp,Error,TEXT("Biped cannot write spindle sample"));return;}
            for(int32 S=0;S<Fittings[0]->GetNumSections();++S)
            {
                auto* Section=Fittings[0]->GetProcMeshSection(S);
                int32 V=Section->ProcVertexBuffer.Num(),I=Section->ProcIndexBuffer.Num();
                *File<<V<<I;
                for(auto& Vertex:Section->ProcVertexBuffer)
                {
                    FVector Point=Vertex.Position;
                    *File<<Point.X<<Point.Y<<Point.Z;
                }
                File->Serialize(Section->ProcIndexBuffer.GetData(),I*sizeof(uint32));
            }
            File->Close();
            TUniquePtr<FArchive> Arm(IFileManager::Get().CreateFileWriter(*(Folder/TEXT("Carrier.bin"))));
            if(!Arm){UE_LOG(LogTemp,Error,TEXT("Biped cannot write carrier sample"));return;}
            for(auto* Piece:Rack)
            {
                int32 NumSections=Piece->GetNumSections();
                *Arm<<NumSections;
                for(int32 S=0;S<NumSections;++S)
                {
                    auto* Section=Piece->GetProcMeshSection(S);
                    int32 V=Section->ProcVertexBuffer.Num(),I=Section->ProcIndexBuffer.Num();
                    *Arm<<V<<I;
                    for(auto& Vertex:Section->ProcVertexBuffer)
                    {
                        FVector Point=Vertex.Position;
                        *Arm<<Point.X<<Point.Y<<Point.Z;
                    }
                    Arm->Serialize(Section->ProcIndexBuffer.GetData(),I*sizeof(uint32));
                }
            }
            Arm->Close();
        }
        if(FParse::Param(FCommandLine::Get(),TEXT("HammerTrial")))
        {
            const FTransform Tool=Fittings[HammerIndex]->GetComponentTransform();
            const FVector Tip=Tool.TransformPosition(FVector(0,0,4800))-Frame().Base;
            const FVector LeftGrip=Tool.TransformPosition(FVector(0,0,FBipedRig::GripSpacing));
            const FVector Sleeve=Frame().Parts.FindChecked("ForeL").Mesh->GetComponentTransform().TransformPosition(FSupportHand::Socket());
            UE_LOG(LogTemp,Display,TEXT("Brace sample=%d fold=%.4f close=%.4f span=%.2f left=%.2f,%.2f,%.2f"),
                Index,DrillFold,SupportLock,FVector::Dist(LeftGrip,Sleeve),LeftGrip.X,LeftGrip.Y,LeftGrip.Z);
            const auto Foot=[&](FName N){return Frame().Parts.FindChecked(N).Mesh->GetComponentLocation();};
            const double Floor=Tip.Z-Frame().Scale*(1804*FMath::Abs(Tool.GetUnitAxis(EAxis::X).Z)+
                963*FMath::Abs(Tool.GetUnitAxis(EAxis::Y).Z)+945*FMath::Abs(Tool.GetUnitAxis(EAxis::Z).Z));
            UE_LOG(LogTemp,Display,TEXT("Breaker frame=%d phase=%.4f head=%.0f,%.0f,%.0f floor=%.0f left=%s right=%s"),
                Index,Frame().Biped.Strike,Tip.X,Tip.Y,Tip.Z,Floor,*Foot("FootL").ToCompactString(),*Foot("FootR").ToCompactString());
            if(!FParse::Param(FCommandLine::Get(),TEXT("HammerHUD")))
            {
                if(FParse::Param(FCommandLine::Get(),TEXT("GripLens")))
                {
                    const FVector Aim=SweepStart+FVector(3000,0,3510);
                    const FVector View=FParse::Param(FCommandLine::Get(),TEXT("GripProfile"))?
                        FVector(5700,-14900,650):FVector(1800,13600,13400);
                    Lens->SetFieldOfView(73.f);
                    Lens->SetWorldLocationAndRotation(Aim+View,(-View).Rotation());
                    return;
                }
                if(FParse::Param(FCommandLine::Get(),TEXT("ExchangeTrial")))
                {
                    const bool Detail=FParse::Param(FCommandLine::Get(),TEXT("RackDetail"));
                    const FVector Aim=SweepStart+(Detail?FVector(-600,700,4750):FVector(2800,500,5640));
                    const FVector View=Detail?FVector(-11400,9500,2040):FVector(-5600,17800,3100);
                    Lens->SetFieldOfView(Detail?54.f:78.f);
                    Lens->SetWorldLocationAndRotation(Aim+View,(-View).Rotation());
                    return;
                }
                const bool SwitchShot=TestClock<3.84f||TestClock>=10.39f;
                const bool AirShot=TestClock>=8.09f;
                if(SwitchShot)
                {
                    const FVector Aim=Frame().Base+FVector(-180,900,5540);
                    const FVector View(-11170,14420,2160);
                    Lens->SetFieldOfView(70.f);
                    Lens->SetWorldLocationAndRotation(Aim+View,(-View).Rotation());
                    return;
                }
                const FVector Aim=SweepStart+FVector(3500,800,AirShot?8400:5250);
                if(!AirShot && FParse::Param(FCommandLine::Get(),TEXT("HammerPlan")))
                {
                    const FVector Over(0,5300,24900);
                    Lens->SetFieldOfView(83.f);
                    Lens->SetWorldLocationAndRotation(Aim+Over,(-Over).Rotation());
                    return;
                }
                const FVector View=AirShot?FVector(12500,21100,5000):FVector(4150,20100,6810);
                Lens->SetFieldOfView(AirShot?81.f:76.f);
                Lens->SetWorldLocationAndRotation(Aim+View,(-View).Rotation());
            }
            return;
        }
    }
    // No orbit parented to the torso. Each cut uses its own world-fixed axes.
    // Let the game's existing tunnel camera and local light handle the rock.
    if(Drilling==2)return;
    FVector Focus=Start+FVector(1140,700,3850);
    FVector Offset=FVector(6800,14700,2280);
    float Fov=62.f;
    if(TestClock>=15.76f)
    {
        Focus=Target+FVector(3100,0,3570);
        Offset=FVector(-6550,-15200,3150);
        Fov=64.f;
    }
    else if(TestClock>=12.9f)
    {
        Focus=GroundAnchor+FVector(0,0,3400-GroundAnchor.Z);
        Offset=FVector(-10500,15300,5900);
        Fov=70.f;
    }
    else if(TestClock>=8.25f)
    {
        Focus+=FVector(-1850,-1000,-850);
        Offset=FVector(-11600,15000,6500);
        Fov=65.f;
    }
    else if(TestClock>=6.45f)
    {
        Offset=FVector(-12900,10700,3200);
        Fov=64.f;
    }
    else if(TestClock>=4.25f)
    {
        Focus+=FVector(320,1220,1100);
        Offset=FVector(-15800,12200,2800);
        Fov=67.f;
    }
    Lens->SetFieldOfView(Fov);
    Lens->SetWorldLocationAndRotation(Focus+Offset,(-Offset).Rotation());
}
#endif
