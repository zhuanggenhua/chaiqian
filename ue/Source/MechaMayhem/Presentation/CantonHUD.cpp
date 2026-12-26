#include "../CantonBattle.h"
#include "BayLayout.h"
#include "../SeismicContact.h"
#include "../Breakout.h"
#include "PlanLayout.h"
#include "../SalvoRoute.h"
#include "DeckGlass.h"
#include "CantonGlyphs.h"
#include "Engine/Canvas.h"
#include "Engine/Texture2D.h"
#include "Engine/StaticMeshActor.h"
#include "Components/StaticMeshComponent.h"
#include "GameFramework/PlayerController.h"

void ACantonHUD::BeginPlay()
{
    Super::BeginPlay();
    TerrainChart=LoadObject<UTexture2D>(nullptr,TEXT("/Game/Finish/HUD/T_Survey.T_Survey"));
    if(!TerrainChart){UE_LOG(LogTemp,Error,TEXT("Tactical chart terrain missing"));}
    else UE_LOG(LogTemp,Display,TEXT("Tactical chart terrain=%dx%d"),TerrainChart->GetSizeX(),TerrainChart->GetSizeY());
    Words=LoadObject<UTexture2D>(nullptr,TEXT("/Game/Finish/HUD/T_Bay.T_Bay"));
    Glyphs=LoadObject<UTexture2D>(nullptr,TEXT("/Game/Finish/HUD/T_Instrument.T_Instrument"));
    Commands=LoadObject<UTexture2D>(nullptr,TEXT("/Game/Finish/HUD/T_Command.T_Command"));
    Assembly=LoadObject<UTexture2D>(nullptr,TEXT("/Game/Finish/HUD/T_Assembly.T_Assembly"));
    UE_LOG(LogTemp,Display,TEXT("Flight deck commands=%d thumbnails=%d"),Commands!=nullptr,Assembly!=nullptr);
    for(const TCHAR* Id:{TEXT("Body"),TEXT("Basin"),TEXT("Skull"),TEXT("FootL"),TEXT("FootR"),TEXT("CalfL"),TEXT("CalfR"),TEXT("FemurL"),TEXT("FemurR"),TEXT("UpperL"),TEXT("UpperR"),TEXT("ForeL"),TEXT("ForeR"),TEXT("MountL"),TEXT("MountR"),TEXT("Gun"),TEXT("Rifle"),TEXT("Coupling"),TEXT("Cells")})
    {
        const FString Asset=FString::Printf(TEXT("/Game/Finish/HUD/T_Part_%s.T_Part_%s"),Id,Id);
        if(auto* T=LoadObject<UTexture2D>(nullptr,*Asset)) Silhouette.Add(FName(Id),T);
    }
#if WITH_EDITOR
    // AHUD draws the texture resource directly. On a cold editor launch LoadObject
    // can return the transparent default resource while the atlas is compiling.
    int32 Pending=0;
    auto Prepare=[&](UTexture2D* Texture)
    {
        if(!Texture||!Texture->IsCompiling())return;
        ++Pending;
        Texture->BlockOnAnyAsyncBuild();
        Texture->WaitForPendingInitOrStreaming();
    };
    Prepare(TerrainChart);
    Prepare(Words);
    Prepare(Glyphs);
    Prepare(Commands);
    Prepare(Assembly);
    for(const auto& Pair:Silhouette)Prepare(Pair.Value);
    UE_LOG(LogTemp,Display,TEXT("Pilot HUD textures completed on first use=%d"),Pending);
#endif
    UE_LOG(LogTemp,Display,TEXT("Pilot instruments %d glyphs=%d words=%d"),Silhouette.Num(),Glyphs!=nullptr,Words!=nullptr);
}
void ACantonHUD::Label(const FString& Text,float X,float Y,float H,FLinearColor Tint,float Align)
{
    if(!Glyphs) return;
    static const FString Keys=TEXT("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ-/.%+<>:[]");
    X-=Text.Len()*H*.59f*Align;
    for(TCHAR Ch:Text)
    {
        int32 Index=0;
        if(Keys.FindChar(Ch,Index))
            DrawTexture(Glyphs,X,Y,H*2/3,H,(Index%16)/16.f,(Index/16)*.1875f,.0625f,.1875f,Tint);
        X+=H*.59f;
    }
}
void ACantonHUD::Arc(float X,float Y,float R,float A,float B,FLinearColor C,float W)
{
    int N=FMath::Max(2,FMath::CeilToInt(FMath::Abs(B-A)/5.f));
    FVector2D Last=FVector2D::ZeroVector;
    for(int i=0;i<=N;i++)
    {
        float T=FMath::DegreesToRadians(A+(B-A)*i/N);
        FVector2D V(X+R*FMath::Cos(T),Y+R*FMath::Sin(T));
        if(i) DrawLine(Last.X,Last.Y,V.X,V.Y,C,W);
        Last=V;
    }
}
void ACantonHUD::Plate(float X,float Y,float W,float H,float Cut,FLinearColor Fill,FLinearColor Edge)
{
    CantonGlass::Bevel(Canvas,X,Y,W,H,Cut,Fill,Edge,1.f);
}
void ACantonHUD::DrawHUD()
{
    Super::DrawHUD();
    auto* P=Cast<ACantonPilot>(GetOwningPawn());
    if(!P || !P->bReady || !Canvas) return;
    const float W=Canvas->SizeX,H=Canvas->SizeY,S=FMath::Min(W/1560.f,H/900.f);
    if(P->bBay){Garage(P,W,H,S);return;}
    if(P->Battle->bEnded||P->bHelp){Debrief(P,W,H,S);return;}
    if(P->Observer!=ACantonPilot::EObserver::Helm)return;
#if !UE_BUILD_SHIPPING
    // RimTrial is an external close-up of the other machine. Never attach the
    // pilot's reticle, armour or navigation instruments to the subject's shot.
    if(P->bFractureCamera&&FParse::Param(FCommandLine::Get(),TEXT("RimTrial")))
    {
        const auto& Target=P->Battle->Rival->Frame();
        const float Y=H*.89f, X=.5f*W;
        CantonGlass::Panel(Canvas,X-228*S,Y,456*S,47*S,S);
        int32 I=0;
        for(FName Key:{FName("FootL"),FName("FootR"),FName("Body")})
        {
            const float Health=Target.Health(Key);
            const float L=X+(-214+150*I)*S;
            const auto Tint=CantonGlass::SRGB(Health<.999f?0xffa562:0xb2f3ff);
            Label(FString::Printf(TEXT("%s %3d%%"),I==0?TEXT("L FOOT"):I==1?TEXT("R FOOT"):TEXT("CORE"),FMath::CeilToInt(100*Health)),L,Y+7*S,18*S,Tint);
            DrawRect(CantonGlass::SRGB(0x385360),L,Y+32*S,128*S,4*S);
            DrawRect(Tint,L,Y+32*S,128*S*Health,4*S);
            ++I;
        }
        return;
    }
#endif
    Telemetry(P,W,H,S);
    Instruments(P,W,H,S);
    const float X=W*.5f;
    const FLinearColor Ice(.54f,.92f,.96f,.94f),White(.92f,.98f,1,.97f),Orange(1,.48f,.145f),Red(1,.095f,.048f),Ink(.003f,.012f,.019f,.77f),Edge(.37f,.75f,.79f,.39f);
    const auto& A=P->Frame();
    if(P->bMuted||P->bReduced)Label(P->bMuted?TEXT("MUTE"):TEXT("LOW FX"),40*S,87*S,16*S,Orange);
    const CantonBay::FPlanLayout Plan{W,H,S};
    const auto Bar=Plan.Bar();
    if(P->Mode||P->bEntry)CantonGlass::Panel(Canvas,Bar.X,Bar.Y,Bar.W,Bar.H,S);
    float U=0,V=0;
    const bool Mouse=P->bDeckCursor&&PlayerOwner->GetMousePosition(U,V);
    auto Hotkey=[&](int Index,const TCHAR* Key,const TCHAR* Title,bool Available=true)
    {
        auto B=Plan.Key(Index);
        if(P->bEntry)B.W*=2;
        const bool Hover=Available&&Mouse&&B.Contains(U,V);
        if(Hover)DrawRect(Edge,B.X,B.Y,B.W,B.H);
        if(Index>0)DrawRect(Edge,B.X,B.Y+6*S,S,B.H-12*S);
        Label(Key,B.X+B.W*.5f-1*S,B.Y+10*S,17*S,Available?Orange:Edge,1);
        CantonHUDArt::Caption(Canvas,Title,B.X+B.W*.5f+6*S,B.Y+9*S,18*S,Available?White:Edge);
    };
    if(P->bEntry)
    {
        const auto C=P->ValidEntry()?Orange:Red;
        FVector2D Prev=FVector2D::ZeroVector;
        bool Visible=false;
        for(int i=0;i<=48;++i)
        {
            const double Angle=i*PI/24;
            const FVector Point=P->Entry+FVector(FMath::Cos(Angle),FMath::Sin(Angle),0)*3128*A.Scale+FVector(0,0,25);
            FVector2D Pt;
            const bool InView=PlayerOwner->ProjectWorldLocationToScreen(Point,Pt,true);
            if(Visible&&InView)DrawLine(Prev.X,Prev.Y,Pt.X,Pt.Y,C,2*S);
            Visible=InView;
            if(InView)Prev=Pt;
        }
        Hotkey(0,TEXT("M1 / 3"),TEXT("钻入"),P->ValidEntry());
        Hotkey(2,TEXT("ESC"),TEXT("取消"));
    }
    else if(P->Mode)
    {
        const double Distance=CantonSalvo::Length(A.Base,P->Targets);
        const bool Valid=CantonSalvo::Valid(Distance);
        Hotkey(0,TEXT("M1"),TEXT("标定"),P->CanMark());
        Hotkey(1,TEXT("M2"),TEXT("撤销"),!P->Targets.IsEmpty());
        Hotkey(2,TEXT("SPACE"),TEXT("执行"),Valid);
        Hotkey(3,TEXT("ESC"),TEXT("取消"));
        FVector2D Last=FVector2D::ZeroVector;
        PlayerOwner->ProjectWorldLocationToScreen(A.Base,Last,true);
        const FVector Previous=P->Targets.IsEmpty()?A.Base:P->Targets.Last();
        const double Predicted=Distance+(P->CanMark()?FVector::Dist2D(Previous,P->PlanCursor):0.);
        for(int j=0;j<=P->Targets.Num();++j)
        {
            const bool Cursor=j==P->Targets.Num();
            if(Cursor&&!P->CanMark())break;
            const FVector AtWorld=Cursor?P->PlanCursor:P->Targets[j];
            FVector2D Pt=FVector2D::ZeroVector,Rim=FVector2D::ZeroVector;
            const auto Color=Cursor?(CantonSalvo::Valid(Predicted)?Orange:Red):(Valid?Ice:Red);
            if(PlayerOwner->ProjectWorldLocationToScreen(AtWorld,Pt,true))
            {
                PlayerOwner->ProjectWorldLocationToScreen(AtWorld+FVector(0,2300,0),Rim,true);
                DrawLine(Last.X,Last.Y,Pt.X,Pt.Y,Color,1.5f*S);
                Arc(Pt.X,Pt.Y,FVector2D::Distance(Pt,Rim),0,360,Color,1.5f*S);
                Arc(Pt.X,Pt.Y,11*S,0,360,Ink,10*S);
                Arc(Pt.X,Pt.Y,13*S,0,360,Color,2*S);
                Label(Cursor?FString(TEXT("+")):FString::FromInt(j+1),Pt.X,Pt.Y-9*S,18*S,Color,.5f);
                Last=Pt;
            }
        }
        const auto Panel=Plan.Summary();
        CantonGlass::Panel(Canvas,Panel.X,Panel.Y,Panel.W,Panel.H,S);
        Icon(21,Panel.X+20*S,Panel.Y+17*S,28*S,Ice);
        for(int32 I=0;I<CantonSalvo::MaxPoints;++I)
        {
            const float NodeX=Panel.X+(68+18*I)*S;
            const auto Tint=I<P->Targets.Num()?Valid?Ice:Red:Edge;
            DrawRect(Tint,NodeX,Panel.Y+25*S,13*S,13*S);
            if(I>=P->Targets.Num())DrawRect(Ink,NodeX+2*S,Panel.Y+27*S,9*S,9*S);
        }
        Label(FString::Printf(TEXT("%.0f / 155 M"),Distance*.01),Panel.X+153*S,Panel.Y+8*S,22*S,Distance>0&&!Valid?Red:Ice);
        const TCHAR* Hint=Distance>CantonSalvo::MaxLength?TEXT("超程，右键撤销"):Distance<CantonSalvo::MinLength?
            TEXT("标定全程至少 5 米"):TEXT("空格执行");
        CantonHUDArt::Caption(Canvas,Hint,Panel.X+153*S,Panel.Y+35*S,16*S,Valid?White:Orange);
        if(P->CanMark())Label(FString::Printf(TEXT("+%.0f M"),(Predicted-Distance)*.01),Panel.X+371*S,Panel.Y+11*S,17*S,
            CantonSalvo::Valid(Predicted)?Orange:Red,1);
        FVector2D Foe;
        const auto& Rival=P->Battle->Rival->Frame();
        const auto Signal=FSeismicContact::Observe(*P,*P->Battle->Rival);
        if(PlayerOwner->ProjectWorldLocationToScreen(Signal.Position,Foe,true))
        {
            const auto Target=Plan.Target(Foe);
            const float Left=Target.X,Top=Target.Y;
            CantonGlass::Panel(Canvas,Left,Top,Target.W,Target.H,S);
            if(Mouse&&Target.Contains(U,V))DrawRect(Edge,Left,Top,Target.W,Target.H);
            Icon(17,Left+10*S,Top+8*S,22*S,Orange);
            if(Signal.Buried)CantonHUDArt::Caption(Canvas,TEXT("地下约 23 米内"),Left+39*S,Top+9*S,16*S,Orange);
            else Label(FString::Printf(TEXT("%d    %.0f M"),FMath::CeilToInt(Rival.Hull()),FVector::Dist2D(A.Base,Rival.Base)*.01),Left+153*S,Top+9*S,19*S,Orange,1);
        }
    }
    else if(!P->bScout&&!P->Battle->bEnemyTurn&&!P->Battle->bEnded&&!P->Busy())
    {
        if(P->Drilling==2)
        {
            const auto Contact=FSeismicContact::Observe(*P,*P->Battle->Rival);
            const FVector Delta=Contact.Position-A.Base;
            const float Direction=FRotator::NormalizeAxis(Delta.Rotation().Yaw-P->Yaw);
            FVector HitPoint;
            const bool InReach=!Contact.Buried&&!CantonBreakout::Contact(*P->Plaza,P->Battle->Rival->Frame(),
                CantonBreakout::Mouth(*P->Plaza,A),HitPoint).IsNone();
            const float Y=H*.086f;
            CantonGlass::Panel(Canvas,X-189*S,Y,378*S,45*S,S);
            Icon(20,X-175*S,Y+10*S,25*S,InReach?Orange:Ice);
            Label(FString::Printf(TEXT("%.0f M"),Delta.Size2D()*.01),X-137*S,Y+12*S,20*S,White);
            if(InReach)CantonHUDArt::Caption(Canvas,TEXT("可顶击"),X-62*S,Y+12*S,20*S,Orange);
            else Label(FString::Printf(TEXT("%s %d"),Direction<0?TEXT("<"):TEXT(">"),FMath::RoundToInt(FMath::Abs(Direction))),X-62*S,Y+12*S,20*S,Ice);
            Label(TEXT("SPACE / 3"),X+20*S,Y+13*S,17*S,Orange);
            Word(38,X+120*S,Y+10*S,21*S,White);
        }
    }
}
void ACantonHUD::Word(int Id,float X,float Y,float H,FLinearColor Tint)
{
    if(!Words||Id<0||Id>=54)return;
    const float Width=H*512/72;
    DrawTexture(Words,X,Y,Width,H,(Id%4)*.25f,(Id/4)*72.f/1024,.25f,72.f/1024,Tint);
}
