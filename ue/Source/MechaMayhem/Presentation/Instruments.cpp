#include "BayLayout.h"
#include "../SeismicContact.h"
#include "../CantonArena.h"
#include "DeckGlass.h"
#include "Engine/World.h"
#include "CantonGlyphs.h"
#include "Camera/CameraComponent.h"
#include "Engine/Texture2D.h"
#include "Components/StaticMeshComponent.h"

bool CantonWallSite(const AMechPawn& Pilot,const ACantonPlaza& Field,FVector Foe,FVector& Anchor,bool Report);

void ACantonHUD::Debrief(ACantonPilot* P,float W,float H,float S)
{
    using namespace CantonHUDArt;
    const float X=W*.5f,Y=H*.5f;
    const FLinearColor Ink(.004f,.013f,.023f,.94f),Ice(.49f,.89f,.97f),White(.91f,.96f,1);
    const FLinearColor Amber(1,.44f,.08f),Red(1,.23f,.13f),Wire(.29f,.55f,.68f,.53f);
    const CantonBay::FDialogLayout Modal{W,H,S};
    float MX=0,MY=0;
    const bool Pointer=PlayerOwner->GetMousePosition(MX,MY);
    auto Hover=[&](CantonBay::FRect Box){return Pointer&&Box.Contains(MX,MY);};
    CantonGlass::Gradient(Canvas,0,0,X,H,CantonGlass::SRGB(0x020912,.91f),CantonGlass::SRGB(0x071627,.58f));
    CantonGlass::Gradient(Canvas,X,0,X,H,CantonGlass::SRGB(0x071627,.58f),CantonGlass::SRGB(0x020912,.91f));
    if(P->bHelp)
    {
        const float L=X-469*S,Top=Y-336*S;
        Plate(L,Top,938*S,672*S,18*S,Ink,Wire);
        DrawRect(Amber,L+27*S,Top+26*S,4*S,31*S);
        Caption(Canvas,TEXT("驾驶手册"),L+44*S,Top+23*S,35*S,White);
        Caption(Canvas,TEXT("按住 Ctrl 点选武器，松开后按左键使用"),X,Top+28*S,21*S,Ice,.5f);
        const auto Close=Modal.Close();
        Plate(Close.X,Close.Y,Close.W,Close.H,6*S,Hover(Close)?Wire:Ink,Wire);
        Label(TEXT("H  /  ESC"),X+438*S,Top+30*S,21*S,Ice,1);
        struct FHint {const TCHAR* Key;const TCHAR* Meaning;};
        const FHint Hints[]={
            {TEXT("W A S D"),TEXT("移动机体")},{TEXT("Q E  /  < >"),TEXT("左右转向")},
            {TEXT("V"),TEXT("驾驶舱  /  跟随视角")},{TEXT("Z  /  M2"),TEXT("变焦  ·  轻点右键")},
            {TEXT("M1"),TEXT("左键开火  ·  拖动光束后松开横扫")},{TEXT("SHIFT + M2"),TEXT("按住右键实时横扫")},
            {TEXT("1  /  2"),TEXT("光束炮  /  直射火箭")},{TEXT("5  /  7"),TEXT("肩炮  /  机枪")},
            {TEXT("F"),TEXT("战锤  ·  左键划动挥击 / Shift + 左键截击")},{TEXT("G"),TEXT("投射钻头  ·  本局失去掘进能力")},
            {TEXT("C"),TEXT("盾冲  ·  向准星突进")},{TEXT("X"),TEXT("展开掩体  ·  本局消耗臂盾")},
            {TEXT("3"),TEXT("掘进  ·  左键选择钻点")},{TEXT("SPACE / 3"),TEXT("从地下破土")},
            {TEXT("4"),TEXT("切换无人机侦察")},{TEXT("6"),TEXT("弹群标定  ·  左键选点")},
            {TEXT("M2  /  ESC"),TEXT("撤销上一标记  /  退出标定")},{TEXT("SPACE"),TEXT("执行弹群轰击")},
            {TEXT("M  /  L"),TEXT("静音  /  减弱反馈")},{TEXT("ENTER"),TEXT("结束回合  ·  结算后再战")},
            {TEXT("B"),TEXT("返回机库")},{TEXT("R"),TEXT("重新战斗")},
            {TEXT("P"),TEXT("广州塔全景  ·  Esc 返回")},{TEXT("O"),TEXT("观察直射火箭落点  ·  Esc 返回")}
        };
        constexpr int Marks[]={16,19,19,21,0,5,0,2,6,10,7,8,9,20,11,4,21,4,13,16,14,15,19,21};
        static_assert(UE_ARRAY_COUNT(Marks)==UE_ARRAY_COUNT(Hints));
        for(int I=0;I<UE_ARRAY_COUNT(Hints);++I)
        {
            const float U=L+(27+I%2*455)*S,V=Top+(77+I/2*48)*S;
            DrawRect(Wire,U,V-S,429*S,S);
            Icon(Marks[I],U+2*S,V+12*S,23*S,Ice);
            Plate(U+34*S,V+9*S,112*S,30*S,4*S,FLinearColor(.025f,.068f,.095f,.9f),Wire);
            Label(Hints[I].Key,U+90*S,V+16*S,16*S,Amber,.5f);
            Caption(Canvas,Hints[I].Meaning,U+157*S,V+13*S,19*S,White);
        }
        return;
    }
    const auto& Pilot=P->Frame();
    const auto& Rival=P->Battle->Rival->Frame();
    const bool Won=Pilot.Hull()>0;
    auto Metric=[&](float Offset,int Mark,int Value,FLinearColor Color)
    {
        Icon(Mark,X+(Offset-46)*S,Y-101*S,29*S,Color);
        Label(FString::Printf(TEXT("%02d"),Value),X+(Offset-4)*S,Y-103*S,31*S,Color);
    };
    Metric(-152,17,FMath::CeilToInt(Pilot.Hull()),Ice);
    Metric(0,16,P->Battle->Turn,White);
    Metric(152,17,FMath::CeilToInt(Rival.Hull()),Red);
    Word(Won?50:51,X-100*S,Y-50*S,75*S,Won?White:Red);
    if(P->Battle->MagmaVictim!=INDEX_NONE)
        Caption(Canvas,TEXT("岩浆灼穿核心"),X,Y+32*S,19*S,Amber,.5f);
    const auto Back=Modal.Return(),Again=Modal.Replay();
    Plate(Back.X,Back.Y,Back.W,Back.H,6*S,Hover(Back)?Wire:Ink,Wire);
    Icon(14,Back.X+23*S,Back.Y+14*S,32*S,Ice);
    Word(52,Back.X+71*S,Back.Y+14*S,30*S,White);
    Label(TEXT("B"),Back.X+182*S,Back.Y+19*S,21*S,Ice);
    Plate(Again.X,Again.Y,Again.W,Again.H,6*S,Hover(Again)?White:Amber,Amber);
    Icon(15,Again.X+17*S,Again.Y+14*S,32*S,Ink);
    Caption(Canvas,TEXT("再战"),Again.X+64*S,Again.Y+15*S,28*S,Ink);
    Label(TEXT("R / ENTER"),Again.X+134*S,Again.Y+21*S,18*S,Ink);
}

void ACantonHUD::Instruments(ACantonPilot* P,float W,float H,float S)
{
    using namespace CantonHUDArt;
    using A=EMechAction;
    using namespace CantonGlass;
    const auto& Rival=P->Battle->Rival->Frame();
    const auto& Arsenal=*P->Arms;
    const FLinearColor Ink=SRGB(0x001720,.84f),Ice=SRGB(0x80fff3,.94f),White=SRGB(0xefffff);
    const FLinearColor Amber=SRGB(0xffc472),Red=SRGB(0xff644d);
    const float X=W*.5f,Y=P->SightHeight(H);
    const bool Map=P->Mode||P->bEntry||P->bScout;
    const bool PilotTurn=!P->Battle->bEnemyTurn;
    const FVector Eye=P->Lens->GetComponentLocation();
    const auto View=P->Lens->GetComponentRotation();
    const float Heading=FRotator::ClampAxis(View.Yaw+90.);
    const auto Signal=FSeismicContact::Observe(*P,*P->Battle->Rival);
    const FVector Target=Signal.Buried?Signal.Position:Rival.Parts.FindChecked("Body").Mesh->Bounds.Origin;
    const float Relative=FRotator::NormalizeAxis((Target-Eye).Rotation().Yaw-View.Yaw);
    const bool Salvo=!P->Rockets.IsEmpty()&&P->Rockets[0].Planned;
    if(!P->Mode&&!P->Drilling&&!Salvo)
    {
        // Project the web flight glass independently of the moving aiming ray.
        const float Top=.263f*H,Bottom=.742f*H,Extent=.213f*W;
        const float Center=Top+(.479f*H)*(P->bCockpit?-.03f:.11f);
        const float Span=Extent*.81f;
        for(int Sign:{-1,1})
        {
            const float U=X+Sign*Extent;
            for(float K:{Top,Top+.54f*(Bottom-Top),Bottom})
            {
                const float Edge=U-(K==Top||K==Bottom?Sign*.024f*Extent:0.f);
                Stroke(Canvas,{Edge,K+S},{U-Sign*.09f*Extent,K+S},3*S,Ink);
                Stroke(Canvas,{Edge,K},{U-Sign*.09f*Extent,K},1.6f*S,Ice);
            }
            if(P->bCockpit)
            {
                const float D=(Bottom-Top)*.04f;
                for(int I:{-1,1})
                {
                    const float V=I<0?Bottom:Top;
                    Stroke(Canvas,{U,V+D*I},{U,V+2*D*I},2*S,Ice);
                }
            }
        }
        Label(FString::Printf(TEXT("%.0f M/S"),P->Drive->Speed.Size()*.01),X+Extent-8*S,Top+8*S,17*S,Ice,1);
        Label(FString::Printf(TEXT("%.1fX"),1.f+1.5f*P->Optic),X+Extent-8*S,Bottom-23*S,17*S,Ice,1);
        const int Middle=FMath::RoundToInt(Heading/3);
        for(int I=Middle-20;I<=Middle+20;++I)
        {
            const int Angle=(I*3+360)%360;
            const float U=X+(I*3-Heading)*Span/60.f;
            const bool Major=Angle%30==0;
            DrawRect(Ink,U-S,Center,2.8f*S,(Major?11:6)*S);
            DrawRect(Ice,U,Center,S,(Major?10:5)*S);
            if(Major)
            {
                static const TCHAR* Directions[]={TEXT("N"),TEXT("E"),TEXT("S"),TEXT("W")};
                Label(Angle%90==0?FString(Directions[Angle/90]):FString::FromInt(Angle),U,Center+13*S,15*S,Ice,.5f);
            }
        }
        const auto Bearing=FString::Printf(TEXT("%03d"),FMath::RoundToInt(Heading)%360);
        Label(Bearing,X+S,Center-28*S,19*S,Ink,.5f);
        Label(Bearing,X,Center-30*S,19*S,Ice,.5f);
        Triangle(Canvas,{X-4*S,Center-9*S},{X+4*S,Center-9*S},{X,Center-2*S},Ice);
        const float Blip=X+FMath::Clamp(Relative,-60.f,60.f)*Span/60.f;
        Triangle(Canvas,{Blip-6*S,Center},{Blip+6*S,Center},{Blip,Center+10*S},Red);
        // A marker above the enemy is a line-of-sight indication. Keep the
        // tactical radar independent of whether this point can be seen.
        const auto* Head=Rival.Parts.FindChecked("Skull").Mesh.Get();
        const auto& Bounds=(Rival.Health("Skull")>0?Head:Rival.Parts.FindChecked("Body").Mesh.Get())->Bounds;
        FVector2D At;
        if(!P->bEntry&&PlayerOwner->ProjectWorldLocationToScreen(Bounds.Origin+FVector(0,0,Bounds.BoxExtent.Z+370),At,true)&&
            FMath::Abs(At.X-X)<W*.455f&&FMath::Abs(At.Y-.5*H)<H*.395f)
        {
            FCollisionQueryParams Query(SCENE_QUERY_STAT(ContactMarker),true,P);
            FHitResult First;
            if(!Signal.Buried&&(!P->Plaza->TraceWeapon(First,Eye,Target,Query)||First.GetActor()==P->Battle->Rival))
            {
                if(FMath::Abs(At.X-X)<32*S&&At.Y>=Center-34*S&&At.Y<Center+36*S)
                    At.Y=Center-42*S;
                Triangle(Canvas,At+FVector2D(-8,-13)*S,At+FVector2D(8,-13)*S,At,Red);
                Triangle(Canvas,At+FVector2D(-5,-11)*S,At+FVector2D(5,-11)*S,At-FVector2D(0,5)*S,Ink);
            }
        }
    }
    if(!P->Mode&&!P->bEntry)DrawTacticalMap(P,W,H,S);
    if(P->bDrawingBeam)
    {
        FVector2D Start,End;
        if(PlayerOwner->ProjectWorldLocationToScreen(P->BeamFrom,Start,true)&&PlayerOwner->ProjectWorldLocationToScreen(P->BeamTo,End,true))
        {
            const auto C=Arsenal.CanUse(A::Sweep)?Amber:Red;
            if(P->IsSweepGesture(P->SightRay().Dot(P->BeamPlaneNormal)))
            {
                DrawLine(Start.X,Start.Y,End.X,End.Y,Ink,5*S);
                DrawLine(Start.X,Start.Y,End.X,End.Y,C,2*S);
                Arc(Start.X,Start.Y,7*S,0,360,C,2*S);
                Word(42,X-23*S,Y+76*S,30*S,C);
            }
        }
    }
    const double Clearance=P->Frame().Base.Z-CantonArena::Lava;
    if(!P->Immersions.IsEmpty()&&!P->Battle->bEnded)
    {
        const auto* Hot=&P->Immersions.CreateConstIterator().Value();
        for(const auto& Entry:P->Immersions)
            if(Entry.Value.Depth>Hot->Depth||Entry.Key=="Body")Hot=&Entry.Value;
        if(const auto* Core=P->Immersions.Find("Body"))Hot=Core;
        const FName Zone=FCombatFrame::Section(Hot->Joint);
        const TCHAR* Area=Zone=="FootL"?TEXT("左脚"):Zone=="FootR"?TEXT("右脚"):
            Zone=="LegL"?TEXT("左腿"):Zone=="LegR"?TEXT("右腿"):
            Zone=="ArmL"?TEXT("左臂"):Zone=="ArmR"?TEXT("右臂"):
            Zone=="Cannon"?TEXT("肩炮"):Zone=="Head"?TEXT("头部"):TEXT("核心");
        Bevel(Canvas,X-132*S,H*.205f,264*S,31*S,6*S,Ink,Red,S);
        Caption(Canvas,FString::Printf(TEXT("岩浆灼伤  %s  %d%%"),Area,FMath::CeilToInt(P->Frame().Health(Hot->Joint)*100)),
            X,H*.21f,18*S,Amber,.5f);
    }
    else if(!Map&&Clearance>=0.&&Clearance<2600.)
    {
        Bevel(Canvas,X-86*S,H*.205f,172*S,29*S,6*S,Ink,Red,S);
        Caption(Canvas,FString::Printf(TEXT("距限深  %.1f M"),Clearance*.01),X,H*.21f,18*S,Amber,.5f);
    }
    if(Map||(P->Drilling&&P->Drilling!=2)||Salvo||!PilotTurn)return;
    FHitResult Hit;
    P->AimPoint(&Hit);
    const bool OnMech=Hit.GetActor()==P->Battle->Rival&&Hit.GetComponent()&&!Hit.GetComponent()->ComponentTags.IsEmpty();
    bool Blocked=false;
    if(Arsenal.Selected==A::Wall&&Arsenal.CanUse(A::Wall)&&!P->Busy())
    {
        FVector Anchor;
        Blocked=!CantonWallSite(*P,*P->Plaza,Rival.Base,Anchor,false);
        Bevel(Canvas,X-132*S,Y+48*S,264*S,33*S,5*S,Ink,Blocked?Red:Ice,S);
        Caption(Canvas,Blocked?TEXT("掩体前方需要平整空地"):TEXT("左键展开掩体"),X,Y+55*S,19*S,Blocked?Red:Ice,.5f);
    }
    if(!P->Busy()&&Arsenal.CanUse(Arsenal.Selected)&&(Arsenal.Selected==A::Gun||Arsenal.Selected==A::Rocket))
    {
        FName Support=TEXT("Gun");
        const FVector End=Arsenal.Selected==A::Gun?Arsenal.Port(true):P->RocketPort(Support);
        FHitResult Contact;
        Blocked=P->MuzzleBlocked(P,Support,End,Contact,false)&&Contact.GetActor()!=P->Battle->Rival;
    }
    const auto Bracket=Blocked?Amber:OnMech?Red:Ice;
    const float Zoom=FMath::Clamp(W*.0665f,56.f,127.f)/96.f;
    const float Compression=Zoom*(OnMech?.86f:1.f);
    auto Line=[&](float X0,float Y0,float X1,float Y1,float Weight,FLinearColor Color)
    {
        Stroke(Canvas,{X+X0,Y+Y0+S},{X+X1,Y+Y1+S},Weight+S,Ink);
        Stroke(Canvas,{X+X0,Y+Y0},{X+X1,Y+Y1},Weight,Color);
    };
    for(int I:{-1,1})
    {
        for(int J:{-1,1})
        {
            Line(I*3*Zoom,J*3*Zoom,I*10*Zoom,J*10*Zoom,1.8f*Zoom,Ice);
            if(P->HitPulse>0)Line(I*12*Zoom,J*12*Zoom,I*20*Zoom,J*20*Zoom,3*Zoom,Amber);
            Line(I*26*Compression,J*11*Compression,I*32*Compression,J*11*Compression,2.3f*Zoom,Bracket);
        }
        Line(I*30*Compression,0,I*36*Compression,0,2.3f*Zoom,Bracket);
    }
    if(Blocked)Line(-12*Zoom,15*Zoom,12*Zoom,-15*Zoom,2*Zoom,Amber);
    DrawRect(White,X-1.6f*Zoom,Y-1.6f*Zoom,3.2f*Zoom,3.2f*Zoom);
    if(P->Busy()||P->bDrawingBeam)return;
    const float U=X+47*Zoom,V=Y-13*S;
    if(OnMech)
    {
        const FName Joint=Hit.GetComponent()->ComponentTags[0];
        if(!Rival.Parts.Contains(Joint))return;
        const auto& Section=Rival.Sections.FindChecked(FCombatFrame::Section(Joint));
        const FLinearColor C=Section.HP<Section.Max*.4f?Red:Amber;
        Bevel(Canvas,U,V,92*S,27*S,4*S,Ink,C,0);
        Module(*this,P->Battle->Rival->Arms->Build.Title(CantonBay::SlotFor(Joint)),U+4*S,V+2*S,23*S,C);
        Label(FString::FromInt(FMath::CeilToInt(Section.HP)),U+83*S,V+3*S,19*S,C,1);
        DrawRect(C,U,V+25*S,92*S*Section.HP/Section.Max,2*S);
    }
    else
    {
        Bevel(Canvas,U,V,78*S,25*S,4*S,Ink,Ice,0);
        Label(Hit.bBlockingHit?FString::Printf(TEXT("%.0f M"),Hit.Distance*.01f):FString(TEXT("--")),U+39*S,V+3*S,17*S,Ice,.5f);
    }
}
