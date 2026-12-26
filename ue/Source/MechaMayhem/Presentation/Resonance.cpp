#include "Resonance.h"
#include "../CantonBattle.h"
#include "Components/AudioComponent.h"
#include "Camera/CameraComponent.h"
#include "Engine/World.h"
#include "Misc/CommandLine.h"
#include "Misc/Parse.h"
#include "Sound/SoundAttenuation.h"
#include "Sound/SoundWave.h"

namespace
{
    // Calibrated on the game master, including 3D attenuation and the engine
    // output stage. Preserve headroom where the lava and result cues coincide.
    constexpr float OutputGain(ECantonSfx Key,float Level)
    {
        switch(Key)
        {
        case ECantonSfx::Magma:
        case ECantonSfx::Defeat:
        case ECantonSfx::Victory:
        case ECantonSfx::Warning:
            return Level*1.55f;
        default:
            return Level*2.f;
        }
    }

    struct FCantonClip
    {
        const TCHAR* Id;
        bool Looping;
        float Interval;
        int32 Limit;
    };
    constexpr FCantonClip CantonClips[]={
#define CANTON_SFX(Name, Id, Loop, Interval, Limit) {TEXT(Id),Loop,Interval,Limit},
#include "Resonance.inl"
#undef CANTON_SFX
    };
    static_assert(UE_ARRAY_COUNT(CantonClips)==int32(ECantonSfx::Count));
}

void ACantonPilot::SetupAudio()
{
    bMuted=GetWorld()->URL.HasOption(TEXT("MuteFX"));
    bAudioTrace=FParse::Param(FCommandLine::Get(),TEXT("ResonanceTrace"));
    bAudioDevice=GetWorld()->AllowAudioPlayback()&&GetWorld()->GetAudioDeviceRaw()!=nullptr;
    int32 Loaded=0,Loops=0;
    for(const auto& Clip:CantonClips)
    {
        const FString Path=FString::Printf(TEXT("/Game/Finish/Resonance/%s.%s"),Clip.Id,Clip.Id);
        auto* Wave=LoadObject<USoundWave>(nullptr,*Path);
        if(!Wave||Wave->NumChannels!=1||Wave->Duration<=0||bool(Wave->bLooping)!=Clip.Looping)
        {
            UE_LOG(LogTemp,Error,TEXT("Resonance invalid wave %s expected loop=%d"),*Path,Clip.Looping);
            Wave=nullptr;
        }
        else
        {
            ++Loaded;
            Loops+=Clip.Looping;
        }
        Audio.Add(Wave);
    }
    UE_LOG(LogTemp,Display,TEXT("Resonance loaded=%d loops=%d device=%d muted=%d"),Loaded,Loops,bAudioDevice,bMuted);
}

void ACantonPilot::StopAudio()
{
    for(auto& Voice:Voices)
        if(auto* Source=Voice.Source.Get())Source->Stop();
    Voices.Reset();
    for(auto& Channel:Channels)Channel=FCantonChannel{};
    if(bAudioTrace)UE_LOG(LogTemp,Display,TEXT("Resonance stop_all muted=%d"),bMuted);
}

void ACantonPilot::EndPlay(const EEndPlayReason::Type Reason)
{
    StopAudio();
    Super::EndPlay(Reason);
}

UAudioComponent* ACantonPilot::StartVoice(Sfx Key,float Volume,float Rate,TOptional<FVector> At,float Fade,Sfx Group)
{
    auto* Wave=Audio[int32(Key)].Get();
    if(!Wave)return nullptr;
    const auto& Clip=CantonClips[int32(Key)];
    const bool DamageSound=Group!=Sfx::Count;
    if(!DamageSound)Group=Key;
    if(!bAudioDevice)
    {
        if(bAudioTrace)UE_LOG(LogTemp,Display,TEXT("Resonance routed=%s device=0"),Clip.Id);
        return nullptr;
    }
    Voices.RemoveAll([](const FCantonVoice& V){return !V.Source.IsValid()||!V.Source->IsPlaying();});
    // Sustained fire replaces the oldest tail without cutting other types of impact.
    int32 Count=0;
    for(const auto& V:Voices)Count+=V.Family==Group;
    if(Count>=CantonClips[int32(Group)].Limit)
    {
        const int32 Oldest=Voices.IndexOfByPredicate([Group](const FCantonVoice& V){return V.Family==Group;});
        if(DamageSound)Voices[Oldest].Source->FadeOut(.042f,0.f);
        else Voices[Oldest].Source->Stop();
        Voices.RemoveAt(Oldest);
    }
    auto* Source=NewObject<UAudioComponent>(this);
    Source->SetAutoActivate(false);
    Source->bAutoDestroy=true;
    Source->bStopWhenOwnerDestroyed=true;
    Source->bAllowSpatialization=At.IsSet();
    Source->SetSound(Wave);
    Source->SetPitchMultiplier(Rate);
    const float Gain=OutputGain(Key,Volume);
    Source->SetVolumeMultiplier(Gain);
    if(At)
    {
        // The chase camera is already ~140 metres behind the weapon.
        FSoundAttenuationSettings Space;
        Space.bSpatialize=true;
        Space.bAttenuate=true;
        const bool Small=Group==Sfx::Gravel||Group==Sfx::Scrap||Group==Sfx::GlassB;
        Space.AttenuationShapeExtents=FVector(DamageSound?(Small?2400:5000):17000,0,0);
        Space.FalloffDistance=DamageSound?(Small?24000.f:52000.f):92000.f;
        Space.NonSpatializedRadiusStart=2600;
        Space.NonSpatializedRadiusEnd=700;
        Source->AdjustAttenuation(Space);
        Source->SetWorldLocation(*At);
        if((bCockpit&&Observer==EObserver::Helm)||Drilling==2)
        {
            Source->SetLowPassFilterEnabled(true);
            Source->SetLowPassFilterFrequency(Drilling==2?4100.f:6500.f);
        }
    }
    Source->RegisterComponent();
    if(Fade>0)Source->FadeIn(Fade);
    else Source->Play();
    Voices.Add(FCantonVoice{Source,Group});
    if(bAudioTrace)UE_LOG(LogTemp,Display,TEXT("Resonance play=%s loop=%d world=%d gain=%.3f active=%d t=%.3f"),
        Clip.Id,Clip.Looping,At.IsSet(),Gain,Source->IsPlaying(),Elapsed);
    return Source;
}

void ACantonPilot::Cue(Sfx Key,float Volume,float Rate,TOptional<FVector> At)
{
    if(bMuted||Audio.IsEmpty())return;
    auto& Channel=Channels[int32(Key)];
    if(Elapsed<Channel.Next)return;
    Channel.Next=Elapsed+CantonClips[int32(Key)].Interval;
    check(!CantonClips[int32(Key)].Looping);
    Channel.Current=StartVoice(Key,Volume,Rate,At);
}

void ACantonPilot::Release(Sfx Key,float Fade)
{
    auto& Channel=Channels[int32(Key)];
    if(auto* Source=Channel.Current.Get())Source->FadeOut(Fade,0);
    Channel.Current.Reset();
    Channel.Gain=0;
    if(bAudioTrace)UE_LOG(LogTemp,Display,TEXT("Resonance release=%s fade=%.2f"),CantonClips[int32(Key)].Id,Fade);
}

void ACantonPilot::Loop(Sfx Key,float Gain,float Fade)
{
    check(CantonClips[int32(Key)].Looping);
    auto& Channel=Channels[int32(Key)];
    if(Gain<=0||!Audio[int32(Key)])
    {
        if(Channel.Gain>0)Release(Key,Fade);
        return;
    }
    if(Channel.Gain==0||(bAudioDevice&&!Channel.Current.IsValid()))
        Channel.Current=StartVoice(Key,Gain,1,{},Fade);
    else if(FMath::Abs(Channel.Gain-Gain)>.006f)
    {
        if(auto* Source=Channel.Current.Get())Source->SetVolumeMultiplier(OutputGain(Key,Gain));
    }
    else return;
    Channel.Gain=Gain;
}

void ACantonPilot::QueueBreakSound(Sfx Family,FVector At,float Strength)
{
    if(bMuted||bBay||Audio.IsEmpty()||Strength<=0.f)return;
    // Cull quiet clinks before they can consume the next strong contact.
    if((Family==Sfx::Scrap&&Strength<.38f)||(Family==Sfx::Gravel&&Strength<.45f))return;
    auto& Channel=Channels[int32(Family)];
    if(Elapsed<Channel.Next)return;
    Strength=FMath::Clamp(Strength,.01f,1.f);
    const float Weight=Strength/(1.f+float(FVector::DistSquared(At,Lens->GetComponentLocation()))/1.e8f);
    if(Weight>Channel.Priority)
    {
        Channel.HitAt=At;
        Channel.Strength=Strength;
        Channel.Priority=Weight;
    }
    ++Channel.Hits;
}

void ACantonPilot::FlushBreakSounds()
{
    // The first clip owns timing and concurrency for every take in its family.
    // Keep gameplay RNG independent of the amount of rubble that is audible.
    const auto Emit=[this](TConstArrayView<Sfx> Takes,float Gain,float BasePitch)
    {
        const Sfx Family=Takes[0];
        auto& Ch=Channels[int32(Family)];
        if(!Ch.Hits)return;
        const auto& Profile=CantonClips[int32(Family)];
        int32 Pick=0;
        if(Ch.LastTake!=INDEX_NONE)
        {
            Pick=BreakAudioRandom.RandRange(0,Takes.Num()-2);
            if(Pick>=Ch.LastTake)++Pick;
        }
        Ch.LastTake=Pick;
        const float Weight=FMath::Min(1.f,Ch.Strength+.065f*FMath::Min(5,Ch.Hits-1));
        const float Rate=BasePitch*BreakAudioRandom.FRandRange(.962f,1.045f)*(1.065f-.093f*Weight);
        const bool Detail=Family==Sfx::Gravel||Family==Sfx::Scrap;
        const float Response=Detail?Weight*Weight:.37f+.63f*Weight;
        const float Amplitude=Gain*Response*BreakAudioRandom.FRandRange(.91f,1.f);
        Ch.Next=Elapsed+Profile.Interval*BreakAudioRandom.FRandRange(1.f,Detail?1.86f:1.46f);
        Ch.Current=StartVoice(Takes[Pick],Amplitude,Rate,Ch.HitAt,0.f,Family);
        if(bAudioTrace)UE_LOG(LogTemp,Display,TEXT("Resonance break=%s take=%s hits=%d strength=%.3f pitch=%.3f t=%.3f"),
            Profile.Id,CantonClips[int32(Takes[Pick])].Id,Ch.Hits,Weight,Rate,Elapsed);
        Ch.Hits=0;
        Ch.Priority=0;
    };
    static constexpr Sfx Slabs[]={Sfx::CollapseB,Sfx::Slab,Sfx::SlabB,Sfx::SlabC,Sfx::SlabD};
    static constexpr Sfx Glass[]={Sfx::GlassB,Sfx::Pane,Sfx::PaneB};
    static constexpr Sfx Steel[]={Sfx::Scrap,Sfx::ScrapB};
    static constexpr Sfx Stone[]={Sfx::Gravel,Sfx::GravelB};
    static constexpr Sfx Road[]={Sfx::Paving,Sfx::PavingB};
    static constexpr Sfx Bend[]={Sfx::Stress,Sfx::StressB};
    static constexpr Sfx Tear[]={Sfx::Shear,Sfx::ShearB};
    Emit(Slabs,.345f,.94f);
    Emit(Glass,.142f,.977f);
    Emit(Steel,.123f,.865f);
    Emit(Stone,.143f,.895f);
    Emit(Road,.273f,.96f);
    Emit(Bend,.23f,.96f);
    Emit(Tear,.232f,.95f);
}

void ACantonPilot::UpdateAudio()
{
    if(bMuted||Audio.IsEmpty())return;
    FlushBreakSounds();
    const bool Active=!bBay&&!Battle->bEnded;
    const bool Helm=Observer==EObserver::Helm&&!bScout&&!Mode;
    const bool Tunnel=Active&&Helm&&Frame().Base.Z<-3000;
    const bool Cabin=Active&&Helm&&bCockpit;
    const bool Boring=Active&&!bHelp&&!Battle->bEnemyTurn&&
        ((Drilling==1&&ToolTime>.21f)||(Drilling==2&&Drive->Speed.Size()>40)||(Drilling==3&&ToolTime<1.45f));
    Loop(Sfx::HangarLoop,bBay?.23f:0);
    static const bool Rain=FParse::Param(FCommandLine::Get(),TEXT("Rain"));
    Loop(Rain?Sfx::CityLoop:Sfx::DayLoop,Active&&!Tunnel?(Cabin?.19f:.63f):0);
    Loop(Sfx::CockpitLoop,Cabin?.18f:0);
    Loop(Sfx::TunnelLoop,Tunnel?.23f:0);
    Loop(Sfx::EngineLoop,Active&&Helm?.11f+.12f*Frame().Movement:0);
    Loop(Sfx::Drill,Boring?.69f:0,.095f);
}
