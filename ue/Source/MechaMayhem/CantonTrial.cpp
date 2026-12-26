#include "CantonBattle.h"
#include "CantonBreakField.h"
#include "Presentation/CollapseFX.h"
#include "CantonArena.h"
#include "SeismicContact.h"
#if !UE_BUILD_SHIPPING
#include "Misc/CommandLine.h"
#include "Misc/Parse.h"

static const TCHAR* CantonTrialRoute()
{
    if(FParse::Param(FCommandLine::Get(),TEXT("AvenueTrial")))return TEXT("AvenueTrial");
    if(FParse::Param(FCommandLine::Get(),TEXT("UndercutTrial")))return TEXT("UndercutTrial");
    if(FParse::Param(FCommandLine::Get(),TEXT("BipedTrial")))return TEXT("BipedTrial");
    if(FParse::Param(FCommandLine::Get(),TEXT("StreetTrial")))return TEXT("StreetTrial");
    for(const TCHAR* Flag:{TEXT("FractureTrial"),TEXT("BlockTrial"),TEXT("EmergeTrial"),TEXT("BuriedTrial"),TEXT("CaveInTrial"),TEXT("MagmaTrial"),TEXT("RimTrial"),TEXT("PearlTrial"),TEXT("CantonTrial"),TEXT("TunnelTrial"),TEXT("TowerTrial"),TEXT("TerrainTrial"),TEXT("ArmoryTrial"),TEXT("SalvoTrial"),TEXT("DamageTrial"),TEXT("ShieldTrial"),TEXT("ReserveTrial"),TEXT("ContactTrial"),TEXT("KitTrial"),TEXT("RamTrial"),TEXT("ControlsTrial"),TEXT("ServiceTrial")})
        if(FParse::Param(FCommandLine::Get(),Flag))return Flag;
    return nullptr;
}
#endif
bool ACantonPilot::TrialActive()
{
#if !UE_BUILD_SHIPPING
    return CantonTrialRoute()!=nullptr;
#else
    return false;
#endif
}
#if !UE_BUILD_SHIPPING
#include "GameFramework/PlayerController.h"
#include "Camera/CameraComponent.h"
#include "Engine/GameViewportClient.h"
#include "Engine/World.h"
#include "InputKeyEventArgs.h"
#include "Components/StaticMeshComponent.h"
#include "ProceduralMeshComponent.h"
#include "UnrealClient.h"
#if WITH_EDITOR
#include "AssetCompilingManager.h"
#endif
#include "Misc/Paths.h"

#if !WITH_EDITOR
#include "Audio.h"
#include "AudioDevice.h"
#include "Engine/World.h"
#include "GameDelegates.h"
#include "HAL/FileManager.h"
#include "Misc/FileHelper.h"
#include "Misc/Guid.h"
#include "SampleBuffer.h"

static void RecordCantonTrial(UWorld* World,const TCHAR* Route)
{
    FAudioDevice* Device=World->GetAudioDeviceRaw();
    if(!Device)
    {
        UE_LOG(LogTemp,Error,TEXT("TrialAudio pass=0 route=%s no audio device (remove -NoSound and -benchmark)"),Route);
        return;
    }
    Device->StartRecording(nullptr,60.f);
    UE_LOG(LogTemp,Display,TEXT("TrialAudio start route=%s offline=%d"),Route,Device->IsNonRealtime());

    // All trial routes issue quit. Finish synchronously before the game tears down its mixer.
    FGameDelegates::Get().GetExitCommandDelegate().AddWeakLambda(World,[World,Route]()
    {
        FAudioDevice* Mixer=World->GetAudioDeviceRaw();
        if(!Mixer)
        {
            UE_LOG(LogTemp,Error,TEXT("TrialAudio pass=0 route=%s lost audio device"),Route);
            return;
        }
        float Channels=0,Rate=0;
        const auto& Samples=Mixer->StopRecording(nullptr,Channels,Rate);
        if(Samples.IsEmpty()||Channels<1||Rate<1||Samples.Num()%int32(Channels)!=0)
        {
            UE_LOG(LogTemp,Error,TEXT("TrialAudio pass=0 route=%s invalid buffer samples=%d channels=%.0f rate=%.0f"),Route,Samples.Num(),Channels,Rate);
            return;
        }
        float Peak=0;
        int32 Overloads=0;
        for(float Sample:Samples)
        {
            const float Level=FMath::Abs(Sample);
            Peak=FMath::Max(Peak,Level);
            if(Level>1.f)++Overloads;
        }
        const Audio::TSampleBuffer<int16> Pcm(Samples,int32(Channels),int32(Rate));
        TArray<uint8> Wave,Readback;
        SerializeWaveFile(Wave,reinterpret_cast<const uint8*>(Pcm.GetData()),Pcm.GetNumSamples()*int32(sizeof(int16)),int32(Channels),int32(Rate));
        const FString Folder=FPaths::ConvertRelativePathToFull(FPaths::ProjectSavedDir()/TEXT("BouncedWavFiles"));
        const FString Path=Folder/FString::Printf(TEXT("%s_%s.wav"),Route,*FGuid::NewGuid().ToString(EGuidFormats::Digits));
        if(!IFileManager::Get().MakeDirectory(*Folder,true)||!FFileHelper::SaveArrayToFile(Wave,*Path)||
           !FFileHelper::LoadFileToArray(Readback,*Path)||Readback!=Wave)
        {
            UE_LOG(LogTemp,Error,TEXT("TrialAudio pass=0 route=%s WAV write/readback failed path=%s"),Route,*Path);
            return;
        }
        if(Peak*32767.f<1.f)
        {
            UE_LOG(LogTemp,Error,TEXT("TrialAudio pass=0 route=%s silent WAV path=%s"),Route,*Path);
            return;
        }
        UE_LOG(LogTemp,Display,TEXT("TrialAudio pass=1 route=%s channels=%.0f rate=%.0f duration=%.3f peak=%.6f overloads=%d bytes=%d path=%s"),
            Route,Channels,Rate,Pcm.GetNumFrames()/Rate,Peak,Overloads,Wave.Num(),*Path);
    });
}
#endif

void ACantonPilot::Trial(APlayerController* PC,float Dt)
{
    static const bool Tower=FParse::Param(FCommandLine::Get(),TEXT("TowerTrial"));
    static const bool Tunnel=FParse::Param(FCommandLine::Get(),TEXT("TunnelTrial"));
    static const bool Terrain=FParse::Param(FCommandLine::Get(),TEXT("TerrainTrial"));
    static const bool Armory=FParse::Param(FCommandLine::Get(),TEXT("ArmoryTrial"));
    static const bool Salvo=FParse::Param(FCommandLine::Get(),TEXT("SalvoTrial"));
    static const bool DamageTest=FParse::Param(FCommandLine::Get(),TEXT("DamageTrial"));
    static const bool ShieldTest=FParse::Param(FCommandLine::Get(),TEXT("ShieldTrial"));
    static const bool Reserve=FParse::Param(FCommandLine::Get(),TEXT("ReserveTrial"));
    static const bool ContactTrial=FParse::Param(FCommandLine::Get(),TEXT("ContactTrial"));
    static const bool Kits=FParse::Param(FCommandLine::Get(),TEXT("KitTrial"));
    if(!TrialActive())return;
    auto* Client=GetWorld()->GetGameViewport();
    if(!Client||!Client->Viewport)return;
    // Only the standalone trial owns this viewport. Reject desktop input
    // before it can mix with the controller's recorded key/axis events.
    // Never affect the user's live editor or any ordinary game window.
#if !WITH_EDITOR
    if(TestClock==0)
    {
        Client->SetIgnoreInput(true);
        PC->FlushPressedKeys();
        UE_LOG(LogTemp,Display,TEXT("Canton trial input isolated=%d"),Client->IgnoreInput());
        if(Dt>0&&FParse::Param(FCommandLine::Get(),TEXT("TrialAudio")))RecordCantonTrial(GetWorld(),CantonTrialRoute());
    }
#endif
#if WITH_EDITOR
    if(TestClock==0&&FParse::Param(FCommandLine::Get(),TEXT("TrialStills")))
    {
        auto& Assets=FAssetCompilingManager::Get();
        const int32 Pending=Assets.GetNumRemainingAssets();
        Assets.FinishAllCompilation();
        UE_LOG(LogTemp,Display,TEXT("Canton trial assets before=%d after=%d"),Pending,Assets.GetNumRemainingAssets());
        if(Pending) return;
    }
#endif
    const float Old=TestClock;
    TestClock+=FMath::Min(.10f,Dt);
    if(FParse::Param(FCommandLine::Get(),TEXT("BipedTrial"))){BipedTrial(PC,Old);return;}
#if !UE_BUILD_SHIPPING
    if(FParse::Param(FCommandLine::Get(),TEXT("CaveInTrial"))){CaveInTrial(PC,Old);return;}
#endif
    const bool Record=FParse::Param(FCommandLine::Get(),TEXT("CompareTake"));
    auto At=[&](float T){return Old<T&&TestClock>=T;};
    if(Record&&FMath::FloorToInt(Old*10)!=FMath::FloorToInt(TestClock*10))
    {
        const FIntPoint Pixels=Client->Viewport->GetSizeXY();
        const double Vertical=FMath::RadiansToDegrees(2.*FMath::Atan(FMath::Tan(FMath::DegreesToRadians(.5*Lens->FieldOfView))*Pixels.Y/Pixels.X));
        UE_LOG(LogTemp,Display,TEXT("Compare t=%.3f view=%s vfov=%.2f pitch=%.2f distance=%.2f rival=%.1f ap=%d"),
            TestClock,bBay?TEXT("bay"):bCockpit?TEXT("pilot"):TEXT("chase"),Vertical,Lens->GetComponentRotation().Pitch,
            FVector::Dist2D(Frame().Base,Battle->Rival->Frame().Base)*.01,Battle->Rival->Frame().Hull(),Arms->AP);
    }
    auto Key=[&](FKey K,float T,float Length=.16f)
    {
        if(Record&&At(T))UE_LOG(LogTemp,Display,TEXT("Compare input=%.3f key=%s"),TestClock,*K.ToString());
        if(At(T)||At(T+Length))
            PC->InputKey(FInputKeyEventArgs(Client->Viewport,FInputDeviceId::CreateFromInternalId(0),K,
                At(T)?IE_Pressed:IE_Released,At(T)?1.f:0.f,false,FPlatformTime::Cycles64()));
    };
    auto Snap=[&](float T,const TCHAR* File)
    {
        if(At(T)&&FParse::Param(FCommandLine::Get(),TEXT("TrialStills")))FScreenshotRequest::RequestScreenshot(FPaths::ProjectSavedDir()/TEXT("Screenshots")/(FString(File)+TEXT(".png")),false,false);
    };
    const bool BlockTest=FParse::Param(FCommandLine::Get(),TEXT("BlockTrial"));
    if(BlockTest)
    {
        auto TestRoof=[&](const TCHAR* Id,FVector Top,int Loss)
        {
            TInlineComponentArray<UProceduralMeshComponent*> Shapes(Plaza.Get());
            for(auto* Part:Shapes)
            {
                if(!Part->ComponentHasTag(FName(Id)))continue;
                FHitResult A,B;
                const FVector Start=Top+FVector(0,0,500),End=Top-FVector(0,0,10000);
                const bool Simple=Part->LineTraceComponent(A,Start,End,FCollisionQueryParams(SCENE_QUERY_STAT(BlockSimple),false));
                const bool Complex=Part->LineTraceComponent(B,Start,End,FCollisionQueryParams(SCENE_QUERY_STAT(BlockShot),true));
                const double Target=Top.Z-360.*Loss;
                const bool Ok=Simple&&Complex&&Part->GetCollisionResponseToChannel(ECC_Visibility)==ECR_Block&&
                    FMath::Abs(A.ImpactPoint.Z-Target)<3&&FMath::Abs(B.ImpactPoint.Z-Target)<3;
                UE_LOG(LogTemp,Display,TEXT("Block probe id=%s simple=%.2f complex=%.2f target=%.2f pass=%d"),Id,A.ImpactPoint.Z,B.ImpactPoint.Z,Target,Ok);
                return Ok;
            }
            return false;
        };
        const FVector West(-29936.936,25507.252,6767.6),East(24548.494,4996.412,4180.13);
        const bool Again=GetWorld()->URL.HasOption(TEXT("Rematch"));
        if(At(1.3f)||(!Again&&At(5.8f)))
        {
            const bool Down=!Again&&TestClock>=5.8;
            bool Good=TestRoof(TEXT("SM_GZ156/0/6"),West,Down?5:0);
            Good&=TestRoof(TEXT("SM_GZ156/0/6"),FVector(-28280.864,22948.948,6767.6),Down?1:0);
            Good&=TestRoof(TEXT("SM_GZ156/0/15"),FVector(-42523.34,33666.36,2820.8),0);
            Good&=TestRoof(TEXT("SM_PR_Quarter00/0/0"),East,Down?5:0);
            UE_LOG(LogTemp,Display,TEXT("Block trial down=%d restart=%d pass=%d"),Down,Again,Good);
        }
        if(!Again)
        {
            Key(EKeys::Enter,2);
            if(At(3.1f))
            {
                const bool HitWest=Plaza->Fracture(West,2200);
                const bool HitEast=Plaza->Fracture(East,2200);
                UE_LOG(LogTemp,Display,TEXT("Block direct blast pass=%d"),HitWest&&HitEast);
            }
            Key(EKeys::R,6.25f);
            if(At(9.f))PC->ConsoleCommand(TEXT("quit"));
            return;
        }
    }
    if(GetWorld()->URL.HasOption(TEXT("Rematch")))
    {
        Snap(1,TEXT("Restarted"));
        if(At(1.4f))
        {
            const bool Good=!bBay&&!Battle->bEnded&&!Battle->bEnemyTurn&&Battle->Turn==1&&Arms->AP==3&&Arms->Energy==3
                &&Arms->Shells==3&&Frame().Hull()==Arms->Build.HP&&Battle->Rival->Frame().Hull()==100&&Plaza->CutCount()==0;
            UE_LOG(LogTemp,Display,TEXT("Canton rematch reset pass=%d"),Good);
            PC->ConsoleCommand(TEXT("quit"));
        }
        return;
    }
    if(Terrain)
    {
        // Reproduce the recorded roof shot on the former static apron. The
        // new cavity must be present in both the height field and Chaos.
        const FVector Roof(-11716.9,4075.5,375.5);
        const FVector Remote(20300,30200,-8800);
        if(At(.6f))
        {
            Plaza->Excavate(Roof+FVector(0,0,264),2200);
            Plaza->Excavate(Remote,1600);
        }
        if(At(3))
        {
            bool Good=true;
            auto Probe=[&](double Y,double From,double Expected,bool Roof=false)
            {
                const FVector AtXY(-4800,Y,0);
                FHitResult Hit;
                FCollisionQueryParams Q(SCENE_QUERY_STAT(TerrainTrial),true,this);
                Q.AddIgnoredActor(Battle->Rival);
                const bool Found=GetWorld()->LineTraceSingleByChannel(Hit,AtXY+FVector(0,0,From),AtXY-FVector(0,0,6000),ECC_Visibility,Q);
                const double Actual=Hit.ImpactPoint.Z;
                const bool Ok=Found&&Hit.GetActor()==Plaza&&FMath::Abs(Actual-Expected)<3&&FMath::Abs(Plaza->Ground(AtXY)-(Roof?0.:Expected))<3;
                UE_LOG(LogTemp,Display,TEXT("Terrain probe y=%.0f ground=%.1f collision=%.1f actor=%s expected=%.1f pass=%d"),Y,Plaza->Ground(AtXY),Actual,*GetNameSafe(Hit.GetActor()),Expected,Ok);
                Good&=Ok;
            };
            Probe(9600,1900,800);
            Probe(4800,1900,-1200);
            Probe(0,1900,0);
            Probe(0,-3000,-4000,true);
            for(const double X:{-9602.,-9598.,9598.,9602.})
            {
                const FVector XY(X,6400,0);
                FHitResult Hit;
                FCollisionQueryParams Q(SCENE_QUERY_STAT(ApronTrial),true,this);
                const bool Found=Plaza->ActorLineTraceSingle(Hit,XY+FVector(0,0,400),XY-FVector(0,0,900),ECC_Visibility,Q);
                const bool Ok=Found&&FMath::Abs(Hit.ImpactPoint.Z-Plaza->Ground(XY))<1.;
                UE_LOG(LogTemp,Display,TEXT("Apron seam x=%.0f collision=%.2f ground=%.2f pass=%d"),X,Hit.ImpactPoint.Z,Plaza->Ground(XY),Ok);
                Good&=Ok;
            }
            for(const auto& Ray:{FVector(Roof.X,Roof.Y,-700),Remote})
            {
                FHitResult Hit;
                FCollisionQueryParams Q(SCENE_QUERY_STAT(VolumeTrial),true,this);
                const bool Found=Plaza->ActorLineTraceSingle(Hit,Ray,Ray-FVector(0,0,3500),ECC_Visibility,Q);
                const float Floor=Plaza->FloorBelow(Ray);
                const double Expected=Ray.X<0?-1560.5:-10400.;
                const bool Top=Ray.X<0?FMath::Abs(Plaza->Ground(Ray)-Expected)<1:Plaza->Ground(Ray)>-600;
                const bool Ok=Found&&Top&&FMath::Abs(Floor-Expected)<1&&FMath::Abs(Hit.ImpactPoint.Z-Floor)<12;
                UE_LOG(LogTemp,Display,TEXT("Arena volume x=%.1f top=%.1f floor=%.1f hit=%.1f pass=%d"),
                    Ray.X,Plaza->Ground(Ray),Floor,Hit.ImpactPoint.Z,Ok);
                Good&=Ok;
            }
            auto WellFaces=[&](){
                int Count=0;
                for(const auto& Part:Plaza->City)if(Part.Index>=63&&Part.Index<=65)Count+=Part.Triangles.Num()/3;
                return Count;
            };
            const FVector Well(439,10051,0);
            const int Before=WellFaces();
            Plaza->Excavate(Well-FVector(0,0,2000),800);
            const bool Intact=Before>0&&WellFaces()==Before;
            Plaza->Excavate(Well,800);
            const bool Clear=Intact&&WellFaces()==0&&Plaza->Ground(Well)<-790;
            const bool Drop=Plaza->LiveServiceBodies()>0;
            UE_LOG(LogTemp,Display,TEXT("Terrain undermined bodies=%d pass=%d"),Plaza->LiveServiceBodies(),Drop);
            Good&=Drop;
            UE_LOG(LogTemp,Display,TEXT("Terrain cover faces=%d remaining=%d pass=%d"),Before,WellFaces(),Clear);
            UE_LOG(LogTemp,Display,TEXT("Terrain verdict %d"),Good&&Clear);
            PC->ConsoleCommand(TEXT("quit"));
        }
        return;
    }
    if(Kits&&At(.61f))
    {
        int Legal=0,Refused=0;
        bool Valid=true;
        for(int32 n=0;n<144;++n)
        {
            int32 Code=n;
            auto& Layout=Arms->Build;
            for(int i=0;i<6;++i){Layout.Slot[i]=Code%Layout.Options(i);Code/=Layout.Options(i);}
            Assemble();
            const auto* K=Layout.Slot;
            if(Layout.Error)
            {
                ++Refused;
                Deploy(PC);
                Valid&=bBay;
                continue;
            }
            ++Legal;
            Armor->Configure(Layout);
            using A=EMechAction;
            Valid&=Arms->Equipped(A::Hammer)&&Arms->Equipped(A::Burst)&&
                Arms->Equipped(A::Pulse)==!K[0]&&Arms->Equipped(A::Gun)==(K[2]!=1)&&
                Arms->Equipped(A::Barrage)==(K[2]==1||K[0])&&Arms->Equipped(A::Rocket)==(K[2]!=2||K[0])&&
                Arms->Equipped(A::Scout)==!K[3]&&Arms->Equipped(A::Charge)==bool(K[1])&&
                Arms->Equipped(A::Drill)==!K[1]&&Frame().Hull()==Layout.HP;
            for(const auto& Pair:Frame().Parts)
                Valid&=Pair.Value.Mesh.IsValid()&&Pair.Value.Mesh->GetStaticMesh()&&Frame().Health(Pair.Key)==1;
            for(int i=0;i<2;++i)Valid&=Fittings[i]->IsVisible()==(K[1]==i);
            Valid&=Fittings[2]->IsVisible()==bool(K[0])&&Fittings[3+K[3]]->IsVisible();
            if(K[2])Valid&=Fittings[5+(K[2]-1)*2]->IsVisible();
        }
        UE_LOG(LogTemp,Display,TEXT("Kit matrix legal=%d refused=%d pass=%d"),Legal,Refused,Valid&&Legal==72&&Refused==72);
        Arms->Build.Preset(2);
        Assemble();
    }
    const bool Controls=FParse::Param(FCommandLine::Get(),TEXT("ControlsTrial"));
    if(Controls&&!Record)
    {
        Key(EKeys::I,.26f);
        Snap(.8f,TEXT("BayInspect"));
        if(At(.89f))UE_LOG(LogTemp,Display,TEXT("Input check inspect pass=%d"),bInspect&&Gantry&&bBay&&FMath::Abs(Frame().Base.Z)<1000.);
        Key(EKeys::I,1.1f);
    }
    if(Salvo||ShieldTest)Key(EKeys::Tab,1.f);
    Snap(1.65f,Kits?TEXT("BayLight"):Salvo||ShieldTest?TEXT("BayMedium"):TEXT("Bay"));
    if(Kits)Key(EKeys::LeftMouseButton,2,.48f);
    Key(EKeys::Enter,2);
    if(Controls)Snap(2.32f,TEXT("HelmMap"));
#if !UE_BUILD_SHIPPING
    const bool Magma=FParse::Param(FCommandLine::Get(),TEXT("MagmaTrial"));
    if(Magma||FParse::Param(FCommandLine::Get(),TEXT("RimTrial"))){ThermalTrial(PC,Old,Magma);return;}
#endif
    if(FParse::Param(FCommandLine::Get(),TEXT("EmergeTrial")))
    {
        Key(EKeys::Three,3.1f);Key(EKeys::LeftMouseButton,3.6f);
        Key(EKeys::W,6.4f,1.6f);
        auto& Enemy=Battle->Rival->Frame();
        if(At(8.65f))
        {
            Enemy.Base=Frame().Base+FRotator(0,Frame().Yaw,0).Vector()*1400.;
            Enemy.Base.Z=Plaza->Ground(Enemy.Base);
            Enemy.bAnchored=false;
            UE_LOG(LogTemp,Display,TEXT("Emerge setup z=%.1f pass=%d"),Enemy.Base.Z,
                Drilling==2&&Enemy.Base.Z>=-1000.&&Enemy.Hull()==100&&Battle->Rival->Drive->Legs()==2);
        }
        Key(EKeys::SpaceBar,9.18f);
        Snap(10.7f,TEXT("EmergeContact"));
        if(At(12.7f))
        {
            UE_LOG(LogTemp,Display,TEXT("Emerge contact hull=%.1f supports=%d pass=%d"),
                Enemy.Hull(),Battle->Rival->Drive->Legs(),!Drilling&&Enemy.Hull()==66&&Battle->Rival->Drive->Legs()==1);
            PC->ConsoleCommand(TEXT("quit"));
        }
        return;
    }
    if(FParse::Param(FCommandLine::Get(),TEXT("BuriedTrial")))
    {
        // Only place the two units and a gallery. All targeting, AP, flight
        // and terrain damage below are through the standard controller.
        const FVector Axis(7880,27000,0);
        auto& Enemy=Battle->Rival->Frame();
        if(At(2.7f))
        {
            Frame().Base=Axis-FVector(8800,200,0);
            Frame().Base.Z=Plaza->Ground(Frame().Base);
            Frame().bAnchored=false;
            Frame().Yaw=Yaw=0;
            Battle->Rival->bBoring=true;
            Enemy.Base=Axis-FVector(0,0,12400);
            Enemy.Yaw=180;
            for(int I=-3;I<=0;++I)Plaza->Excavate(Axis+FVector(I*3000.,0,-8600),3960);
            // Split directly on a terrain vertex, as well as on either side.
            // Ignore both mechs here so these checks isolate the actual soil.
            FCollisionQueryParams Q(SCENE_QUERY_STAT(BuriedVertex),true,this);
            Q.AddIgnoredActor(Battle->Rival.Get());
            FHitResult H;
            bool Solid=true;
            const FVector Seam(8000,26800,0);
            for(double Offset:{-.01,0.,.01})
            {
                const FVector Start=Seam+FVector(Offset-36,0,72);
                const FVector End=Seam+FVector(Offset+36,0,-72);
                Solid&=Plaza->TraceWeapon(H,Start,End,Q)&&H.GetActor()==Plaza&&
                    FMath::Abs(H.ImpactPoint.Z)<.01&&FMath::Abs(H.Time-.5)<.001;
            }
            const FVector Center=Axis-FVector(0,0,8600);
            const bool Clear=!Plaza->TraceWeapon(H,Center,Center+FVector(0,0,3000),Q);
            const bool Roof=Plaza->TraceWeapon(H,Center,Center+FVector(0,0,4300),Q)&&
                H.GetActor()==Plaza&&FMath::Abs(H.Distance-3960)<.01&&H.ImpactNormal.Z<-.99;
            UE_LOG(LogTemp,Display,TEXT("Buried volume seam=%d clear=%d roof=%d pass=%d"),Solid,Clear,Roof,Solid&&Clear&&Roof);
        }
        Key(EKeys::V,3.05f);Key(EKeys::Five,3.30f);
        if(TestClock>3.55f&&TestClock<5.25f)
        {
            const auto Signal=FSeismicContact::Observe(*this,*Battle->Rival);
            const FRotator Delta=((Signal.Position-Lens->GetComponentLocation()).Rotation()-SightRay().Rotation()).GetNormalized();
            const float Blend=1.f-FMath::Exp(-11.f*Dt);
            for(const auto& Input:{TPair<FKey,float>(EKeys::MouseX,Delta.Yaw/.19f),TPair<FKey,float>(EKeys::MouseY,Delta.Pitch/.19f)})
                PC->InputKey(FInputKeyEventArgs(Client->Viewport,FInputDeviceId::CreateFromInternalId(0),
                    Input.Key,Input.Value*Blend/.07f,Dt,1,FPlatformTime::Cycles64()));
            if(At(5.f))
            {
                const double Offset=FVector::Dist2D(Enemy.Base,Signal.Position);
                UE_LOG(LogTemp,Display,TEXT("Buried estimate=%s offset=%.1f sight=%s pass=%d"),*Signal.Position.ToCompactString(),
                    Offset,*AimPoint().ToCompactString(),Signal.Buried&&Offset>1.&&Offset<FSeismicContact::Radius);
            }
        }
        Snap(5.15f,TEXT("BuriedAim"));
        Key(EKeys::LeftMouseButton,5.45f);
        Snap(6.65f,TEXT("BuriedFire"));Snap(8.95f,TEXT("BuriedHit"));
        if(At(11.3f))
        {
            float Loss=0;
            for(const auto& Piece:Enemy.Sections)Loss+=Piece.Value.Max-Piece.Value.HP;
            UE_LOG(LogTemp,Display,TEXT("Buried cannon ap=%d shells=%d loss=%.2f pass=%d"),
                Arms->AP,Arms->Shells,Loss,Arms->AP==1&&Arms->Shells==2&&Loss>0&&Plaza->FallingRockCount()==0);
            PC->ConsoleCommand(TEXT("quit"));
        }
        return;
    }
    if(FParse::Param(FCommandLine::Get(),TEXT("UndercutTrial")))
    {
        // Isolated gravity test. No explosion, gunfire, fracture event or
        // radial impulse is fired. A 60 cm roof spans a 40 m cavity.
        const FVector Site(-980.,35200.,0.);
        if(At(2.5f)){LastRocketTarget=Site;Observer=EObserver::Impact;}
        if(At(3.2f))Plaza->StreetReport();
        if(At(4.f))Plaza->Excavate(Site-FVector(0,0,2060.),2000.);
        // Then extend the void under the load-bearing bays. Keep the initial
        // failure separate so the falling tree and lamp can be inspected.
        if(At(6.1f))Plaza->Excavate(FVector(-760,36540,-2160),2100.);
        if(At(6.7f))Plaza->Excavate(FVector(210,36170,-1850),1800.);
        if(At(5.f)||At(8.f)||At(11.f))
        {
            Plaza->StreetReport();
            UE_LOG(LogTemp,Display,TEXT("Undercut t=%.2f floor=%.1f buildings=%d rocks=%d"),
                TestClock,Plaza->Ground(Site),Plaza->LiveServiceBodies(),Plaza->FallingRockCount());
        }
        if(At(11.5f))PC->ConsoleCommand(TEXT("quit"));
        return;
    }
    if(FParse::Param(FCommandLine::Get(),TEXT("AvenueTrial")))
    {
        // Actual elapsed time, independent of clamped gameplay dt and the capture encoder.
        static double LastFrame=0;
        const double WallNow=FPlatformTime::Seconds();
        if(!bBay&&LastFrame>0)
            UE_LOG(LogTemp,Display,TEXT("Avenue frame t=%.3f ms=%.2f"),TestClock,(WallNow-LastFrame)*1000.);
        LastFrame=WallNow;
        Key(EKeys::W,2.60f,.69f);
        Key(EKeys::Two,4.78f);
        static const bool WatchCollapse=FParse::Param(FCommandLine::Get(),TEXT("WatchCollapse"));
        struct FAvenueShot
        {
            const TCHAR* Id;
            FVector Aim;
            float Time;
            double Radius;
        };
        // Same controller, AP, projectile traces and spectator key. The first
        // follow-up catches airborne paving, the next targets the new floor.
        static const bool Rehit=FParse::Param(FCommandLine::Get(),TEXT("RoadSalvo"));
        const FAvenueShot Verge[]={
            {TEXT("Pavement"),FVector(-1010.,31830.,0.),6.60f,850.},
            {TEXT("Shoulder"),FVector(1220.,31830.,0.),9.08f,1050.},
            {TEXT("Excavation"),FVector(70.,31780.,-1310.),17.20f,1250.}
        };
        const FAvenueShot Shots[]={
            {TEXT("Arcade"),FVector(-700.,35600.,992.),6.60f,1200.},
            {TEXT("East"),FVector(4580.,35600.,1430.),18.00f,1100.},
            {TEXT("Median"),FVector(210.,31450.,0.),27.40f,850.}
        };
        for(int32 I=0;I<UE_ARRAY_COUNT(Shots);++I)
        {
            if(WatchCollapse&&I>0)break;
            const auto& Shot=Rehit?Verge[I]:Shots[I];
            const bool Building=!Rehit&&I<2;
            const float T=Shot.Time;
            if(TestClock>T-2.30f&&TestClock<T-.20f&&Observer==EObserver::Helm&&bCockpit)
            {
                const FRotator Delta=((Shot.Aim-Lens->GetComponentLocation()).Rotation()-SightRay().Rotation()).GetNormalized();
                // A queued mouse delta does not affect this frame's ray.
                // Limit gain per sample so two delayed input frames cannot
                // swing past the facade during a 10-15 fps hitch.
                const float Blend=FMath::Min(.23f,1.f-FMath::Exp(-11.f*Dt));
                auto Axis=[&](FKey Which,float Amount)
                {
                    PC->InputKey(FInputKeyEventArgs(Client->Viewport,FInputDeviceId::CreateFromInternalId(0),
                        Which,Amount,Dt,1,FPlatformTime::Cycles64()));
                };
                Axis(EKeys::MouseX,Delta.Yaw*Blend/(.19f*.07f));
                Axis(EKeys::MouseY,Delta.Pitch*Blend/(.16f*.07f));
            }
            if(At(T-.11f))
            {
                FHitResult Facade;
                const FVector End=AimPoint(&Facade);
                const bool Service=Facade.GetComponent()&&Facade.GetComponent()->ComponentHasTag(TEXT("CantonServiceFacade"));
                const bool Aimed=Facade.bBlockingHit&&FVector::Dist2D(End,Shot.Aim)<Shot.Radius&&
                    (Building?Service:!Service&&Facade.GetActor()==Plaza);
                if(I==2)AvenueCutBegin=Plaza->CutCount();
#if !WITH_EDITOR
                UE_LOG(LogTemp,Display,TEXT("Avenue input id=%s isolated=%d"),Shot.Id,Client->IgnoreInput());
#endif
                UE_LOG(LogTemp,Display,TEXT("Avenue sight id=%s t=%.2f base=%s eye=%s aim=%s end=%s material=%s ap=%d missiles=%d pass=%d"),
                    Shot.Id,TestClock,*Frame().Base.ToString(),*Lens->GetComponentLocation().ToString(),
                    *Shot.Aim.ToString(),*End.ToString(),*GetNameSafe(Facade.GetComponent()),Arms->AP,Arms->Missiles,Aimed);
            }
            Key(EKeys::LeftMouseButton,T);
            Key(EKeys::O,T+.25f);
            if(At(T+4.14f))Plaza->StreetReport();
            if(I<2&&!WatchCollapse)Key(EKeys::Escape,T+(Rehit?(I==0?1.16f:5.1f):(I==0?9.57f:7.57f)));
            if(At(T+(Rehit&&I==0?1.02f:3.35f)))
            {
                const bool Landed=LastRocketTarget.IsSet()&&Rockets.IsEmpty()&&
                    FVector::Dist2D(LastRocketTarget.GetValue(),Shot.Aim)<Shot.Radius;
                const double Depth=Plaza->Ground(Shot.Aim);
                const bool Paid=Arms->AP==2-I&&Arms->Missiles==3-I;
                // A fully shattered building can leave no intact Chaos group.
                // Count only this target's lost structural bays, not the
                // neighbouring building's still-moving debris.
                int32 LostCells=0;
                if(Building)Plaza->VisitMapCells([&](FVector2D Center,FVector2D,float Loss)
                {
                    if(FVector2D::DistSquared(Center,FVector2D(Shot.Aim))<FMath::Square(1800.)&&Loss>.5f)++LostCells;
                });
                const bool Passed=Landed&&Paid&&Observer==EObserver::Impact&&Plaza->TowerStress==0&&
                    (Building?LostCells>0:Depth<Shot.Aim.Z-650.);
                if(I==2&&Landed&&AvenueCutBegin!=INDEX_NONE)
                {
                    const FVector Origin=LastRocketTarget.GetValue();
                    // Two old, overlapping building craters may connect to
                    // this one. Measure the new shot's own exposed footprint
                    // at the actual grade, and verify the live floor as well.
                    const auto Cuts=Plaza->CutsSince(AvenueCutBegin);
                    double Inner=6000.,Outer=0.;
                    int32 Samples=0;
                    for(int32 Ray=0;Ray<36;++Ray)
                    {
                        const FVector Dir=FVector::ForwardVector.RotateAngleAxis(Ray*10.,FVector::UpVector);
                        for(double Radius=50.;Radius<=6000.;Radius+=50.)
                        {
                            const FVector Point=Origin+Dir*Radius;
                            const double Level=Plaza->Grade(Point);
                            const FVector Lip(Point.X,Point.Y,Level);
                            const bool Open=Cuts.ContainsByPredicate([&](const FVector4& Cut){
                                return FVector::DistSquared(Lip,FVector(Cut))<Cut.W*Cut.W;
                            });
                            if(Open&&Plaza->Ground(Point)<Level-75.)continue;
                            Inner=FMath::Min(Inner,Radius);
                            Outer=FMath::Max(Outer,Radius);
                            ++Samples;
                            break;
                        }
                    }
                    UE_LOG(LogTemp,Display,TEXT("Avenue crater min=%.1f max=%.1f rays=%d"),Inner,Outer,Samples);
                }
                UE_LOG(LogTemp,Display,TEXT("Avenue result id=%s t=%.2f contact=%s floor=%.1f lost=%d bodies=%d ap=%d missiles=%d pass=%d"),
                    Shot.Id,TestClock,*LastRocketTarget.Get(FVector::ZeroVector).ToString(),Depth,LostCells,
                    Plaza->LiveServiceBodies(),Arms->AP,Arms->Missiles,Passed);
            }
        }
        Snap(5.98f,TEXT("AvenueHelm"));
        Snap(7.26f,TEXT("AvenueSouthApproach"));Snap(7.79f,TEXT("AvenueSouthImpact"));Snap(10.34f,TEXT("AvenueSouthRuins"));
        Snap(19.56f,TEXT("AvenueEastImpact"));Snap(21.86f,TEXT("AvenueEastRuins"));
        Snap(28.43f,TEXT("AvenueRoadImpact"));Snap(31.96f,TEXT("AvenueRoadCrater"));
        if(At(WatchCollapse?25.40f:Rehit?25.2f:33.40f))
        {
            // The player runs before Chaos contact processing. Take the
            // final ledger only after this world's last collision callbacks
            // and debris publication, including hits on the exit frame.
            const auto Handle=MakeShared<FDelegateHandle>();
            *Handle=FWorldDelegates::OnWorldTickEnd.AddWeakLambda(this,
                [this,PC,Handle](UWorld* World,ELevelTick,float)
            {
                if(World!=GetWorld())return;
                const FDelegateHandle Ticket=*Handle;
                UE_LOG(LogTemp,Display,TEXT("Avenue finish t=%.2f ap=%d missiles=%d bodies=%d towerStress=%.2f turn=%d"),
                    TestClock,Arms->AP,Arms->Missiles,Plaza->LiveServiceBodies(),Plaza->TowerStress,Battle->Turn);
                Plaza->StreetReport();
                if(auto* Effects=Plaza->FindComponentByClass<UCantonCollapseFX>())Effects->Report();
                UCantonBreakField::Report(*Plaza,false);
                PC->ConsoleCommand(TEXT("quit"));
                // Removing a weak delegate destroys its captures immediately.
                // The handle copy is local and no captures are used after this.
                FWorldDelegates::OnWorldTickEnd.Remove(Ticket);
            });
        }
        return;
    }
    if(FParse::Param(FCommandLine::Get(),TEXT("StreetTrial")))
    {
        // Same loadout and opening stance as flight.cjs street. Strafe
        // toward the services without crossing their foundations or
        // cutting through a previous crater. No position or camera writes.
        Key(EKeys::V,2.35f);
        Key(EKeys::A,2.60f,1.86f);
        Key(EKeys::Two,4.78f);
        struct FStreetShot
        {
            const TCHAR* Id;
            FVector Aim;
            float Time;
            double Radius;
        };
        // UE cm. The western crosswalk is (234,436) on the 1024 terrain sheet.
        const FStreetShot Shots[]={
            {TEXT("South"),FVector(-11808.875,3899.675,274.),6.60f,1500.},
            {TEXT("West"),FVector(-10985.,-3515.2,5.),13.00f,950.},
            {TEXT("Road"),FVector(-13900.,8600.,-510.),19.40f,650.}
        };
        for(int32 I=0;I<UE_ARRAY_COUNT(Shots);++I)
        {
            const auto& Shot=Shots[I];
            const float T=Shot.Time;
            if(TestClock>T-1.55f&&TestClock<T-.20f&&Observer==EObserver::Helm&&bCockpit)
            {
                const FRotator Delta=((Shot.Aim-Lens->GetComponentLocation()).Rotation()-SightRay().Rotation()).GetNormalized();
                const float Blend=1.f-FMath::Exp(-11.f*Dt);
                auto Axis=[&](FKey Which,float Amount)
                {
                    PC->InputKey(FInputKeyEventArgs(Client->Viewport,FInputDeviceId::CreateFromInternalId(0),
                        Which,Amount,Dt,1,FPlatformTime::Cycles64()));
                };
                Axis(EKeys::MouseX,Delta.Yaw*Blend/(.19f*.07f));
                Axis(EKeys::MouseY,Delta.Pitch*Blend/(.16f*.07f));
            }
            if(At(T-.11f))
            {
                FHitResult Facade;
                const FVector End=AimPoint(&Facade);
                const bool Service=Facade.GetComponent()&&Facade.GetComponent()->ComponentHasTag(TEXT("CantonServiceFacade"));
                const bool Aimed=Facade.bBlockingHit&&FVector::Dist2D(End,Shot.Aim)<Shot.Radius&&
                    (I<2?Service:!Service&&Facade.GetActor()==Plaza);
                UE_LOG(LogTemp,Display,TEXT("Street sight id=%s t=%.2f base=%s eye=%s aim=%s end=%s material=%s ap=%d missiles=%d pass=%d"),
                    Shot.Id,TestClock,*Frame().Base.ToString(),*Lens->GetComponentLocation().ToString(),
                    *Shot.Aim.ToString(),*End.ToString(),*GetNameSafe(Facade.GetComponent()),Arms->AP,Arms->Missiles,Aimed);
            }
            Key(EKeys::LeftMouseButton,T);
            Key(EKeys::O,T+.25f);
            if(I<2)Key(EKeys::Escape,T+4.57f);
            if(At(T+2.35f))
            {
                const bool Landed=LastRocketTarget.IsSet()&&Rockets.IsEmpty()&&
                    FVector::Dist2D(LastRocketTarget.GetValue(),Shot.Aim)<Shot.Radius;
                const double Depth=Plaza->Ground(Shot.Aim);
                const bool Paid=Arms->AP==2-I&&Arms->Missiles==3-I;
                // A fully shattered building can leave no intact Chaos group.
                // Count only this target's lost structural bays, not the
                // neighbouring building's still-moving debris.
                int32 LostCells=0;
                if(I<2)Plaza->VisitMapCells([&](FVector2D Center,FVector2D,float Loss)
                {
                    if(FVector2D::DistSquared(Center,FVector2D(Shot.Aim))<FMath::Square(1800.)&&Loss>.5f)++LostCells;
                });
                const bool Passed=Landed&&Paid&&Observer==EObserver::Impact&&Plaza->TowerStress==0&&
                    (I<2?LostCells>0:Depth<Shot.Aim.Z-650.);
                UE_LOG(LogTemp,Display,TEXT("Street result id=%s t=%.2f contact=%s floor=%.1f lost=%d bodies=%d ap=%d missiles=%d pass=%d"),
                    Shot.Id,TestClock,*LastRocketTarget.Get(FVector::ZeroVector).ToString(),Depth,LostCells,
                    Plaza->LiveServiceBodies(),Arms->AP,Arms->Missiles,Passed);
            }
        }
        Snap(5.98f,TEXT("StreetHelm"));
        Snap(7.26f,TEXT("StreetSouthApproach"));Snap(7.79f,TEXT("StreetSouthImpact"));Snap(10.34f,TEXT("StreetSouthRuins"));
        Snap(14.56f,TEXT("StreetWestImpact"));Snap(16.86f,TEXT("StreetWestRuins"));
        Snap(20.43f,TEXT("StreetRoadImpact"));Snap(23.96f,TEXT("StreetRoadCrater"));
        if(At(25.40f))
        {
            UE_LOG(LogTemp,Display,TEXT("Street finish t=%.2f ap=%d missiles=%d bodies=%d towerStress=%.2f turn=%d"),
                TestClock,Arms->AP,Arms->Missiles,Plaza->LiveServiceBodies(),Plaza->TowerStress,Battle->Turn);
            UCantonBreakField::Report(*Plaza,false);
            PC->ConsoleCommand(TEXT("quit"));
        }
        return;
    }
    if(FParse::Param(FCommandLine::Get(),TEXT("PearlTrial")))
    {
        Key(EKeys::V,2.35f);Key(EKeys::P,3.30f);Key(EKeys::P,5.55f);
        Key(EKeys::Two,5.78f);
        const FVector South(-11808.875,3899.675,274),Ring(-717,2607,6000),Pier(-2585,-13,6000);
        auto AimAndFire=[&](FVector Mark,float T)
        {
            // Feed the player's actual input axes. Sight, muzzle, obstruction,
            // projectile collision and payment all run through normal play.
            if(TestClock>T-1.48f&&TestClock<T-.20f&&Observer==EObserver::Helm&&bCockpit)
            {
                const FRotator Delta=((Mark-Lens->GetComponentLocation()).Rotation()-SightRay().Rotation()).GetNormalized();
                auto Axis=[&](FKey Which,float Amount)
                {
                    PC->InputKey(FInputKeyEventArgs(Client->Viewport,FInputDeviceId::CreateFromInternalId(0),
                        Which,Amount,Dt,1,FPlatformTime::Cycles64()));
                };
                const float Blend=1.f-FMath::Exp(-11.f*Dt);
                Axis(EKeys::MouseX,Delta.Yaw*Blend/(.19f*.07f));
                Axis(EKeys::MouseY,Delta.Pitch*Blend/(.16f*.07f));
            }
            if(At(T-.11f))
            {
                FHitResult Hit;
                const auto End=AimPoint(&Hit);
                UE_LOG(LogTemp,Display,TEXT("Pearl sight t=%.2f base=%s eye=%s yaw=%.3f pitch=%.3f aim=%s end=%s part=%s ap=%d missiles=%d"),
                    TestClock,*Frame().Base.ToString(),*Lens->GetComponentLocation().ToString(),Yaw,Pitch,*Mark.ToString(),*End.ToString(),*GetNameSafe(Hit.GetComponent()),Arms->AP,Arms->Missiles);
            }
            Key(EKeys::LeftMouseButton,T);
            Key(EKeys::O,T+.28f);
            if(T<18)Key(EKeys::Escape,T+3.85f);
        };
        AimAndFire(South,7.55f);
        Snap(8.23f,TEXT("SouthApproach"));
        Snap(9.44f,TEXT("SouthImpact"));
        Snap(11.18f,TEXT("SouthCrater"));
        if(At(11.22f)&&LastRocketTarget.IsSet())
        {
            const FVector Mark=LastRocketTarget.GetValue();
            FHitResult FloorHit;
            FCollisionQueryParams Query(SCENE_QUERY_STAT(PearlOpening),true,this);
            const FVector Start=Mark+FVector(0,0,300),End=Mark-FVector(0,0,3600);
            FHitResult Front;
            const bool Open=Plaza->ActorLineTraceSingle(Front,Start,End,ECC_Visibility,Query);
            TInlineComponentArray<UProceduralMeshComponent*> Components(Plaza);
            bool Found=false;
            // Rubble can rest above the floor. Prove that the first hit cleared
            // the pedestal and independently measure the nearest actual soil.
            for(auto* Tile:Components)if(Tile->ComponentHasTag("CantonSoil"))
            {
                FHitResult H;
                if(Tile->LineTraceComponent(H,Start,End,Query)&&(!Found||H.Time<FloorHit.Time))
                {
                    FloorHit=H;
                    Found=true;
                }
            }
            const float Ground=Plaza->Ground(Mark);
            UE_LOG(LogTemp,Display,TEXT("Pearl opening first=%s frontZ=%.2f soilZ=%.2f floor=%.2f pass=%d"),
                *GetNameSafe(Front.GetComponent()),Front.ImpactPoint.Z,FloorHit.ImpactPoint.Z,Ground,
                Open&&Front.ImpactPoint.Z<-600&&Found&&Ground<-1200&&FMath::Abs(Ground-FloorHit.ImpactPoint.Z)<18);
        }
        AimAndFire(Ring,13.50f);
        AimAndFire(Pier,19.45f);
        Key(EKeys::P,21.75f);Key(EKeys::Escape,48.9f);
        Key(EKeys::Enter,49.35f);
        if(At(52.9f))
        {
            UE_LOG(LogTemp,Display,TEXT("Pearl finish t=%.2f AP=%d missiles=%d turn=%d towerStress=%.2f drop=%.1f services=%d"),TestClock,Arms->AP,Arms->Missiles,Battle->Turn,Plaza->TowerStress,Plaza->TowerDrop,Plaza->LiveServiceBodies());
            UCantonBreakField::Report(*Plaza,false);
            PC->ConsoleCommand(TEXT("quit"));
        }
        return;
    }
    if(FParse::Param(FCommandLine::Get(),TEXT("FractureTrial")))
    {
        FractureTrial(PC,Old);
        for(float T:{3.65f,10.15f,16.65f})
        {
            Key(EKeys::Five,T-.65f);
            Key(EKeys::LeftMouseButton,T);
        }
        return;
    }
    if(FParse::Param(FCommandLine::Get(),TEXT("ServiceTrial")))
    {
        auto Roof=[&](FVector Center)
        {
            FHitResult Hit;
            FCollisionQueryParams Q(SCENE_QUERY_STAT(ServiceTrial),true,this);
            GetWorld()->LineTraceSingleByChannel(Hit,Center+FVector(0,0,1600),Center-FVector(0,0,600),ECC_Visibility,Q);
            return Hit.GetActor()==Plaza?Hit.ImpactPoint.Z:-10000.;
        };
        const FVector West(-10985,-3515.2,0),South(-11809,3899.675,0);
        // Probe visible panels and the neighbouring frame through the same contact
        // handler as a direct shot. No damage or synthetic audio event is injected.
        if(bAudioTrace)
        {
            auto ProbeFacade=[&](FVector Target,int32 Expected)
            {
                FHitResult Hit;
                FCollisionQueryParams Q(SCENE_QUERY_STAT(ServiceMaterial),true,this);
                Q.bReturnFaceIndex=true;
                GetWorld()->LineTraceSingleByChannel(Hit,Target+FVector(155,0,0),Target-FVector(100,0,0),ECC_Visibility,Q);
                auto* Mesh=Hit.GetComponent();
                int32 Section=INDEX_NONE;
                if(Mesh&&Hit.FaceIndex>=0&&Mesh->ComponentHasTag(TEXT("CantonServiceFacade")))
                    Mesh->GetMaterialFromCollisionFaceIndex(Hit.FaceIndex,Section);
                UE_LOG(LogTemp,Display,TEXT("Service facade slot=%d expected=%d pass=%d"),Section,Expected,Section==Expected);
                if(Hit.bBlockingHit)ReportContact(0,Hit.ImpactPoint,Hit,false);
            };
            if(At(2.24f))ProbeFacade(West+FVector(800,72,-140),1);
            if(At(2.45f))ProbeFacade(South+FVector(1300,116,220),2);
            if(At(2.68f))ProbeFacade(South+FVector(1300,262.5,220),3);
            if(At(2.87f))ProbeFacade(South+FVector(1300,116,52),0);
        }
        if(At(2.65f))
        {
            const double A=Roof(West+FVector(120,55,0)),B=Roof(South+FVector(25,35,0));
            UE_LOG(LogTemp,Display,TEXT("Service roofs %.1f %.1f pass=%d"),A,B,A>15&&A<260&&FMath::Abs(B-375.5)<2&&Plaza->LiveServiceBodies()==0);
        }
        // 去掉首层柱截面，避开上层楼板。仅破坏第二座，检查刚体分组和隔离。
        for(int I=0;I<16;++I)if(At(3+.09f*I))
            Plaza->Fracture(South+FVector((I%4-1.5)*650,(I/4-1.5)*525,-204.5),148);
        if(At(5.2f))
        {
            const int Count=Plaza->LiveServiceBodies();
            UCantonBreakField::Report(*Plaza,false);
            const double A=Roof(West+FVector(120,55,0));
            UE_LOG(LogTemp,Display,TEXT("Service loss groups=%d pass=%d"),Count,Count>0&&A>15&&A<260&&Plaza->TowerStress==0);
            PC->ConsoleCommand(TEXT("quit"));
        }
        return;
    }
    if(Controls)
    {
        auto Check=[&](const TCHAR* Name,bool Value){UE_LOG(LogTemp,Display,TEXT("Input check %s pass=%d"),Name,Value);};
        auto Pan=[&](float T,float X)
        {
            if(At(T))PC->InputKey(FInputKeyEventArgs(Client->Viewport,FInputDeviceId::CreateFromInternalId(0),
                EKeys::MouseX,X,Dt,1,FPlatformTime::Cycles64()));
        };
        if(At(2.32f))Check(TEXT("deploy"),!bBay&&!Gantry&&Frame().Parts.FindChecked("Body").Mesh->GetComponentLocation().Z<10000);
        if(Record)
        {
            Key(EKeys::V,2.04f);Key(EKeys::V,3.86f);Key(EKeys::One,5.12f);
        }
        else
        {
        Key(EKeys::H,2.45f);Key(EKeys::Three,2.83f);Key(EKeys::LeftMouseButton,2.92f);
        Snap(3.12f,TEXT("Help"));
        if(At(3.21f))Check(TEXT("help"),bHelp&&!bEntry&&!bDrawingBeam&&Arms->AP==3);
        Key(EKeys::Escape,3.39f);Key(EKeys::Three,3.8f);Key(EKeys::Escape,4.2f);
        if(At(4.1f))Check(TEXT("entry"),!bHelp&&bEntry);
        Key(EKeys::LeftMouseButton,4.6f,.6f);Key(EKeys::Escape,4.89f);
        if(At(5.5f))Check(TEXT("cancel"),!bDrawingBeam&&!bEntry&&Arms->AP==3&&Arms->Energy==3);
        }
        Key(EKeys::LeftMouseButton,5.65f);Snap(5.93f,TEXT("PulseFlash"));
        if(At(6.18f))Check(TEXT("pulse"),!bSweeping&&Arms->AP==2&&Arms->Energy==3);
        // 以真实鼠标轴走过敌机两侧，避免把准星附近的一次小抖动当成长距离扫射。
        Pan(6.25f,-560);
        Key(EKeys::LeftMouseButton,6.66f,1.f);
        Pan(6.95f,530);Pan(7.15f,590);
        Snap(7.48f,TEXT("SweepPath"));
        if(At(7.5f))Check(TEXT("preview"),bDrawingBeam&&FVector::Dist(BeamFrom,BeamTo)>500&&Arms->AP==2);
        Snap(7.95f,TEXT("SweepCharge"));Snap(8.3f,TEXT("SweepStart"));Snap(9.02f,TEXT("SweepMiddle"));Snap(9.8f,TEXT("SweepEnd"));
        if(bSweeping&&NextBeamStep>0&&!bCheckedSweep)
        {
            bCheckedSweep=true;
            Check(TEXT("sweep"),BeamSteps>=36&&Beam->IsVisible()&&Arms->AP==0&&Arms->Energy==1);
        }
        Snap(10.34f,TEXT("SweepDone"));
        if(At(10.51f))Check(TEXT("released"),!bSweeping&&!Beam->IsVisible()&&NextBeamStep>=37&&Battle->Turn==1&&!Battle->bEnemyTurn);
        if(Record){if(At(11.9f))PC->ConsoleCommand(TEXT("quit"));return;}
        Key(EKeys::RightMouseButton,10.8f,.12f);
        if(At(11.34f))Check(TEXT("zoom-tap"),bZoom&&Optic>.95f);
        Key(EKeys::RightMouseButton,11.5f,.23f);Pan(11.62f,160);
        if(At(12.12f))Check(TEXT("zoom-drag"),bZoom&&Optic>.95f&&!bSweeping);
        if(At(12.32f))PC->ConsoleCommand(TEXT("quit"));
        return;
    }
    if(Kits)
    {
        if(At(2.29f))UE_LOG(LogTemp,Display,TEXT("Workshop held click pass=%d"),!bBay&&PC->IsInputKeyDown(EKeys::LeftMouseButton)&&bDeckConsumed&&Arms->AP==3&&Arms->Missiles==4&&Rockets.IsEmpty());
        if(At(2.7f))UE_LOG(LogTemp,Display,TEXT("Light deployment pass=%d"),!bBay&&!bDeckConsumed&&Frame().Hull()==72&&Arms->CanUse(EMechAction::Gun));
        Key(EKeys::Five,3);Key(EKeys::LeftMouseButton,3.4f);
        if(At(6))PC->ConsoleCommand(TEXT("quit"));
        return;
    }
    if(FParse::Param(FCommandLine::Get(),TEXT("RamTrial")))
    {
        if(At(2.25f))
        {
            Frame().Base=FVector(0,7050,0);
            Battle->Rival->Frame().Base=FVector(6400,14200,0);
            Frame().Yaw=Yaw=-90;
            Frame().bAnchored=false;
            Paths[0].Active=false;
        }
        Key(EKeys::W,2.75f,3.95f);
        Snap(5.55f,TEXT("Ram"));
        if(At(7.4f))
        {
            const bool Good=Frame().Base.Y<2600&&Drive->RangeLeft<3000&&Frame().Hull()==100;
            UE_LOG(LogTemp,Display,TEXT("Ram end y=%.0f pass=%d remaining=%.1f hull=%.1f"),Frame().Base.Y,Good,Drive->RangeLeft,Frame().Hull());
        }
        if(At(7.7f))PC->ConsoleCommand(TEXT("quit"));
        return;
    }
    if(ContactTrial)
    {
        if(At(2.25f))
        {
            Frame().Base=FVector(-3000,12500,0);
            Battle->Rival->Frame().Base=FVector(2450,12500,0);
            Frame().Yaw=Yaw=Battle->Rival->Frame().Yaw=90;
            Frame().bAnchored=Battle->Rival->Frame().bAnchored=false;
            for(auto& Unit:Shoulders)for(auto& Track:Unit)Track.Active=false;
        }
        Key(EKeys::A,2.75f,1.36f);
        Snap(3.36f,TEXT("Approach"));if(ContactCount==1&&ContactAge>.005f&&ContactAge<.069f)Snap(TestClock,TEXT("Contact"));Snap(4.22f,TEXT("Recoil"));
        if(At(5.65f))
        {
            const auto& Rival=Battle->Rival->Frame();
            const bool Good=ContactCount==1&&LastContactSpeed>600&&Rival.Base.X>2600&&Rival.Fall==0&&Frame().Fall==0
                &&Rival.Hull()==100&&Frame().Hull()==100&&Freeze<=0&&Shock<.1f;
            UE_LOG(LogTemp,Display,TEXT("Contact result count=%d speed=%.0f rival=%.0f pass=%d"),ContactCount,LastContactSpeed,Rival.Base.X,Good);
        }
        if(At(6))PC->ConsoleCommand(TEXT("quit"));
        return;
    }
    if(Armory||Salvo||DamageTest||ShieldTest||Reserve)
    {
        auto Check=[&](const TCHAR* Name,bool Value)
        {
            UE_LOG(LogTemp,Display,TEXT("Armory check %s pass=%d"),Name,Value);
        };
        if(DamageTest)
        {
            static FVector Before;
            if(At(2.6f))
            {
                Check(TEXT("intact"),Arms->CanUse(EMechAction::Drill)&&Drive->Legs()==2);
                Armor->Strike("FootL",12);
                Check(TEXT("ankle"),Frame().Health("FootL")<1&&Frame().Health("FemurL")==1&&Frame().Health("FootR")==1);
                Armor->Strike("FemurL",30);
                Check(TEXT("shared"),Frame().Health("CalfL")==.5f&&Frame().Health("FootR")==1);
                Damage(0,"CalfL",Frame().Base,30,200);
                Check(TEXT("single-support"),Drive->Legs()==1&&Frame().Parts.FindChecked("FootL").Detached&&Drive->RangeLeft<=Arms->Build.Move*36.f&&!Arms->Equipped(EMechAction::Drill)&&!Arms->bSpent);
            }
            if(At(3.2f))
            {
                Damage(0,"FootR",Frame().Base,70,200);
                Check(TEXT("immobile"),Drive->Legs()==0&&Frame().Health("CalfR")==1&&Drive->RangeLeft==0&&Drive->RangeBudget()==0&&Drive->RangeFraction()==0&&Frame().Hull()==100&&!Battle->bEnded);
                Before=Frame().Parts.FindChecked("Rifle").Mesh->Bounds.Origin;
                Armor->Strike("Rifle",40);
                Armor->Strike("Skull",38);
                Armor->Strike("Cells",46);
                Check(TEXT("disabled"),!Arms->Equipped(EMechAction::Pulse)&&!Arms->Equipped(EMechAction::Hammer)&&!Arms->Equipped(EMechAction::Scout)&&!Arms->Equipped(EMechAction::Gun)&&Arms->CanUse(EMechAction::Burst));
            }
            Snap(4.5f,TEXT("Separation"));
            if(At(5.f))
            {
                const auto* Detached=Frame().Parts.FindChecked("Rifle").Mesh.Get();
                const float Travel=FVector::Dist(Before,Detached->Bounds.Origin);
                UE_LOG(LogTemp,Display,TEXT("Detached displacement %.0f"),Travel);
                Check(TEXT("separation"),Travel>200&&Detached->GetCollisionEnabled()==ECollisionEnabled::NoCollision);
                const FVector Contact=Battle->Rival->Frame().Base+FVector(0,0,1000);
                Blast(Contact,2800,1.52f,1,"FootR");
                Check(TEXT("direct-leg"),Battle->Rival->Drive->Legs()==1&&Battle->Rival->Frame().Hull()==77);
                Damage(0,"Basin",Frame().Base,99,200);
                Check(TEXT("alive"),!Battle->bEnded&&Frame().Hull()==1);
                Damage(0,"Body",Frame().Base,1,200);
                Check(TEXT("defeat"),Battle->bEnded&&Frame().Hull()==0);
            }
            if(At(5.6f))PC->ConsoleCommand(TEXT("quit"));
            return;
        }
        if(ShieldTest)
        {
            if(At(2.38f))
            {
                auto* Shield=Fittings[1].Get();
                const FTransform Plate=Shield->GetComponentTransform();
                const FVector Cap=Plate.TransformPosition(FVector(2600,-172.4,-456.86));
                const FVector Ahead=Plate.GetUnitAxis(EAxis::X);
                FHitResult Hit;
                FCollisionQueryParams Q(SCENE_QUERY_STAT(PlateTrial),true);
                const bool Block=GetWorld()->LineTraceSingleByChannel(Hit,Cap+Ahead*2500,Cap-Ahead*1500,ECC_Visibility,Q)
                    &&Hit.GetComponent()==Shield&&Shield->ComponentHasTag("ForeL");
                const auto ArmHP=[this](){return Frame().Sections.FindChecked("ArmL").HP;};
                const float Initial=ArmHP(),Core=Frame().Hull();
                if(Block)ResolveShot(1,true,false,Hit);
                Check(TEXT("plate-hit"),Block&&ArmHP()==Initial-11&&Frame().Hull()==Core);
                // Same attacker, exposed target. A frontal direction alone cannot invoke the plate.
                Damage(0,"Body",Frame().Parts.FindChecked("Body").Mesh->Bounds.Origin,9,220);
                Check(TEXT("plate-miss"),ArmHP()==Initial-11&&Frame().Hull()==Core-9);
            }
            Key(EKeys::W,2.6f,1.8f);
            Key(EKeys::C,4.2f);
            if(At(4.47f))Check(TEXT("charge-ready"),Arms->Selected==EMechAction::Charge&&Arms->AP==3&&Dash<=0);
            Key(EKeys::LeftMouseButton,4.6f);
            if(At(4.92f))Check(TEXT("guard"),ShieldGuard>.5f&&Fittings[1]->GetForwardVector().Dot(FRotator(0,Frame().Yaw,0).Vector())>.8);
            if(At(5.6f))Check(TEXT("charge"),Battle->Rival->Frame().Fall>0&&Arms->AP==1&&Arms->Energy==2);
            if(At(6.f))
            {
                Armor->Strike("FemurL",44);
                Check(TEXT("charge-disabled"),Drive->Legs()==1&&!Arms->Equipped(EMechAction::Charge)&&Arms->CanUse(EMechAction::Wall));
            }
            if(At(6.6f))PC->ConsoleCommand(TEXT("quit"));
            return;
        }
        if(Reserve)
        {
            Key(EKeys::Seven,2.35f);
            Key(EKeys::LeftMouseButton,2.8f,1.75f);
            Key(EKeys::Enter,4.9f);
            Key(EKeys::LeftMouseButton,7.f,1.75f);
            Key(EKeys::Enter,9.1f);
            if(At(11.2f))Check(TEXT("empty"),Arms->Bullets==0&&!Arms->CanUse(EMechAction::Burst)&&Arms->CanUse(EMechAction::Hammer));
            Key(EKeys::W,11.4f,3.48f);
            Key(EKeys::F,15.05f);Key(EKeys::LeftMouseButton,15.5f);
            if(At(16.7f))Check(TEXT("dry-hammer"),bSwingHit&&Arms->Bullets==0&&Arms->AP==2);
            if(At(17.f))PC->ConsoleCommand(TEXT("quit"));
            return;
        }
        if(Armory)
        {
            Key(EKeys::Four,2.4f);Snap(2.85f,TEXT("Scout"));Key(EKeys::Four,3.1f);
            if(At(2.9f))Check(TEXT("radar"),bScout);
            Key(EKeys::Seven,3.6f);Key(EKeys::Z,3.42f);
            auto VerticalSpan=[&](){
                const auto Size=Client->Viewport->GetSizeXY();
                return FMath::Tan(FMath::DegreesToRadians(Lens->FieldOfView*.5f))/FMath::Max(1.32f,float(Size.X)/Size.Y);
            };
            const float Normal=FMath::Tan(FMath::DegreesToRadians(29.5f));
            if(At(3.91f))Check(TEXT("magnification"),FMath::IsNearlyEqual(VerticalSpan()*2.5f,Normal,.005f)&&Optic>.99f);
            Key(EKeys::LeftMouseButton,4.f);
            Snap(4.15f,TEXT("BurstZoom"));
            Key(EKeys::V,4.38f);Snap(4.65f,TEXT("OpticZoom"));
            Key(EKeys::MouseScrollDown,4.71f);
            Key(EKeys::V,4.94f);
            if(At(5.17f))Check(TEXT("rotary"),Arms->RoundsFired==3&&Arms->Slide==0&&Arms->RotorAngle==90&&FMath::IsNearlyEqual(VerticalSpan(),Normal,.005f)&&!bCockpit);
            Key(EKeys::Two,5.f);Key(EKeys::LeftMouseButton,5.35f);
            if(At(6.5f))Check(TEXT("burst-rocket"),Arms->Bullets==15&&Arms->Missiles==3&&Arms->AP==1);
            Key(EKeys::Five,6.8f);Key(EKeys::LeftMouseButton,7.1f);
            if(At(7.5f))Check(TEXT("insufficient-ap"),Arms->Shells==3&&Arms->AP==1);
            Key(EKeys::Enter,7.9f);
            // Inventory is verified at Resume(), after BeginTurn() and before the next input.
            Key(EKeys::LeftShift,9.42f,.68f);Key(EKeys::RightMouseButton,9.6f,.38f);
            if(At(10.55f))Check(TEXT("sweep"),Arms->AP==1&&Arms->Energy==1&&!bSweeping);
            Key(EKeys::G,10.56f);Key(EKeys::LeftMouseButton,10.8f);
            if(At(12.6f))Check(TEXT("throw"),Arms->bSpent&&!Arms->Equipped(EMechAction::Drill)&&Arms->AP==0);
        }
        else
        {
            Key(EKeys::Six,2.7f);
            Key(EKeys::LeftMouseButton,3.2f);
            Key(EKeys::RightMouseButton,3.6f);
            if(At(3.95f))Check(TEXT("undo-free"),Mode&&Targets.IsEmpty()&&Arms->AP==3&&Arms->Salvos==2);
            // At 120 m the path budget includes the distance to the first mark.
            // Start on the near side of the rival, then paint three distinct legs.
            Key(EKeys::A,4.f,.36f);Key(EKeys::S,4.f,.36f);
            Key(EKeys::LeftMouseButton,4.45f);
            Key(EKeys::D,4.73f,.23f);Key(EKeys::LeftMouseButton,5.04f);
            Key(EKeys::S,5.3f,.29f);Key(EKeys::LeftMouseButton,5.75f);
            Key(EKeys::A,6.f,.28f);Key(EKeys::LeftMouseButton,6.45f);
            Snap(6.8f,TEXT("Route"));
            if(At(6.85f))Check(TEXT("four-targets"),Targets.Num()==4);
            Key(EKeys::SpaceBar,7.f);
            if(At(7.3f))Check(TEXT("salvo"),Rockets.Num()==3&&Targets.Num()==3&&Battle->Turn==1&&!Battle->bEnemyTurn&&Arms->AP==1&&Arms->Energy==2&&Arms->Salvos==1);
            if(At(15.f))Check(TEXT("sequence"),Targets.IsEmpty()&&!Busy()&&Battle->Turn==1&&!Battle->bEnemyTurn);
            Key(EKeys::X,15.03f);Key(EKeys::LeftMouseButton,15.3f);
            if(At(15.8f))Check(TEXT("wall"),Barrier&&WallLife==66.f&&Arms->AP==0&&Arms->bSpent&&!Arms->Equipped(EMechAction::Charge)
                &&Fittings[1]->GetCollisionEnabled()==ECollisionEnabled::NoCollision);
            Key(EKeys::W,16.f,1.6f);
            if(At(17.9f))Check(TEXT("blocked"),Barrier&&(WallPos-Frame().Base).Dot(WallNormal)>1350&&Drive->RangeLeft<Arms->Build.Move*100.f);
            Key(EKeys::Enter,18.f);
            if(At(20.f))Check(TEXT("wall-turn"),Battle->Turn==2&&Arms->Energy==3&&Arms->Salvos==1&&Arms->bSpent&&Barrier&&WallLife==39.f);
        }
        if(At(Armory?13.f:20.5f))PC->ConsoleCommand(TEXT("quit"));
        return;
    }
    if(Tower)
    {
        // Structural load test, deliberately separate from input playback.
        for(int i=-3;i<=3;i++)if(At(3+.19f*(i+3)))
        {
            Plaza->Fracture(FRotator(0,90+15*i,0).Vector()*3200+FVector(0,0,1300),1340);
            UE_LOG(LogTemp,Display,TEXT("Load trial stress %.2f"),Plaza->TowerStress);
        }
        Snap(9,TEXT("Buckle"));Snap(16,TEXT("Rubble"));
        if(At(8.8f))UCantonBreakField::Report(*Plaza,true);
    }
    else if(Tunnel)
    {
        if(Record)
        {
            Key(EKeys::Three,3.05f);Key(EKeys::LeftMouseButton,3.68f);
            Key(EKeys::W,6.53f,3.2f);Key(EKeys::SpaceBar,10.24f);
            Snap(8,TEXT("BoreView"));Snap(12.14f,TEXT("BoreRise"));
            if(At(16.f))PC->ConsoleCommand(TEXT("quit"));
            return;
        }
        Key(EKeys::Three,2.3f);Key(EKeys::RightMouseButton,2.65f);
        if(At(2.95f))UE_LOG(LogTemp,Display,TEXT("Bore cancel pass=%d"),!bEntry&&Arms->AP==3&&Drilling==0);
        Key(EKeys::Three,3.1f);Snap(3.41f,TEXT("Entry"));Key(EKeys::LeftMouseButton,3.6f);
        Key(EKeys::W,6.4f,2.6f);
        if(At(8.1f))
        {
            const float Budget=Drive->RangeBudget(),Left=Drive->RangeLeft,Fraction=Drive->RangeFraction();
            // Reconstruct the distance to a tenth of a millimetre. An absolute
            // ratio epsilon below one float ULP depends on how division rounds.
            const bool Ok=Budget==13900&&Left>7400&&Fraction<1&&FMath::IsNearlyEqual(Fraction*Budget,Left,.01f);
            UE_LOG(LogTemp,Display,TEXT("Bore gauge moving pass=%d left=%.6f budget=%.6f fraction=%.9f delta=%.9f"),Ok,Left,Budget,Fraction,Fraction-Left/13900.f);
        }
        if(At(9.7f))UE_LOG(LogTemp,Display,TEXT("Bore grade depth=%.0f pass=%d"),Frame().Base.Z,Drilling==2&&Frame().Base.Z>-12200&&Arms->AP==1);
        Snap(8,TEXT("Tunnel"));
        Key(EKeys::Seven,9.72f,.11f);
        Key(EKeys::LeftMouseButton,9.96f,.13f);
        if(At(10.61f))
            UE_LOG(LogTemp,Display,TEXT("Tunnel volley ammo=%d ap=%d pass=%d"),Arms->Bullets,Arms->AP,
                Drilling==2&&Arms->Bullets==15&&Arms->AP==0&&Arms->RoundsFired==3);
        Key(EKeys::Enter,10.77f);
        Snap(12.31f,TEXT("BoreFight"));
        if(At(12.72f))UE_LOG(LogTemp,Display,TEXT("Bore gauge refreshed pass=%d"),Battle->Turn==2&&Drive->RangeBudget()==7400&&Drive->RangeLeft==7400&&Drive->RangeFraction()==1);
        // The rival now follows us underground. Return fire through the
        // normal first-person reticle, then close the actual horizontal gap.
        Key(EKeys::V,12.77f);
        Key(EKeys::One,13.04f);
        if(TestClock>13.1f&&TestClock<14.42f)
        {
            const FVector Mark=Battle->Rival->Frame().Parts.FindChecked("Body").Mesh->Bounds.Origin;
            const auto Delta=((Mark-Lens->GetComponentLocation()).Rotation()-SightRay().Rotation()).GetNormalized();
            const float Blend=1.f-FMath::Exp(-12.f*Dt);
            for(const auto& Input:{TPair<FKey,float>(EKeys::MouseX,Delta.Yaw/.19f),TPair<FKey,float>(EKeys::MouseY,Delta.Pitch/.16f)})
                PC->InputKey(FInputKeyEventArgs(Client->Viewport,FInputDeviceId::CreateFromInternalId(0),
                    Input.Key,Input.Value*Blend/.07f,Dt,1,FPlatformTime::Cycles64()));
        }
        Key(EKeys::LeftMouseButton,14.54f);
        Snap(14.77f,TEXT("BoreReturn"));
        Key(EKeys::W,15.1f,1.58f);
        Key(EKeys::SpaceBar,17);
        if(At(20.4f))UE_LOG(LogTemp,Display,TEXT("Bore gauge landing pass=%d"),!Drilling&&Drive->RangeFraction()==0&&Drive->RangeLeft==0);
        Snap(18.4f,TEXT("Cut"));Snap(20.5f,TEXT("Land"));
        Key(EKeys::Enter,21.f);
        Key(EKeys::Enter,24.65f);
        if(At(28.f))
        {
            const auto& E=*Battle->Rival;
            const auto Position=E.Frame().Base;
            const auto Support=Plaza->Ground(Position);
            UE_LOG(LogTemp,Display,TEXT("Tunnel pursuit return z=%.1f support=%.1f turn=%d pass=%d"),
                Position.Z,Support,Battle->Turn,!E.bBoring&&Position.Z>=-1000.&&
                FMath::Abs(Position.Z-Support)<120&&Battle->Turn>=4);
        }
    }
    else
    {
        // Exercise a ranged AI return before closing. From the 120 m spawn
        // a full approach leaves too little movement to clear the enemy barrel.
        if(!Record)Key(EKeys::Enter,2.35f);
        Snap(3,TEXT("External"));
        Key(EKeys::V,3.4f);Snap(4,TEXT("Inside"));
        Key(EKeys::V,4.4f);
        Key(EKeys::W,4.9f,Record?5.18f:4.41f);Snap(6.45f,TEXT("Stride"));
        Key(EKeys::F,10.38f);Key(EKeys::LeftMouseButton,10.76f);Snap(11.30f,TEXT("Breaker"));
        Key(EKeys::Five,Record?13.07f:12.10f);
        if(At(Record?13.4f:12.42f))UE_LOG(LogTemp,Display,TEXT("Canton hammer to cannon pass=%d"),Arms->Selected==EMechAction::Gun&&Arms->AP==2);
        Key(EKeys::LeftMouseButton,Record?13.50f:12.60f,Record?.16f:1.35f);
        if(Record){if(At(16.45f))PC->ConsoleCommand(TEXT("quit"));return;}
        // Back off with this turn's remaining movement.
        Key(EKeys::S,12.94f,1.1f);
        Key(EKeys::Enter,14.25f);
        Key(EKeys::LeftMouseButton,17,1.9f);
        Key(EKeys::One,18.95f);Key(EKeys::LeftMouseButton,19.25f,.69f);
        if(!Battle->bEnded)Key(EKeys::Enter,20.45f);
        Key(EKeys::LeftMouseButton,22.7f,1.35f);
        Snap(24.5f,TEXT("Result"));
        Key(EKeys::Enter,25.1f);
    }
    if(!bBay)
    {
        FIntPoint Size=Client->Viewport->GetSizeXY();
        UE_LOG(LogTemp,Display,TEXT("Sample %.3f %dx%d dt=%.2f dist=%.0f turn=%d final=%d hp=%.0f enemy=%.0f"),TestClock,Size.X,Size.Y,1000*Dt,FVector::Dist2D(Frame().Base,Battle->Rival->Frame().Base),Battle->Turn,Battle->bEnded,Frame().Hull(),Battle->Rival->Frame().Hull());
    }
    if(At(Tunnel?29.f:Tower?21.5f:27.f))PC->ConsoleCommand(TEXT("quit"));
}
#endif
