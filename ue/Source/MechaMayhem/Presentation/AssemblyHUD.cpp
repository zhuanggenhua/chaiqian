#include "BayLayout.h"
#include "../DrillAssembly.h"
#include "CantonGlyphs.h"
#include "DeckGlass.h"
#include "Engine/Texture2D.h"

namespace
{
    const TCHAR* FittingNote(int Id)
    {
        static const TCHAR* Notes[]={
            TEXT("点射不耗能，拖动消耗能量横扫"),TEXT("直射火箭和弹群，取消光束"),
            TEXT("潜入地下，发射钻头后本局无法掘进"),TEXT("自动格挡、推进冲撞或展开掩体"),
            TEXT("重炮与直射火箭"),TEXT("直射和弹群，需搭配光束炮"),TEXT("磁轨直击，不提供直射火箭"),
            TEXT("解锁无人机侦察"),TEXT("轻量防护，无法侦察"),
            TEXT("重装核心，适合重型武装"),TEXT("中型核心，平衡装甲与机动"),TEXT("轻型核心，机动优先"),
            TEXT("重甲防护，标准移速"),TEXT("每回合移动增加 10 米")
        };
        return Notes[Id-7];
    }

    enum class EBayMetric : uint8 { HP,Mass,Power,Move,Armor };
    void MetricIcon(UCanvas* Canvas,EBayMetric Mark,float X,float Y,float Size,FLinearColor Color)
    {
        const float K=Size/24.f;
        auto Line=[&](float A,float B,float C,float D)
        {
            CantonGlass::Stroke(Canvas,{X+A*K,Y+B*K},{X+C*K,Y+D*K},FMath::Max(1.f,1.8f*K),Color);
        };
        if(Mark==EBayMetric::HP)
        {
            Line(3,6,8,6);Line(8,6,8,3);Line(8,3,16,3);Line(16,3,16,6);Line(16,6,21,6);
            Line(21,6,21,19);Line(21,19,3,19);Line(3,19,3,6);Line(12,9,12,16);Line(8.5,12.5,15.5,12.5);
        }
        else if(Mark==EBayMetric::Power)
        {
            Line(14,2,4,14);Line(4,14,11,14);Line(11,14,10,22);
            Line(10,22,20,10);Line(20,10,13,10);Line(13,10,14,2);
        }
        else if(Mark==EBayMetric::Mass)
        {
            Line(4,8,20,8);Line(20,8,22,21);Line(22,21,2,21);Line(2,21,4,8);
            Line(9,8,9,3);Line(9,3,15,3);Line(15,3,15,8);Line(7,13,17,13);Line(12,10,12,16);
        }
        else if(Mark==EBayMetric::Move)
        {
            for(int I:{3,10,17}){Line(I,19,I+5,12);Line(I+5,12,I,5);}
        }
        else
        {
            Line(12,2,21,6);Line(21,6,20,15);Line(20,15,12,22);
            Line(12,22,4,15);Line(4,15,3,6);Line(3,6,12,2);
            Line(8,12,11,15);Line(11,15,16,9);
        }
    }
}

void ACantonHUD::Garage(ACantonPilot* P,float W,float H,float S)
{
    using namespace CantonHUDArt;
    using namespace CantonGlass;
    using M=EBayMetric;
    const auto& Saved=P->Arms->Build;
    const auto View=P->DisplayBuild();
    const int Slot=P->Row;
    const bool Trying=P->PreviewChoice!=INDEX_NONE;
    const CantonBay::FLayout Layout{W,H,S};
    const float L=48*S,R=W-374*S,Right=W-L;
    const auto Ink=SRGB(0x091827,.92f),Ice=SRGB(0xc4e0f2),White=SRGB(0xeff7ff);
    const auto Amber=SRGB(0xffbc62),Wire=SRGB(0xa7c8de,.38f),Mint=SRGB(0x85e3db),Bad=SRGB(0xff947b);
    float MX=0,MY=0;
    const bool Pointer=PlayerOwner->GetMousePosition(MX,MY)&&!P->bBayDragging;
    auto Over=[&](CantonBay::FRect Box){return Pointer&&Box.Contains(MX,MY);};
    auto Strip=[&](CantonBay::FRect Box,bool Selected,FLinearColor Accent)
    {
        const bool Hover=Over(Box);
        const auto Start=Hover?SRGB(0x61513f):Selected?SRGB(0x395367):SRGB(0x203449,.93f);
        const auto Finish=Hover?SRGB(0x253544,.96f):Selected?SRGB(0x233e53,.91f):SRGB(0x122131,.86f);
        Gradient(Canvas,Box.X,Box.Y,Box.W,Box.H,Start,Finish,Selected||Hover?95:105);
        if(Selected||Hover)DrawRect(Hover?Amber:Accent,Box.X,Box.Y,3*S,Box.H);
    };

    // Independent horizontal and vertical veils leave the bay camera exposed
    // through the centre. Match the studio's asymmetric key and fill.
    Gradient(Canvas,0,0,W*.19f,H,SRGB(0x091827,.97f),SRGB(0x0e1f31,.90f));
    Gradient(Canvas,.19f*W,0,.17f*W,H,SRGB(0x0e1f31,.90f),SRGB(0x132740,.58f));
    Gradient(Canvas,.36f*W,0,.16f*W,H,SRGB(0x132740,.58f),SRGB(0x132740,0));
    Gradient(Canvas,.82f*W,0,.18f*W,H,SRGB(0x0b192d,0),SRGB(0x0b192d,.55f));
    Gradient(Canvas,0,0,W,H*.18f,SRGB(0x0a1628,.65f),SRGB(0x0a1628,0),180);
    Gradient(Canvas,0,.66f*H,W,.22f*H,SRGB(0x101d34,0),SRGB(0x101d34,.67f),180);
    Gradient(Canvas,0,.88f*H,W,.12f*H,SRGB(0x101d34,.67f),SRGB(0x06101e,.92f),180);
    Gradient(Canvas,L,23*S,(W-2*L)*.42f,47*S,SRGB(0x536f84,.64f),SRGB(0x536f84,0));
    DrawRect(Ice,L,23*S,2*S,47*S);
    Caption(Canvas,TEXT("机体组装"),L+16*S,28*S,32*S,White);
    const int Core=View.Slot[4];
    constexpr float Height[]={float(FDrillAssembly::HeavyHeightCm*.01),73.515f,65.25f};
    Word(21+Core,Right-288*S,23*S,37*S,Trying?Amber:White);
    Label(FString::Printf(TEXT("%s   %.1f M"),CantonBay::Series(Core),Height[Core]),Right,34*S,20*S,Ice,1);

    for(int I=0;I<6;++I)
    {
        const auto Box=Layout.Slot(I);
        if(I==0||I==3)
        {
            Gradient(Canvas,L,Box.Y-23*S,370*S,21*S,SRGB(0x385065,.73f),SRGB(0x385065,0));
            Caption(Canvas,I==0?TEXT("武装"):TEXT("机架"),L+13*S,Box.Y-22*S,17*S,Ice);
        }
        const bool Active=Slot==I;
        Strip(Box,Active,Amber);
        Label(TEXT("<"),L+12*S,Box.Y+10*S,18*S,Active?Amber:Wire);
        Module(*this,Saved.Title(I),L+40*S,Box.Y+6*S,27*S,Active?Amber:Ice);
        Word(1+I,L+86*S,Box.Y+8*S,22*S,Active?Amber:Ice);
        Word(Saved.Title(I),L+151*S,Box.Y+5*S,27*S,White);
        Label(TEXT(">"),L+347*S,Box.Y+10*S,18*S,Active?Amber:Wire);
    }
    Word(Slot+1,L+9*S,392*S,27*S,White);
    Caption(Canvas,TEXT("可用组件"),L+76*S,396*S,18*S,Ice);
    Label(FString::Printf(TEXT("%02d"),View.Options(Slot)),L+357*S,394*S,20*S,Ice,1);
    DrawRect(Wire,L,423*S,370*S,S);
    for(int I=0;I<View.Options(Slot);++I)
    {
        const auto Box=Layout.Choice(I);
        FLoadout Item=Saved;
        Item.Slot[Slot]=I;
        Item.Recalculate();
        const bool Current=I==Saved.Slot[Slot];
        Strip(Box,Current,Mint);
        Thumbnail(Item.Title(Slot)-7+3,L+19*S,Box.Y+S,89*S);
        Word(Item.Title(Slot),L+124*S,Box.Y+11*S,27*S,White);
        const int Values[]={Item.PartHP(Slot),CantonBay::Weight[Slot][I],Slot==4?Item.Supply:CantonBay::Power[Slot][I]};
        constexpr M Marks[]={M::HP,M::Mass,M::Power};
        for(int J=0;J<3;++J)
        {
            const float X=L+(124+73*J)*S;
            MetricIcon(Canvas,Marks[J],X,Box.Y+53*S,19*S,Ice);
            Label(FString::FromInt(Values[J]),X+26*S,Box.Y+54*S,17*S,Ice);
        }
        if(Current)
        {
            Stroke(Canvas,{L+332*S,Box.Y+23*S},{L+339*S,Box.Y+30*S},2.5f*S,Mint);
            Stroke(Canvas,{L+339*S,Box.Y+30*S},{L+353*S,Box.Y+15*S},2.5f*S,Mint);
        }
    }

    static const TCHAR* Slots[]={TEXT("右臂"),TEXT("左臂"),TEXT("炮架"),TEXT("头部"),TEXT("核心"),TEXT("腿部")};
    Caption(Canvas,FString(Slots[Slot])+(Trying?TEXT("    /    试装"):TEXT("    /    已装")),Right,104*S,21*S,Trying?Amber:Ice,1);
    static const TCHAR* Titles[]={TEXT("脉冲光束炮"),TEXT("联装火箭筒"),TEXT("螺旋钻头"),TEXT("复合臂盾"),TEXT("攻城复合炮"),TEXT("蜂巢发射巢"),TEXT("磁轨长炮"),TEXT("巡空雷达"),TEXT("双目观瞄器"),TEXT("重型反应堆 · 破城锤"),TEXT("中型动力舱 · 战锤"),TEXT("轻型动力舱 · 短锤"),TEXT("重装支撑腿"),TEXT("疾行推进腿")};
    Caption(Canvas,Titles[View.Title(Slot)-7],Right,136*S,32*S,White,1);
    DrawRect(Wire,R,184*S,326*S,S);
    using A=EMechAction;
    const A Actions[]={A::Gun,A::Rocket,A::Pulse,View.Slot[1]?A::Wall:A::Drill,A::Scout,A::Barrage};
    for(int I=0;I<6;++I)
    {
        const bool Enabled=View.Supports(Actions[I]),Previously=Saved.Supports(Actions[I]);
        Icon(int(Actions[I]),R+(41+50*I)*S,198*S,33*S,Enabled?(Previously?Ice:Mint):(Previously?Bad:Wire));
    }
    Caption(Canvas,FittingNote(View.Title(Slot)),Right,246*S,18*S,Trying?Amber:Ice,1);
    const int Sel=View.Slot[Slot],Old=Saved.Slot[Slot];
    auto Block=[&](float Top,float HeightPx)
    {
        Gradient(Canvas,R,Top,326*S,HeightPx,SRGB(0x10202c,.85f),SRGB(0x152b3d,.95f),110);
        DrawRect(Wire,R,Top,326*S,S);
    };
    const float Part=H-497*S,Stats=H-359*S;
    Block(Part,124*S);
    Block(Stats,218*S);
    auto Metric=[&](float Y,M Mark,const TCHAR* Text,int Value,int Original,int Max,const TCHAR* Unit,bool Lower=false,bool Budget=false)
    {
        const int Diff=Value-Original;
        const auto C=Budget&&Value>Max?Bad:Diff==0?Ice:(Diff<0)==Lower?Mint:Bad;
        MetricIcon(Canvas,Mark,R+12*S,Y+S,20*S,Ice);
        Caption(Canvas,Text,R+40*S,Y,20*S,Ice);
        const float Bar=R+101*S,Width=76*S;
        DrawRect(Ink,Bar,Y+10*S,Width,3*S);
        DrawRect(C,Bar,Y+10*S,Width*FMath::Min(1.f,float(Value)/Max),3*S);
        if(Diff)DrawRect(White,Bar+Width*FMath::Min(1.f,float(Original)/Max),Y+6*S,2*S,11*S);
        const auto Number=Budget?FString::Printf(TEXT("%d/%d %s"),Value,Max,Unit):FString::Printf(TEXT("%d %s"),Value,Unit);
        Label(Number,R+272*S,Y+2*S,17*S,C,1);
        if(Diff)Label(FString::Printf(TEXT("%+d"),Diff),R+315*S,Y+2*S,17*S,C,1);
    };
    Metric(Part+15*S,M::HP,Slot==5?TEXT("单腿"):TEXT("耐久"),View.PartHP(Slot),Saved.PartHP(Slot),100,TEXT(""));
    Metric(Part+51*S,M::Mass,TEXT("重量"),CantonBay::Weight[Slot][Sel],CantonBay::Weight[Slot][Old],32,TEXT("T"),true);
    if(Slot==4)Metric(Part+87*S,M::Power,TEXT("供电"),View.Supply,Saved.Supply,90,TEXT("MW"));
    else Metric(Part+87*S,M::Power,TEXT("功耗"),CantonBay::Power[Slot][Sel],CantonBay::Power[Slot][Old],30,TEXT("MW"),true);
    Metric(Stats+13*S,M::HP,TEXT("核心"),View.HP,Saved.HP,100,TEXT(""));
    Metric(Stats+44*S,M::Move,TEXT("移动"),View.Move,Saved.Move,103,TEXT("M"));
    Metric(Stats+75*S,M::Armor,TEXT("盾耐久"),View.Slot[1]?View.PartHP(1):0,Saved.Slot[1]?Saved.PartHP(1):0,65,TEXT(""));
    DrawRect(Wire,R+12*S,Stats+107*S,302*S,S);
    Metric(Stats+119*S,M::Mass,TEXT("负载"),View.Mass,Saved.Mass,View.Limit,TEXT("T"),true,true);
    Metric(Stats+150*S,M::Power,TEXT("能源"),View.Draw,Saved.Draw,View.Supply,TEXT("MW"),true,true);
    if(View.Error)
    {
        Word(View.Error,R+14*S,Stats+182*S,25*S,Bad);
        if(View.Error!=27)Label(FString::Printf(TEXT("+%d %s"),View.Error==25?View.Mass-View.Limit:View.Draw-View.Supply,
            View.Error==25?TEXT("T"):TEXT("MW")),Right-12*S,Stats+184*S,18*S,Bad,1);
    }
    else Caption(Canvas,Trying?TEXT("点击组件确认试装"):TEXT("装配就绪"),Right-13*S,Stats+185*S,18*S,Trying?Amber:Mint,1);

    const auto Focus=Layout.Inspect();
    Strip(Focus,P->bInspect,Amber);
    Icon(19,Focus.X+10*S,Focus.Y+7*S,22*S,Ice);
    Label(TEXT("I"),Focus.X+49*S,Focus.Y+9*S,19*S,Amber);
    if(Over(Focus))Caption(Canvas,P->bInspect?TEXT("返回整机"):TEXT("部件近看"),Focus.X+Focus.W+10*S,Focus.Y+8*S,19*S,Ice);
    DrawRect(Wire,L,H-119*S,W-2*L,S);
    for(int I=0;I<3;++I)
    {
        const auto Box=Layout.Preset(I);
        FLoadout Preset;Preset.Preset(I);
        const bool Active=FMemory::Memcmp(Saved.Slot,Preset.Slot,sizeof(Saved.Slot))==0;
        const auto C=Active?Amber:Ice;
        Gradient(Canvas,Box.X,Box.Y,Box.W,Box.H,Over(Box)?SRGB(0x38546f):Active?SRGB(0x485463,.85f):SRGB(0x253449,.7f),
            Active?SRGB(0x323d4e,.86f):SRGB(0x253449,0),100);
        if(Active)DrawRect(Amber,Box.X,Box.Y+Box.H-2*S,Box.W,2*S);
        Thumbnail(I,Box.X+6*S,Box.Y+S,82*S);
        Label(CantonBay::Series(I),Box.X+95*S,Box.Y+13*S,18*S,C);
        Word(21+I,Box.X+94*S,Box.Y+39*S,31*S,White);
        Module(*this,Preset.Title(4),Box.X+188*S,Box.Y+22*S,35*S,C);
    }
    const float Hint=L+788*S;
    Label(TEXT("TAB"),Hint,H-95*S,18*S,Amber);Word(32,Hint+46*S,H-99*S,23*S,White);
    Label(TEXT("Q E"),Hint,H-63*S,18*S,Amber);Word(33,Hint+46*S,H-66*S,23*S,White);
    Label(TEXT("W S"),Hint+153*S,H-95*S,18*S,Amber);Word(34,Hint+200*S,H-99*S,23*S,White);
    Label(TEXT("A D"),Hint+153*S,H-63*S,18*S,Amber);Word(35,Hint+200*S,H-66*S,23*S,White);
    const auto Launch=Layout.Launch();
    Gradient(Canvas,Launch.X,Launch.Y,Launch.W,Launch.H,Saved.Error?SRGB(0x303d4a):Over(Launch)?White:SRGB(0xffce86),
        Saved.Error?SRGB(0x283442):Over(Launch)?White:SRGB(0xe4a354),100);
    Word(Saved.Error?Saved.Error:24,Launch.X+21*S,Launch.Y+(Saved.Error?25:18)*S,(Saved.Error?25:41)*S,Saved.Error?Bad:Ink);
    if(!Saved.Error)
    {
        Label(TEXT("ENTER"),Launch.X+130*S,Launch.Y+30*S,19*S,Ink);
        for(int I:{0,1})for(int J:{-1,1})
            Stroke(Canvas,{Launch.X+(207+11*I)*S,Launch.Y+(40+J*10)*S},{Launch.X+(216+11*I)*S,Launch.Y+40*S},2.6f*S,Ink);
    }
}
