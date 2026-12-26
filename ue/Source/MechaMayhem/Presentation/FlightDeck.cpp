#include "BayLayout.h"
#include "../SeismicContact.h"
#include "PlanLayout.h"
#include "CantonGlyphs.h"
#include "DeckGlass.h"
#include "Engine/Texture2D.h"
#include "GameFramework/PlayerController.h"
#include "ProceduralMeshComponent.h"

namespace CantonProjection
{
    void Make(TMap<FName,TObjectPtr<UTexture2D>>& Masks,const FCombatFrame& Frame,const FCombatFrame& Rival,
        const TArray<TObjectPtr<UProceduralMeshComponent>>& Fittings,UProceduralMeshComponent* Hinge);
}

namespace
{
    using ETool=EMechAction;
    using FDeckRect=CantonBay::FRect;
    using FPlaneMap=CantonGlass::FPlaneMap;

    struct FControl
    {
        ETool Action;
        FKey Input;
        const TCHAR* Key;
        const TCHAR* Title;
        const TCHAR* Hint;
    };

    const FControl& WeaponCell(int Index,bool Shield)
    {
        static const FControl Normal[]={
            {ETool::Pulse,EKeys::One,TEXT("1"),TEXT("光束炮"),TEXT("单击点射，拖动再松开横扫")},
            {ETool::Rocket,EKeys::Two,TEXT("2"),TEXT("直射火箭"),TEXT("左键瞄准发射")},
            {ETool::Drill,EKeys::Three,TEXT("3"),TEXT("掘进突袭"),TEXT("左键选点，空格破土")},
            {ETool::Scout,EKeys::Four,TEXT("4"),TEXT("侦察机"),TEXT("切换空中侦察")},
            {ETool::Gun,EKeys::Five,TEXT("5"),TEXT("重炮"),TEXT("左键瞄准发射")},
            {ETool::Barrage,EKeys::Six,TEXT("6"),TEXT("弹群轰击"),TEXT("标定一至四个目标，空格执行")},
            {ETool::Burst,EKeys::Seven,TEXT("7"),TEXT("机枪"),TEXT("按住左键连续射击")},
            {ETool::Hammer,EKeys::F,TEXT("F"),TEXT("战锤"),TEXT("左键划动松开挥击，Shift + 左键截击")},
            {ETool::ThrowBit,EKeys::G,TEXT("G"),TEXT("投射钻头"),TEXT("发射后本局无法掘进")}
        };
        static const FControl Charge{ETool::Charge,EKeys::C,TEXT("C"),TEXT("盾冲"),TEXT("左键向前突进")};
        static const FControl Wall{ETool::Wall,EKeys::X,TEXT("X"),TEXT("布墙"),TEXT("消耗臂盾，在前方展开掩体")};
        return Shield&&Index==2?Charge:Shield&&Index==8?Wall:Normal[Index];
    }

    struct FShortcut
    {
        FKey Input;
        int Icon;
        const TCHAR* Key;
        const TCHAR* Title;
    };
    const FShortcut& DeckLink(int Index)
    {
        static const FShortcut Links[]={
            {EKeys::V,19,TEXT("V"),TEXT("切换视角")},{EKeys::H,12,TEXT("H"),TEXT("驾驶手册")},
            {EKeys::M,13,TEXT("M"),TEXT("切换静音")},{EKeys::B,14,TEXT("B"),TEXT("返回机库")},
            {EKeys::R,15,TEXT("R"),TEXT("重新战斗")}
        };
        return Links[Index];
    }

    struct FDeckLayout
    {
        float W,H,S;
        bool Cab,Ground,Compact;
        float Sway,Pitch,Depth;
        FDeckRect Zone,Turn,Unit,Lock,Tools;
        FPlaneMap ZonePlane,UnitPlane,LockPlane,ToolPlane;
        FDeckLayout(bool InCockpit,bool Underground,float Width,float Height,float Scale,
            float HeadTurn,float HeadTilt,bool Reduced,bool Plan):
            W(Width),H(Height),S(Scale),
            Cab(InCockpit),Ground(Underground),Compact(W<=900.f||H<=525.f),
            Sway(Reduced||Plan?0.f:FMath::Clamp(HeadTurn,-2.f,2.f)),
            Pitch(Reduced||Plan?0.f:FMath::Clamp(HeadTilt,-1.f,2.f)),
            Depth(Plan?0.f:Cab?1.f:.46f)
        {
            Zone={W*(Compact?.015f:.022f),H*.0265f,(Compact||Ground?224:393)*S,49*S};
            Turn={W*.5f-182*S,H*.016f,364*S,43*S};
            Unit={(Cab?(Compact?.05f:.089f):.02f)*W,H-(Cab?.0375f:.03f)*H-176*S,280*S,176*S};
            Lock={W-(Compact?.02f:.03f)*W-237*S,H*.023f,237*S,139*S};
            Tools={W-(Cab?.046f:.02f)*W-502*S,H-(Cab?.062f:.03f)*H-136*S,502*S,136*S};
            if(Depth>0)
            {
                auto Projected=[&](FDeckRect R,float P,float Yaw,float Skew,float Tilt,float Relief)
                {
                    const float K=Depth*Relief;
                    return FPlaneMap(R.X+R.W*.5f,R.Y+R.H*.5f,W*P,(Yaw+Sway)*Depth,Skew*Depth,
                        (Tilt-Pitch)*Depth,Sway*S*5.6f*K,-Pitch*S*4.8f*K);
                };
                ZonePlane=Projected(Zone,.48f,21,-5,-8,.72f);
                UnitPlane=Projected(Unit,.43f,24,5,14,1.15f);
                LockPlane=Projected(Lock,.44f,-23,6,-11,.86f);
                ToolPlane=Projected(Tools,.53f,-19,-5,12,1.1f);
            }
        }
        FDeckRect Cell(int I)const
        {
            return {Tools.X+(15+160*(I%3))*S,Tools.Y+(12+38*(I/3))*S,152*S,36*S};
        }
        FDeckRect Shortcut(int I)const {return {Zone.X+Zone.W+(-215+40*I)*S,Zone.Y+5*S,40*S,39*S};}
        FDeckRect Pass()const {return {Turn.X+289*S,Turn.Y+3*S,69*S,37*S};}
        int WeaponAt(float U,float V)const
        {
            const auto Point=ToolPlane.Local(U,V);
            for(int I=0;I<9;++I)if(Cell(I).Contains(Point.X,Point.Y))return I;
            return INDEX_NONE;
        }
        int LinkAt(float U,float V)const
        {
            const auto Point=ZonePlane.Local(U,V);
            for(int I=0;I<5;++I)if(Shortcut(I).Contains(Point.X,Point.Y))return I;
            return INDEX_NONE;
        }
    };

}

void ACantonPilot::PollDeck(ACantonCommander* PC)
{
    DeckKey=EKeys::Invalid;
    const bool Held=PC->IsInputKeyDown(EKeys::LeftMouseButton);
    if(!Held)bDeckConsumed=false;
    const bool Control=PC->IsInputKeyDown(EKeys::LeftControl)||PC->IsInputKeyDown(EKeys::RightControl);
    const bool Open=bHelp||Battle->bEnded||(Control&&!bDrawingBeam&&Observer==EObserver::Helm);
    // A release and click can land in the same input frame. Sample the
    // cursor before handing capture back to mouselook.
    const bool Click=(Open||bDeckCursor)&&PC->WasInputKeyJustPressed(EKeys::LeftMouseButton);
    float U=0,V=0;
    const bool Preview=Open&&Mode&&!bHelp&&!Battle->bEnded;
    const bool Located=(Click||Preview)&&PC->GetMousePosition(U,V);
    if(Click)bDeckConsumed=true;
    if(bDeckCursor!=Open)
    {
        SetPilotInputMode(PC,Open);
        bDeckCursor=Open;
    }
    if(!Located)return;
    int32 W=0,H=0;
    PC->GetViewportSize(W,H);
    if(bHelp||Battle->bEnded)
    {
        const CantonBay::FDialogLayout Modal{float(W),float(H),FMath::Min(W/1560.f,H/900.f)};
        if(bHelp&&Modal.Close().Contains(U,V))DeckKey=EKeys::Escape;
        if(!bHelp&&Modal.Return().Contains(U,V))DeckKey=EKeys::B;
        if(!bHelp&&Modal.Replay().Contains(U,V))DeckKey=EKeys::R;
        return;
    }
    if(Observer!=EObserver::Helm||W<=0||H<=0)return;
    const FDeckLayout Layout(bCockpit&&!Mode&&!bEntry&&!bScout&&(!Drilling||Drilling==2),Drilling==2,
        float(W),float(H),FMath::Min(W/1560.f,H/900.f),CabSway,CabPitch,bReduced,Mode||bEntry||bScout);
    if(Click)
    {
        const int Cell=Layout.WeaponAt(U,V);
        if(Cell!=INDEX_NONE)DeckKey=WeaponCell(Cell,Arms->Build.Slot[1]!=0).Input;
        const int Link=Layout.LinkAt(U,V);
        if(Link!=INDEX_NONE)DeckKey=DeckLink(Link).Input;
        if(!Mode&&Layout.Pass().Contains(U,V))DeckKey=EKeys::Enter;
    }
    if(!Mode&&!bEntry)return;
    if(Layout.Zone.Contains(U,V)||Layout.Tools.Contains(U,V)||Layout.Unit.Contains(U,V))return;

    // Ctrl gives a free pointer. Resolve its screen hit before the camera
    // moves, and send the result through the normal action validation.
    const CantonBay::FPlanLayout Plan{float(W),float(H),Layout.S};
    if(Mode)
    {
        if(Plan.Summary().Contains(U,V))return;
        if(Plan.Bar().Contains(U,V))
        {
            static const FKey Keys[]={EKeys::LeftMouseButton,EKeys::BackSpace,EKeys::SpaceBar,EKeys::Escape};
            if(Click)for(int32 I=0;I<4;++I)
                if(Plan.Key(I).Contains(U,V)&&(I!=1||!Targets.IsEmpty()))DeckKey=Keys[I];
            return;
        }
        const FVector Rival=FSeismicContact::Observe(*this,*Battle->Rival).Position;
        FVector2D Projected;
        if(Layout.Lock.Contains(U,V)||(PC->ProjectWorldLocationToScreen(Rival,Projected,true)&&Plan.Target(Projected).Contains(U,V)))
        {
            PlanCursor=Rival;
            if(Click)DeckKey=EKeys::LeftMouseButton;
            return;
        }
    }
    else
    {
        if(Layout.Lock.Contains(U,V)||Layout.Turn.Contains(U,V))return;
        if(Plan.Bar().Contains(U,V))
        {
            if(Click)DeckKey=U<W*.5f?EKeys::Three:EKeys::Escape;
            return;
        }
    }
    FVector Origin,Ray;
    if(!PC->DeprojectScreenPositionToWorld(U,V,Origin,Ray)||Ray.Z>=-UE_SMALL_NUMBER)return;
    FVector Surface=Origin-Ray*(Origin.Z/Ray.Z);
    for(int I=0;I<2;++I)Surface=Origin+Ray*((Plaza->Ground(Surface)-Origin.Z)/Ray.Z);
    if(Mode)PlanCursor=Surface;
    else if(Click)
    {
        const auto& F=Frame();
        const FVector Delta=Surface-F.Base;
        Entry=F.Base+Delta.GetSafeNormal2D()*FMath::Clamp(Delta.Size2D(),3036.*F.Scale,5060.*F.Scale);
    }
    if(Click)DeckKey=EKeys::LeftMouseButton;
}

void ACantonHUD::Icon(int Id,float X,float Y,float Size,FLinearColor Tint)
{
    if(Commands)DrawTexture(Commands,X,Y,Size,Size,(Id%8)/8.f,(Id/8)/4.f,.125f,.25f,Tint);
}

void ACantonHUD::Thumbnail(int Id,float X,float Y,float Size)
{
    if(!Assembly)return;
    const float Offset=Size*.043f;
    for(float I:{-1.f,0.f,1.f})
        DrawTexture(Assembly,X+I*Offset*.65f,Y+Offset,Size,Size,(Id%8)/8.f,(Id/8)/4.f,.125f,.25f,FLinearColor(0,0,0,.24f));
    DrawTexture(Assembly,X,Y,Size,Size,(Id%8)/8.f,(Id/8)/4.f,.125f,.25f,FLinearColor(1.36f,1.36f,1.36f));
}

void ACantonHUD::Telemetry(ACantonPilot* P,float W,float H,float S)
{
    using namespace CantonHUDArt;
    using namespace CantonGlass;
    using A=EMechAction;
    static_assert(int(A::Scout)==11);
    const auto& F=P->Frame();
    const auto& Rival=P->Battle->Rival->Frame();
    const auto& Kit=*P->Arms;
    if(!Silhouette.IsEmpty()&&!Silhouette.Contains(TEXT("Head")))
        CantonProjection::Make(Silhouette,F,Rival,P->Fittings,P->ShieldHinge.Get());
    const bool Enemy=P->Battle->bEnemyTurn;
    const bool Shield=Kit.Build.Slot[1]!=0;
    const FDeckLayout Layout(P->bCockpit&&!P->Mode&&!P->bEntry&&!P->bScout&&(!P->Drilling||P->Drilling==2),
        P->Drilling==2,W,H,S,P->CabSway,P->CabPitch,P->bReduced,P->Mode||P->bEntry||P->bScout);
    // The cycle belongs to the action that actually spent AP. Switching
    // slots while the projectile is in flight must not move its indicator.
    auto Cycle=[](const ACantonPilot& Pilot,ETool Action)
    {
        const auto& Kit=*Pilot.Arms;
        const ETool Last=Kit.LastAction==ETool::Sweep?ETool::Pulse:Kit.LastAction;
        if(Action!=Last)return 1.f;
        auto Ratio=[](float Remaining,float Length){return FMath::Clamp(1.f-Remaining/Length,0.f,1.f);};
        if(Pilot.bSweeping)return Ratio(Pilot.SweepLeft,Pilot.BeamSteps?2.33f:1.96f);
        if(Pilot.Swing>0)return Ratio(Pilot.Swing+.18f,Pilot.Frame().Biped.Hammer.Duration()+.18f);
        if(Pilot.Dash>0)return Ratio(Pilot.Dash,.76f);
        if(Pilot.Drilling==1)return FMath::Clamp(Pilot.ToolTime/2.46f,0.f,1.f);
        if(Pilot.Drilling==3)return FMath::Clamp(Pilot.ToolTime/2.65f,0.f,1.f);
        if(Pilot.BurstLeft)return Ratio((Pilot.BurstLeft-1)*.11f+Pilot.BurstClock,.33f);
        if(!Pilot.ThrowV.IsNearlyZero())return 0.f;
        if((Action==ETool::Rocket||Action==ETool::Barrage)&&!Pilot.Rockets.IsEmpty())
        {
            const auto& Shot=Pilot.Rockets[0];
            if(!Shot.Shooter&&Shot.Duration>0)return FMath::Clamp(Shot.T/Shot.Duration,0.f,1.f);
        }
        const float Full=Kit.LastAction==ETool::Sweep?.12f:Action==ETool::Gun?.72f:Action==ETool::Rocket?.85f:
            Action==ETool::Barrage?1.75f:Action==ETool::Hammer?.18f:.24f;
        return Ratio(Kit.Cooldown,Full);
    };
    float MouseX=0,MouseY=0;
    const bool Pointer=P->bDeckCursor&&PlayerOwner->GetMousePosition(MouseX,MouseY);
    const int HotLink=Pointer?Layout.LinkAt(MouseX,MouseY):INDEX_NONE;
    const int HotCell=Pointer?Layout.WeaponAt(MouseX,MouseY):INDEX_NONE;
    const FLinearColor Ice=SRGB(0xa2fff0),White=SRGB(0xeffffd),Amber=SRGB(0xffc477),Danger=SRGB(0xff765e);
    const FLinearColor Base=SRGB(0x021723,.86f),Edge=SRGB(0x85f5e1,.55f),Off=SRGB(0x9fc5bf,.54f);
    if(P->HammerDrag)
    {
        FVector2D V=FHammerAttack::Resolve(*P->HammerDrag);
        V.Y=-V.Y;
        const FVector2D C(W*.5,H*.5),Tip=C+V*(85*S),Normal(-V.Y,V.X);
        const auto Ink=P->HammerDrag->SizeSquared()<25.?White:Amber;
        Stroke(Canvas,C+V*(24*S),Tip,4*S,Ink);
        for(int Side:{-1,1})Stroke(Canvas,Tip,Tip-V*(19*S)+Normal*(Side*11*S),4*S,Ink);
    }
    auto Glass=[&](FDeckRect R)
    {
        const float Mid=R.X+R.W*.5f;
        if(Layout.Depth<=0||FMath::Abs(Mid-W*.5f)<S)Panel(Canvas,R.X,R.Y,R.W,R.H,S);
        else CantonGlass::Console(Canvas,R.X,R.Y,R.W,R.H,S,Mid<W*.5f?-1.f:1.f,
            R.Y<H*.5f?-1.f:1.f,Layout.Sway,Layout.Pitch,Layout.Depth);
    };
    auto Hover=[&](FDeckRect R)
    {
        Gradient(Canvas,R.X,R.Y,R.W,R.H,SRGB(0x3bc5b5,.36f),SRGB(0x80f8ee,.17f));
        DrawRect(Ice,R.X,R.Y+R.H-S,R.W,S);
    };
    Gradient(Canvas,0,0,W,141*S,SRGB(0x00121b,.32f),SRGB(0x00121b,0),180.f);
    Gradient(Canvas,0,H-194*S,W,194*S,SRGB(0x00121b,0),SRGB(0x000d16,.5f),180.f);
    {
        const FScope Scope(Canvas,Layout.ZonePlane);
        const auto Box=Layout.Zone;
        Glass(Box);
        if(!Layout.Compact&&!Layout.Ground)
            Caption(Canvas,P->Mode?TEXT("标定打击区域"):P->bEntry?TEXT("选择钻入位置"):P->bScout?TEXT("无人机侦察"):TEXT("摧毁敌方机甲核心"),Box.X+16*S,Box.Y+14*S,19*S,Ice);
        for(int I=0;I<5;++I)
        {
            const auto R=Layout.Shortcut(I);
            const auto& Link=DeckLink(I);
            if(I==HotLink)Hover(R);
            const bool Active=(I==0&&P->bCockpit)||(I==2&&P->bMuted);
            Icon(Link.Icon,R.X+2*S,R.Y+9*S,21*S,Active?Amber:Ice);
            if(I==2&&P->bMuted)Stroke(Canvas,{R.X+4*S,R.Y+29*S},{R.X+22*S,R.Y+11*S},1.6f*S,Amber);
            Label(Link.Key,R.X+25*S,R.Y+11*S,16*S,Active?Amber:White);
        }
    }
    if(HotLink!=INDEX_NONE)
    {
        const auto R=Layout.Shortcut(HotLink);
        const auto At=Layout.ZonePlane.Screen(R.X,R.Y+R.H);
        Bevel(Canvas,At.X,At.Y+8*S,120*S,35*S,4*S,Base,Edge,S);
        Caption(Canvas,DeckLink(HotLink).Title,At.X+60*S,At.Y+15*S,20*S,White,.5f);
    }
    if(!P->Mode)
    {
        const float U=Layout.Turn.X,V=Layout.Turn.Y;
        Glass(Layout.Turn);
        Caption(Canvas,FString::Printf(TEXT("回合 %02d  %s"),P->Battle->Turn,Enemy?TEXT("敌方"):TEXT("我方")),U+16*S,V+11*S,20*S,Enemy?Amber:White);
        Icon(18,U+139*S,V+12*S,19*S,Amber);
        for(int J=0;J<3;++J)
        {
            const float X=U+(164+28*J)*S;
            DrawRect(Edge,X,V+17*S,25*S,8*S);
            DrawRect(!Enemy&&J<Kit.AP?Ice:Base,X+S,V+18*S,23*S,6*S);
            const float Pin=U+(257+11*J)*S;
            const bool Live=J<Kit.Energy;
            if(Live)Stroke(Canvas,{Pin,V+14*S},{Pin-4*S,V+29*S},10*S,SRGB(0xff9642,.25f));
            Stroke(Canvas,{Pin,V+14*S},{Pin-4*S,V+29*S},6*S,Live?Amber:Off);
        }
        const auto Ready=!Enemy&&!P->Busy()&&!P->bDrawingBeam&&(P->Drilling==0||Layout.Ground);
        const auto Box=Layout.Pass();
        const bool Over=Pointer&&Ready&&Box.Contains(MouseX,MouseY);
        if(Over)Hover(Box);
        Icon(16,Box.X+5*S,V+10*S,22*S,Ready?Kit.AP?Ice:Amber:Off);
        Label(TEXT("ENT"),Box.X+31*S,V+13*S,16*S,Ready?White:Off);
        if(Over)Caption(Canvas,TEXT("结束回合"),Box.X+Box.W,V+53*S,20*S,Ice,1);
    }
    auto Diagram=[&](const FCombatFrame& Frame,float U,float V,float Size,bool Rear)
    {
        for(const auto& Pair:Silhouette)
        {
            const auto& Status=Frame.Sections.FindChecked(Pair.Key);
            const float Hp=Status.HP/Status.Max;
            FLinearColor C=Hp<=0?SRGB(0xff5143,.88f):Hp<=.33f?SRGB(0xff683e):
                Hp<=.66f?SRGB(0xffaf35):Hp<1?SRGB(0xffdf83):SRGB(0x85eeea);
            if(!P->bReduced&&Hp<1)
            {
                for(const auto& Joint:Frame.Parts)
                    if(Joint.Value.Kick>0&&FCombatFrame::Section(Joint.Key)==Pair.Key)
                    {
                        C=FMath::Lerp(C,White,.74f*Joint.Value.Kick);
                        break;
                    }
            }
            if(Rear)C.A*=.84f;
            const int Row=&Frame==&Rival?0:Kit.bSpent?2:1;
            if(Layout.Depth>0)
            {
                const float Parallax=Layout.Depth*S;
                DrawTexture(Pair.Value,U+((Rear?2.f:-2.f)-Layout.Sway)*Parallax,
                    V+(3.f+Layout.Pitch)*Parallax,Size,Size,Rear?.5f:0,Row/3.f,.5f,1.f/3.f,SRGB(0x00131c,.92f));
            }
            DrawTexture(Pair.Value,U,V,Size,Size,Rear?.5f:0,Row/3.f,.5f,1.f/3.f,C);
        }
        const float X=U+Size*(Rear?.92f:.08f),Y=V+Size*.84f,K=Rear?-1.f:1.f;
        for(int I:{-1,1})Stroke(Canvas,{X+I*6*S,Y+K*3*S},{X,Y-K*2*S},3*S,Rear?Edge:Ice);
    };
    if(!Layout.Ground)
    {
        const FScope Scope(Canvas,Layout.LockPlane);
        const auto& R=Layout.Lock;
        Glass(R);
        if(P->Mode&&Pointer&&R.Contains(MouseX,MouseY))Hover(R);
        Diagram(Rival,R.X+17*S,R.Y+6*S,96*S,false);
        Diagram(Rival,R.X+124*S,R.Y+6*S,96*S,true);
        Icon(17,R.X+20*S,R.Y+100*S,19*S,Amber);
        Caption(Canvas,TEXT("赤隼"),R.X+43*S,R.Y+100*S,18*S,Amber);
        Label(FString::FromInt(FMath::CeilToInt(Rival.Hull())),R.X+87*S,R.Y+99*S,20*S,Amber);
        const auto Signal=FSeismicContact::Observe(*P,*P->Battle->Rival);
        Label(Signal.Buried?FString(TEXT("+/-23 M")):FString::Printf(TEXT("%.0f M"),FVector::Dist2D(F.Base,Rival.Base)*.01),R.X+216*S,R.Y+100*S,19*S,Amber,1);
        DrawRect(Base,R.X+20*S,R.Y+124*S,197*S,3*S);
        DrawRect(Danger,R.X+20*S,R.Y+124*S,197*S*Rival.Health("Body"),3*S);
        if(P->Mode)
        {
            Bevel(Canvas,R.X+34*S,R.Y+R.H+5*S,169*S,30*S,5*S,Base,Edge,S);
            Caption(Canvas,TEXT("Ctrl  +  点击锁定"),R.X+118*S,R.Y+R.H+11*S,17*S,Amber,.5f);
        }
        else if(P->LossTime>0)
        {
            const float Y=R.Y+R.H+(6+P->LossTime*6)*S;
            Bevel(Canvas,R.X+135*S,Y,100*S,32*S,5*S,Base,Edge,S);
            Icon(17,R.X+143*S,Y+5*S,22*S,Amber);
            Label(FString::Printf(TEXT("-%.0f"),P->HullLoss),R.X+221*S,Y+5*S,22*S,Amber,1);
        }
    }
    {
        const FScope Scope(Canvas,Layout.UnitPlane);
        const auto& R=Layout.Unit;
        Glass(R);
        Diagram(F,R.X+16*S,R.Y+6*S,120*S,false);
        Diagram(F,R.X+143*S,R.Y+6*S,120*S,true);
        Word(21+Kit.Build.Slot[4],R.X+16*S,R.Y+131*S,22*S,White);
        Label(FString::Printf(TEXT("%.1f M"),F.Scale*80.04),R.X+73*S,R.Y+133*S,17*S,Ice);
        Icon(17,R.X+192*S,R.Y+131*S,20*S,Ice);
        Label(FString::FromInt(FMath::CeilToInt(F.Hull())),R.X+261*S,R.Y+130*S,22*S,White,1);
        DrawRect(Base,R.X+17*S,R.Y+158*S,246*S,4*S);
        DrawRect(F.Hull()<28?Danger:Ice,R.X+17*S,R.Y+158*S,246*S*F.Health("Body"),4*S);
    }
    if(!P->Mode&&!P->bEntry)
    {
        const float Gauge=W*.5f-FMath::Min(W*.08f,H*.115f)-24*S;
        const float Y=H-166*S;
        const FScope Scope(Canvas,FPlaneMap(Gauge,Y+68*S,W,0,-5));
        const float Range=P->Drive->RangeFraction();
        DrawRect(Edge,Gauge-S,Y-S,12*S,137*S);
        DrawRect(Base,Gauge,Y,10*S,135*S);
        Gradient(Canvas,Gauge,Y+(1-Range)*135*S,10*S,135*S*Range,Ice,SRGB(0x41b9b3),180);
        for(int I=1;I<9;++I)DrawRect(Base,Gauge,Y+I*15*S,4*S,S);
        if(Layout.Ground)Icon(int(A::Drill),Gauge-8*S,Y+139*S,24*S,Ice);
        else for(int I=0;I<3;++I)for(int D:{-1,1})
            Stroke(Canvas,{Gauge+(I*7-6)*S,Y+(148+D*6)*S},{Gauge+(I*7-1)*S,Y+148*S},2*S,Ice);
        Bevel(Canvas,Gauge-91*S,Y+106*S,81*S,31*S,4*S,Base,Edge,S);
        Label(FString::Printf(TEXT("%d M"),FMath::CeilToInt(P->Drive->RangeLeft*.01f)),Gauge-50*S,Y+112*S,19*S,White,.5f);
    }
    {
        const FScope Scope(Canvas,Layout.ToolPlane);
        Glass(Layout.Tools);
        for(int I=0;I<9;++I)
        {
            const auto& Cell=WeaponCell(I,Shield);
            const auto Action=Cell.Action;
            const auto Box=Layout.Cell(I);
            const float U=Box.X,V=Box.Y;
            const bool Salvo=P->Mode||(!P->Rockets.IsEmpty()&&P->Rockets[0].Planned);
            const bool Active=P->bEntry?Action==A::Drill:P->bScout?Action==A::Scout:Salvo?Action==A::Barrage:
                P->Drilling&&P->Drilling!=2?Action==A::Drill:Kit.Selected==Action;
            const bool Present=Kit.Equipped(Action);
            const bool Ready=!Enemy&&(Layout.Ground?(Action==A::Drill||(TunnelWeapon(Action)&&Kit.CanUse(Action))):Kit.CanUse(Action));
            const bool Cover=Action==A::Wall&&P->Barrier;
            const int Reserve=Cover?FMath::CeilToInt(P->WallLife):Kit.Reserve(Action);
            const float Progress=Cycle(*P,Action);
            const auto Tint=!Present?Off:Reserve==0?Danger:Active?White:!Ready?Off:Action==A::Hammer?Amber:Ice;
            if(Active)Gradient(Canvas,U,V,Box.W,Box.H,SRGB(0x2fa4a9,.71f),SRGB(0x52bec3,.26f));
            else DrawRect(SRGB(0x3f8587,.17f),U,V,Box.W,Box.H);
            if(I==HotCell)Hover(Box);
            DrawRect(Active?Ice:Edge,U,V+Box.H-S,Box.W,S);
            Label(Cell.Key,U+8*S,V+9*S,17*S,Tint);
            Icon(int(Action),U+24*S,V+6*S,24*S,Tint);
            const float Length=(Reserve>=0?49:72)*S;
            const float Start=U+(Reserve>=0?75:52)*S;
            DrawRect(Edge,Start-S,V+14*S,Length+2*S,7*S);
            DrawRect(Base,Start,V+15*S,Length,5*S);
            if(Present&&(Ready||Progress<1.f)&&Progress>0)
                DrawRect(Active?White:Tint,Start,V+15*S,Length*Progress,5*S);
            if(Cover)DrawRect(Reserve<24?Danger:Ice,Start,V+15*S,Length*P->WallLife/66.f,5*S);
            if(Reserve>=0)Label(FString::FromInt(Reserve),U+71*S,V+9*S,17*S,Cover?White:!Present?Off:Reserve?Amber:Danger,1);
            for(int J=0;J<Kit.Cost(Action);++J)
                Stroke(Canvas,{U+(135+7*J)*S,V+12*S},{U+(131+7*J)*S,V+23*S},3*S,Tint);
            if(!Present&&!Cover)Stroke(Canvas,{U+5*S,V+29*S},{U+145*S,V+6*S},S,Edge);
        }
    }
    if(HotCell!=INDEX_NONE)
    {
        const auto& Cell=WeaponCell(HotCell,Shield);
        const bool Present=Kit.Equipped(Cell.Action);
        const auto Help=Cell.Action==A::Wall&&P->Barrier?TEXT("掩体已展开，数字为剩余耐久"):!Present?TEXT("部件未装备或已损坏"):!Kit.CanUse(Cell.Action)&&!Layout.Ground?
            TEXT("行动点、能源或弹药不足"):Cell.Hint;
        const float X=Layout.Tools.X+Layout.Tools.W-428*S,Y=Layout.Tools.Y-61*S;
        Bevel(Canvas,X,Y,428*S,39*S,6*S,Base,Edge,S);
        Caption(Canvas,Cell.Title,X+15*S,Y+9*S,20*S,Amber);
        Caption(Canvas,Help,X+411*S,Y+10*S,18*S,Ice,1);
    }
    else if((Pointer||!Kit.CanUse(Kit.Selected))&&!P->Busy()&&!Enemy&&!P->Mode&&!P->bEntry&&!P->bScout&&!P->Drilling)
    {
        const auto& R=Layout.Tools;
        const float Y=R.Y-(Layout.Cab?38:26)*S;
        Caption(Canvas,TEXT("Ctrl  点选武器"),R.X+8*S,Y,18*S,Ice);
        for(int I=0;I<9;++I)
        {
            const auto& Cell=WeaponCell(I,Shield);
            if(Cell.Action!=Kit.Selected)continue;
            const auto Help=!Kit.Equipped(Kit.Selected)?TEXT("部件不可用"):!Kit.CanUse(Kit.Selected)?
                TEXT("行动点、能源或弹药不足"):Cell.Hint;
            Caption(Canvas,FString(Cell.Title)+TEXT("  ·  ")+Help,R.X+R.W-9*S,Y,18*S,Kit.CanUse(Kit.Selected)?White:Amber,1);
            break;
        }
    }
}
