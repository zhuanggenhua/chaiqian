#include "../CantonBattle.h"
#include "../SeismicContact.h"
#include "../Breakout.h"
#include "../BlockChart.h"
#include "../CantonArena.h"
#include "../CantonTower.h"
#include "Engine/Texture2D.h"
#include "ProceduralMeshComponent.h"
#include "DeckGlass.h"
#include "CanvasItem.h"
#include "CanvasTypes.h"
#include "Engine/Canvas.h"
#include "GlobalRenderResources.h"
#include "Camera/CameraComponent.h"

namespace CantonChart
{
using V=FVector2D;
using C=FLinearColor;
using CantonGlass::SRGB;
// T_Survey contains the static terrain, surveyed tree rows and footprints.
// Live damage and the selected tunnel slice share its north-up projection.
using namespace CantonArena;
constexpr double Border=1600., Span=East-West, CmPerUnit=(Span+Border*2)/320.;
static_assert(East-West==South-North);
constexpr double EdgeUnit=Span/(2*CmPerUnit);
constexpr double MiddleX=(East+West)*.5, MiddleY=(North+South)*.5;
static_assert(CmPerUnit==170 && MiddleY==12400);
inline V ToChart(V Cm){return (Cm-V(MiddleX,MiddleY))/CmPerUnit;}

struct FPlot
{
    FCanvasTriangleItem Item;
    V Center;
    double Scale;
    FPlot(V Ctr,double Side):Item(V::ZeroVector,V::ZeroVector,V::ZeroVector,GWhiteTexture),Center(Ctr),Scale(Side/320.)
    {
        Item.TriangleList.Reset();
        Item.TriangleList.Reserve(1600);
        Item.BlendMode=SE_BLEND_Translucent;
    }
    void Emit(V A,V B,V D,C Ink)
    {
        auto& T=Item.TriangleList.AddDefaulted_GetRef();
        T.V0_Pos=Center+A*Scale; T.V1_Pos=Center+B*Scale; T.V2_Pos=Center+D*Scale;
        T.V0_UV=T.V1_UV=T.V2_UV=V::ZeroVector;
        T.V0_Color=T.V1_Color=T.V2_Color=Ink;
    }
    void Tri(V A,V B,V D,C Ink)
    {
        if(FMath::Max3(A.GetAbsMax(),B.GetAbsMax(),D.GetAbsMax())<=160.){Emit(A,B,D,Ink);return;}
        if(FMath::Min3(A.X,B.X,D.X)>160||FMath::Max3(A.X,B.X,D.X)<-160||
           FMath::Min3(A.Y,B.Y,D.Y)>160||FMath::Max3(A.Y,B.Y,D.Y)<-160)return;
        V Points[2][10]={{A,B,D}};
        int Count=3;
        for(int Edge=0;Edge<4&&Count>=3;++Edge)
        {
            const int Axis=Edge>>1;
            const double Sign=(Edge%2)?1.:-1.;
            V* Src=Points[Edge&1]; V* Dst=Points[1-(Edge&1)];
            int N=0;
            V Prev=Src[Count-1];
            double Last=160.-Sign*Prev[Axis];
            for(int I=0;I<Count;++I)
            {
                const double Dist=160.-Sign*Src[I][Axis];
                if((Last<0)!=(Dist<0))Dst[N++]=Prev+(Src[I]-Prev)*(Last/(Last-Dist));
                if(Dist>=0)Dst[N++]=Src[I];
                Last=Dist; Prev=Src[I];
            }
            Count=N;
        }
        for(int I=2;I<Count;++I)Emit(Points[0][0],Points[0][I-1],Points[0][I],Ink);
    }
    void Line(V A,V B,double Width,C Ink)
    {
        V N=V(A.Y-B.Y,B.X-A.X).GetSafeNormal()*FMath::Max(.5/Scale,Width)*.5;
        Tri(A+N,A-N,B-N,Ink);Tri(A+N,B-N,B+N,Ink);
    }
    void Box(V A,V B,C Ink)
    {
        Tri(A,V(B.X,A.Y),B,Ink);Tri(A,B,V(A.X,B.Y),Ink);
    }
    void Disc(V O,double Radius,C Fill,C Outline=C::Transparent,double Stroke=1.)
    {
        if(O.GetAbsMax()>160.+Radius+Stroke)return;
        int N=FMath::Clamp(int(Radius*1.4),12,96);
        V Prev=O+V(Radius,0);
        for(int I=1;I<=N;++I)
        {
            double A=UE_DOUBLE_TWO_PI*I/N;
            V Q=O+V(FMath::Cos(A),FMath::Sin(A))*Radius;
            if(Fill.A>0)Tri(O,Prev,Q,Fill);
            if(Outline.A>0)Line(Prev,Q,Stroke,Outline);
            Prev=Q;
        }
    }
};
}

void ACantonHUD::DrawTacticalMap(ACantonPilot* P,float W,float H,float S)
{
    using namespace CantonChart;
    const auto& Frame=P->Frame();
    const FVector Base=Frame.Base;
    const double Depth=P->Plaza->Grade(Base)-Base.Z;
    const bool Cab=P->bCockpit, Boring=P->Drilling==2, Tunnel=Boring||Depth>1100.;
    const float Outer=Tunnel?FMath::Min(W*.16f,H*.23f):Cab?FMath::Min(W*.16f,H*.21f):FMath::Min(W*.12f,H*.19f);
    const float X=W*.5f, Padding=FMath::Max(3.f,5.f*S), Size=Outer-2*Padding;
    const float Top=H*(Cab?.994f:.98f)-Outer+Padding;
    CantonGlass::Panel(Canvas,X-Outer*.5f,Top-Padding,Outer,Outer,S,4.f);
    DrawRect(SRGB(0x10232d),X-Size*.5f,Top,Size,Size);
    FPlot Map(V(X,Top+.5f*Size),Size);
    constexpr double E=EdgeUnit;
    const double Side=2*E*Map.Scale;
    if(TerrainChart)DrawTexture(TerrainChart,X-Side*.5,Top+(Size-Side)*.5,Side,Side,0,0,1,1);
    // This road is laid over the older plaza. Paint before the live
    // foundation and cut overlays so a broken carriageway remains legible.
    Map.Box(ToChart({-9500.,30400.}),ToChart({9500.,35200.}),SRGB(0x4e686c));
    Map.Box(ToChart({-9500.,31200.}),ToChart({9500.,34400.}),SRGB(0x243f48));
    Map.Line(ToChart({-9500.,32800.}),ToChart({9500.,32800.}),.83,SRGB(0xf5cd86,.76f));
    const V O=ToChart(V(Base));
    const C Boundary=SRGB(0x82c9cd,.90f);
    for(int I=1;I<8;++I)
    {
        double U=E*(I*.25-1.);
        const C Grid=SRGB(0xb0d5dd,I==4?.29f:.16f);
        Map.Line({U,-E},{U,E},1.25,Grid); Map.Line({-E,U},{E,U},1.25,Grid);
    }
    P->Plaza->VisitMapCells([&](V At,V Extent,float Damage){
        const V A=ToChart(At-Extent), B=ToChart(At+Extent);
        Map.Box(A,B,FMath::Lerp(SRGB(0x809faa),SRGB(0x382b2a),Damage));
        Map.Line(A,{B.X,A.Y},.82,SRGB(Damage>.04f?0xffac63:0xe1ffff,Damage>.04f?.94f:.42f));
        Map.Line(A,{A.X,B.Y},.82,SRGB(0xe1ffff,.33f));
    });
    // Use the surveyed 24 foundation members instead of an idealized circle.
    for(const auto& Surface:P->Plaza->City)
    {
        if(Surface.Index!=17||Surface.Members.Num()<CantonTower::Columns)continue;
        uint32 LostColumns=0;
        for(const uint32 Mask:P->Plaza->LostSupports)LostColumns|=Mask;
        for(int I=0;I<CantonTower::Columns;++I)
        {
            const auto& Foot=Surface.Members[I];
            const V A=ToChart(V(Foot.Center)), B=ToChart(V(Surface.Members[(I+1)%CantonTower::Columns].Center));
            const bool Lost=Foot.Severed||(LostColumns&(1u<<I))||P->Plaza->TowerDrop>0;
            Map.Tri(ToChart(V::ZeroVector),A,B,SRGB(Lost?0x522e24:0x205368,.93f));
            Map.Line(A,B,2.6,SRGB(Lost?0xff9e56:0xaff7ed));
            if((I%3)==0||Lost)Map.Disc(A,1.95,SRGB(Lost?0xff914b:0xdeffff));
        }
        break;
    }
    // Once a floor is released, its live physics transform owns its position.
    if(P->Plaza->TowerDrop>0)
    {
        auto DrawDebris=[&](UProceduralMeshComponent* Body)
        {
            if(!Body||!Body->IsVisible()||!Body->IsSimulatingPhysics())return;
            const auto Ext=Body->Bounds.BoxExtent;
            const V Center=ToChart(V(Body->Bounds.Origin)), Width=V(Ext)/CmPerUnit;
            Map.Box(Center-Width,Center+Width,SRGB(0xbc7454,.43f));
            Map.Line(Center-Width,Center+V(Width.X,-Width.Y),1.5,SRGB(0xffbe73,.92f));
        };
        for(const auto& Pair:P->Plaza->Storeys)
        {
            DrawDebris(Pair.Value.Body.Get());
            for(const auto& Part:Pair.Value.Fragments)DrawDebris(Part.Body.Get());
        }
    }
    if(Tunnel)Map.Box({-E,-E},{E,E},SRGB(0x041423,.41f));
    // Slice the actual excavation volumes at chassis height underground,
    // and at surface elevation above ground. A 32m bucket index bounds the
    // work for contour samples, even after a long underground battle.
    constexpr double Cell=3200.;
    auto Bucket=[](V A){return FIntPoint(FMath::FloorToInt(A.X/Cell),FMath::FloorToInt(A.Y/Cell));};
    TMap<FIntPoint,TArray<const FVector4*,TInlineAllocator<8>>> Slice;
    const double Level=FMath::Min(Base.Z+4350.*Frame.Scale,double(P->Plaza->Grade(Base)));
    for(const FVector4& Cut:P->Plaza->Voids)
    {
        const V At=ToChart(V(Cut.X,Cut.Y));
        const double Dz=Cut.Z-(Tunnel?Level:P->Plaza->Grade(FVector(Cut)));
        const double R2=Cut.W*Cut.W-Dz*Dz;
        if(R2<=0)continue;
        const double Radius=FMath::Sqrt(R2)/CmPerUnit;
        const bool Pit=!Tunnel&&Cut.W<3000;
        if(Tunnel)
        {
            const V Center(Cut.X,Cut.Y), Extent(FMath::Sqrt(R2));
            const FIntPoint Lo=Bucket(Center-Extent), Hi=Bucket(Center+Extent);
            for(int I=Lo.X;I<=Hi.X;++I)for(int J=Lo.Y;J<=Hi.Y;++J)
                Slice.FindOrAdd(FIntPoint(I,J)).Add(&Cut);
            Map.Disc(At,Radius,SRGB(0x1c7d90));
            continue;
        }
        Map.Disc(At,Radius,SRGB(Pit?0x2f1d17:0x063247),Pit?SRGB(0xffae6d):C::Transparent,1.9);
        if(!Pit)Map.Disc(At,FMath::Max(.6,Radius-1.65),SRGB(0x081b2c));
    }
    if(Tunnel)
    {
        // Open boundaries of the union only: overlapping drill steps form
        // a continuous corridor rather than a trail of sonar circles.
        for(const FVector4& Cut:P->Plaza->Voids)
        {
            const double R2=Cut.W*Cut.W-FMath::Square(Cut.Z-Level);
            if(R2<=0)continue;
            const double Radius=FMath::Sqrt(R2);
            const V At(Cut.X,Cut.Y);
            V A=At+V(Radius,0);
            for(int I=1;I<=32;++I)
            {
                const double Angle=UE_DOUBLE_TWO_PI*I/32.;
                const V B=At+V(FMath::Cos(Angle),FMath::Sin(Angle))*Radius;
                const FVector Mid((A+B)*.5,Level);
                const auto* Nearby=Slice.Find(Bucket(V(Mid)));
                if(!Nearby||!Nearby->ContainsByPredicate([&](const FVector4* Other){
                    return Other!=&Cut&&FVector::DistSquared(Mid,FVector(*Other))<Other->W*Other->W;
                }))Map.Line(ToChart(A),ToChart(B),1.75,SRGB(0x4ae2ee));
                A=B;
            }
        }
    }
    if(!Tunnel)
    {
        P->Plaza->VisitMapCells([&](V At,V Extent,float Damage){
            if(Damage<.035f)return;
            const V A=ToChart(At-Extent),B=ToChart(At+Extent);
            const C Loss=SRGB(0xffac63,.96f);
            Map.Line(A,{B.X,A.Y},1.65,Loss);Map.Line(A,{A.X,B.Y},1.65,Loss);
            Map.Line(B,{B.X,A.Y},1.65,Loss);Map.Line(B,{A.X,B.Y},1.65,Loss);
        });
        if(P->Plaza->Blocks)VisitCantonBlocks(*P->Plaza->Blocks,[&](V A,V B,V D,V F,double Damage){
            const auto Tint=FMath::Lerp(SRGB(0x7394a2,.88f),SRGB(0x4d2f28,.87f),float(Damage));
            A=ToChart(A); B=ToChart(B); D=ToChart(D); F=ToChart(F);
            Map.Tri(A,B,D,Tint);Map.Tri(A,D,F,Tint);
            Map.Line(A,B,1.5,SRGB(0xffac63));Map.Line(A,F,1.5,SRGB(0xffac63));
        });
    }
    const V Eye=ToChart(V(P->Lens->GetComponentLocation()));
    const auto Rotation=P->Lens->GetComponentQuat();
    const double Aperture=FMath::Tan(FMath::DegreesToRadians(P->Lens->FieldOfView*.5));
    auto EdgeRay=[&](double Sign){return V(Rotation.RotateVector(FVector(1.,Sign*Aperture,0))).GetSafeNormal();};
    const V Left=Eye+EdgeRay(-1)*1400,Right=Eye+EdgeRay(1)*1400;
    Map.Tri(Eye,Left,Right,SRGB(0x8af4ff,.092f));
    Map.Line(Eye,Left,1.4,SRGB(0x8af4ff,.52f));Map.Line(Eye,Right,1.4,SRGB(0x8af4ff,.52f));
    // Navigation markings sit on the glass, above the underground
    // attenuation, projected field of view and overhanging debris.
    for(double Sign:{-1.,1.})
    {
        Map.Line({Sign*E,-E},{Sign*E,E},2.5,Boundary);
        Map.Line({-E,Sign*E},{E,Sign*E},2.5,Boundary);
    }
    const auto Signal=FSeismicContact::Observe(*P,*P->Battle->Rival);
    const V Enemy=ToChart(V(Signal.Position));
    if(Boring)
    {
        const FVector Mouth=CantonBreakout::Mouth(*P->Plaza,Frame);
        FVector HitPoint;
        const bool Near=!Signal.Buried&&!CantonBreakout::Contact(*P->Plaza,P->Battle->Rival->Frame(),Mouth,HitPoint).IsNone();
        Map.Disc(ToChart(V(Mouth)),CantonBreakout::Radius/CmPerUnit,SRGB(Near?0xffae36:0x96f8ff,.13f),SRGB(Near?0xffc55e:0xadf9ff),1.55);
    }
    if(P->Barrier)
    {
        const V Along(-P->WallNormal.Y,P->WallNormal.X);
        Map.Line(ToChart(V(P->WallPos)-Along*1800.),ToChart(V(P->WallPos)+Along*1800.),3,SRGB(0x9cfbff));
        Label(FString::Printf(TEXT("WALL   %02d"),FMath::CeilToInt(P->WallLife)),X,Top-25*S,17*S,SRGB(0xacffff),.5f);
    }
    for(const auto& Q:P->Targets)Map.Disc(ToChart(V(Q)),2300./CmPerUnit,SRGB(0x66ffee,.03f),SRGB(0xb6f6fc));
    for(const auto& R:P->Rockets)
    {
        if(R.Planned&&R.Slot==1)
        {
            const auto Point=ToChart(V(R.Goal));
            Map.Disc(Point,2300./CmPerUnit,SRGB(0xffbe3a,.13f),SRGB(0xffcf67));
            Map.Disc(Point,2300./CmPerUnit*FMath::Clamp(1.-R.T/R.Duration,.02,1.),C::Transparent,SRGB(0xffcf67));
        }
        if(R.T>=0)Map.Disc(ToChart(V(R.Last)),2.3,SRGB(0xfff1bc));
    }
    const V Dir=(Enemy-O).GetSafeNormal(), Perp(-Dir.Y,Dir.X);
    const double Distance=(Enemy-O).Size();
    for(double U=0;U<Distance&&U<480;U+=9.)Map.Line(O+Dir*U,O+Dir*FMath::Min(U+4.,Distance),1.65,SRGB(0xff937f,.85f));
    const C Hostile=SRGB(0xff5945);
    if(Enemy.GetAbsMax()>E)
    {
        auto Exit=[](double Origin,double D){return FMath::Abs(D)<1.e-6?1.e9:((D>0?EdgeUnit:-EdgeUnit)-Origin)/D;};
        const V Tip=O.GetAbsMax()<=E?O+Dir*FMath::Min(Exit(O.X,Dir.X),Exit(O.Y,Dir.Y)):Enemy*(E/Enemy.GetAbsMax());
        for(double Sign:{-1.,1.})Map.Line(Tip,Tip-Dir*12+Perp*Sign*8,3.4,Hostile);
    }
    else if(Signal.Buried)
    {
        const V Delta(FSeismicContact::Cell*.5/CmPerUnit);
        Map.Box(Enemy-Delta,Enemy+Delta,SRGB(0xffaf44,.33f));
        for(double Sign:{-1.,1.})
        {
            V A=Enemy+Delta*Sign;
            Map.Line(A,A-V(0,Delta.Y*2*Sign),2.4,SRGB(0xffc066));
            Map.Line(A,A-V(Delta.X*2*Sign,0),2.4,SRGB(0xffc066));
        }
    }
    else
    {
        for(double Sign:{-1.,1.})
        {
            Map.Tri(Enemy+V(-9,0),Enemy+V(9,0),Enemy+V(0,9*Sign),SRGB(0x2b1010));
            Map.Tri(Enemy+V(-7,0),Enemy+V(7,0),Enemy+V(0,7*Sign),Hostile);
        }
    }
    const V Forward=V(FRotator(0,Frame.Yaw,0).Vector()), RightBody(-Forward.Y,Forward.X);
    const V Self=O.GetAbsMax()>154?O*(154./O.GetAbsMax()):O;
    for(double Sign:{-1.,1.})
    {
        Map.Tri(Self+Forward*15,Self-Forward*10+RightBody*Sign*10,Self-Forward*5,SRGB(0x03212b));
        Map.Tri(Self+Forward*12,Self-Forward*7+RightBody*Sign*7,Self-Forward*3,SRGB(0xadfff8));
    }
    constexpr double Length=6400./CmPerUnit;
    Map.Box({-148,113},{-89,148},SRGB(0x081922,.78f));
    Map.Line({-139,141},{-139+Length,141},2.7,SRGB(0xc8ffff));
    for(double I:{0.,.5,1.})Map.Line({-139+I*Length,141},{-139+I*Length,136},2,SRGB(0xc8ffff));
    Canvas->DrawItem(Map.Item);
    const float L=X-Size*.5f, Unit=Size/320;
    DrawRect(SRGB(0x081922,.87f),L+12*Unit,Top+12*Unit,26*Unit,29*Unit);
    Label(TEXT("64M"),L+41*Unit,Top+274*Unit,20*Unit,SRGB(0xb5ffff),.5f);
    Label(TEXT("N"),L+25*Unit,Top+14*Unit,25*Unit,SRGB(0xcffaff),.5f);
    if(Tunnel)
    {
        DrawRect(SRGB(0x081922,.92f),L+210*Unit,Top+277*Unit,97*Unit,30*Unit);
        Label(FString::Printf(TEXT("-%.0f M"),FMath::Max(0.,Depth*.01)),L+302*Unit,Top+280*Unit,24*Unit,SRGB(0xabfaff),1.f);
    }
}
