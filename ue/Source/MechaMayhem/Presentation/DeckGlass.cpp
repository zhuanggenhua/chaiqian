#include "DeckGlass.h"
#include "CanvasItem.h"
#include "CanvasTypes.h"
#include "Engine/Canvas.h"
#include "GlobalRenderResources.h"
#include "Math/TranslationMatrix.h"

namespace CantonGlass
{
    FLinearColor SRGB(uint32 Color,float Alpha)
    {
        FLinearColor C=FLinearColor::FromSRGBColor(FColor((Color>>16)&255,(Color>>8)&255,Color&255));
        C.A=Alpha;
        return C;
    }

    FPlaneMap::FPlaneMap(float CenterX,float CenterY,float Perspective,float Yaw,float Skew,
        float Pitch,float ShiftX,float ShiftY)
    {
        // Same composition as CSS perspective, rotateY, rotateX, skewX.
        // Preserve the projective W so both label edges and pointer hits
        // agree at the near and far ends of the screen.
        const double Angle=FMath::DegreesToRadians(double(Yaw));
        const double C=FMath::Cos(Angle),Q=FMath::Tan(FMath::DegreesToRadians(double(Skew)));
        const double Tilt=FMath::DegreesToRadians(double(Pitch)), D=FMath::Max(1.f,Perspective);
        const double T=FMath::Sin(Angle), K=T/D, R=FMath::Sin(Tilt);
        const FVector Pivot(CenterX,CenterY,0);
        Matrix=FTranslationMatrix(-Pivot)*
            FMatrix(FPlane(C,0,0,K),FPlane(C*Q+T*R,FMath::Cos(Tilt),0,K*Q-C*R/D),
                FPlane(0,0,1,0),FPlane(0,0,0,1))*
            FTranslationMatrix(Pivot+FVector(ShiftX,ShiftY,0));
    }

    static FVector2D Project(const FMatrix& M,float X,float Y)
    {
        const FVector4 V=M.TransformFVector4(FVector4(X,Y,0,1));
        return FVector2D(V.X/V.W,V.Y/V.W);
    }
    FVector2D FPlaneMap::Local(float X,float Y)const{return Project(Matrix.InverseFast(),X,Y);}
    FVector2D FPlaneMap::Screen(float X,float Y)const{return Project(Matrix,X,Y);}
    FScope::FScope(UCanvas* Canvas,const FPlaneMap& Transform):Target(Canvas->Canvas)
    {
        Target->PushRelativeTransform(Transform.Matrix);
    }
    FScope::~FScope(){Target->PopTransform();}

    // Use one translucent vertex batch for the glass, rather than spawning
    // materials or rendering a screen-sized secondary target for each panel.
    struct FSurface
    {
        FCanvasTriangleItem Item;
        FSurface():Item(FVector2D::ZeroVector,FVector2D::ZeroVector,FVector2D::ZeroVector,GWhiteTexture)
        {
            Item.TriangleList.Reset();
            Item.BlendMode=SE_BLEND_Translucent;
        }
        void Tri(FVector2D A,FVector2D B,FVector2D C,FLinearColor CA,FLinearColor CB,FLinearColor CC)
        {
            FCanvasUVTri& T=Item.TriangleList.AddDefaulted_GetRef();
            T.V0_Pos=A; T.V1_Pos=B; T.V2_Pos=C;
            T.V0_UV=T.V1_UV=T.V2_UV=FVector2D::ZeroVector;
            T.V0_Color=CA; T.V1_Color=CB; T.V2_Color=CC;
        }
        void Edge(FVector2D A,FVector2D B,FVector2D C,FVector2D D,FLinearColor Outer,FLinearColor Inner)
        {
            Tri(A,B,C,Outer,Outer,Inner);
            Tri(A,C,D,Outer,Inner,Inner);
        }
        void Paint(UCanvas* Canvas){Canvas->DrawItem(Item);}
    };
    void Triangle(UCanvas* Canvas,FVector2D A,FVector2D B,FVector2D C,FLinearColor Color)
    {
        FSurface Surface;
        Surface.Tri(A,B,C,Color,Color,Color);
        Surface.Paint(Canvas);
    }
    void Stroke(UCanvas* Canvas,FVector2D A,FVector2D B,float Width,FLinearColor Color)
    {
        const FVector2D Offset=FVector2D(A.Y-B.Y,B.X-A.X).GetSafeNormal()*(Width*.5);
        FSurface Surface;
        Surface.Edge(A-Offset,B-Offset,B+Offset,A+Offset,Color,Color);
        Surface.Paint(Canvas);
    }

    struct FContour
    {
        FVector2D P[8];
        FContour(float X,float Y,float W,float H,float Corner,float Inset)
        {
            const float L=X+Inset,R=X+W-Inset,T=Y+Inset,B=Y+H-Inset;
            const float C=FMath::Clamp(Corner-.586f*Inset,0.f,.5f*FMath::Min(R-L,B-T));
            P[0]={L+C,T};P[1]={R-C,T};P[2]={R,T+C};P[3]={R,B-C};
            P[4]={R-C,B};P[5]={L+C,B};P[6]={L,B-C};P[7]={L,T+C};
        }
        void Border(FSurface& Surface,const FContour& Inner,FLinearColor A,FLinearColor B)const
        {
            for(int I=0;I<8;++I)
            {
                const int J=(I+1)%8;
                Surface.Edge(P[I],P[J],Inner.P[J],Inner.P[I],A,B);
            }
        }
    };

    struct FTintAxis
    {
        FVector2D Unit;
        double Offset;
        FTintAxis(float X,float Y,float W,float H,float Degrees)
        {
            const double R=FMath::DegreesToRadians(double(Degrees));
            const FVector2D Direction(FMath::Sin(R),-FMath::Cos(R));
            Unit=Direction/(W*FMath::Abs(Direction.X)+H*FMath::Abs(Direction.Y));
            Offset=.5-FVector2D::DotProduct(Unit,FVector2D(X+.5*W,Y+.5*H));
        }
        float At(FVector2D Point)const{return FMath::Clamp(float(FVector2D::DotProduct(Point,Unit)+Offset),0.f,1.f);}
    };

    void Gradient(UCanvas* Canvas,float X,float Y,float W,float H,FLinearColor Start,FLinearColor End,float Degrees)
    {
        if(W<=0||H<=0)return;
        const FTintAxis Axis(X,Y,W,H,Degrees);
        const auto Color=[&](FVector2D At){return FMath::Lerp(Start,End,Axis.At(At));};
        const FVector2D A(X,Y),B(X+W,Y),C(X+W,Y+H),D(X,Y+H);
        FSurface Surface;
        Surface.Tri(A,B,C,Color(A),Color(B),Color(C));
        Surface.Tri(A,C,D,Color(A),Color(C),Color(D));
        Surface.Paint(Canvas);
    }

    void Bevel(UCanvas* Canvas,float X,float Y,float W,float H,float Corner,FLinearColor Fill,FLinearColor Edge,float StrokeWidth)
    {
        const FContour Border(X,Y,W,H,Corner,0);
        FSurface Surface;
        Surface.Item.TriangleList.Reserve(24);
        for(int I=1;I<7;++I)
            Surface.Tri(Border.P[0],Border.P[I],Border.P[I+1],Fill,Fill,Fill);
        if(StrokeWidth>0)
            Border.Border(Surface,FContour(X,Y,W,H,Corner,StrokeWidth),Edge,Edge);
        Surface.Paint(Canvas);
    }

    void Console(UCanvas* Canvas,float X,float Y,float W,float H,float S,
        float Side,float Lift,float Sway,float Pitch,float Depth)
    {
        // Separated optical planes. The rear housing and the front
        // illuminated surface have different displacements under head motion.
        const float DX=S*(Side*8.f-Sway*1.8f)*Depth;
        const float DY=S*(Lift*7.f+Pitch*1.5f)*Depth;
        const FContour Front(X,Y,W,H,9*S,0);
        const FContour Back(X+DX,Y+DY,W,H,9*S,0);
        FSurface Assembly;
        Assembly.Item.TriangleList.Reserve(64);
        for(int I=0;I<8;++I)
        {
            const int J=(I+1)%8;
            const auto A=Front.P[I],B=Front.P[J];
            if((B.X-A.X)*DY-(B.Y-A.Y)*DX>=0)continue;
            const float Light=I==0?.9f:I==2||I==6?.62f:.36f;
            Assembly.Edge(A,B,Back.P[J],Back.P[I],SRGB(0x5daaa9,Light),SRGB(0x061317,.97f));
            Assembly.Edge(FMath::Lerp(A,Back.P[I],.63),FMath::Lerp(B,Back.P[J],.63),
                Back.P[J],Back.P[I],SRGB(0x122a34,.95f),SRGB(0x020d16,.94f));
        }
        Assembly.Paint(Canvas);
        Bevel(Canvas,X+DX*.52f,Y+DY*.52f,W,H,9*S,SRGB(0x021620,.36f),SRGB(0x599c9c,.68f),1.5f*S);
        Panel(Canvas,X,Y,W,H,S);
        // Reflection slides over the internal emitters, never over glyphs.
        const double Left=X+9*S,Right=X+W-9*S,Top=Y+4*S,Bottom=Y+H-4*S;
        const double U=X+W*(.51+.22*Side-.048*Sway);
        const double Tilt=H*(.26+.055*Pitch);
        const auto Clear=SRGB(0x91ece7,0),Glow=SRGB(0xc3ffff,.10f*Depth);
        FSurface Coating;
        Coating.Edge({Left,Top},{Right,Top},{Right,Top+H*.24},{Left,Top+H*.24},SRGB(0x99eeea,.16f*Depth),Clear);
        const double Mid=FMath::Clamp(U,Left+Tilt*.5+W*.065,Right-Tilt*.5-W*.065);
        Coating.Edge({Mid+Tilt*.5,Top},{Mid-Tilt*.5,Bottom},
            {Mid-Tilt*.5+W*.065,Bottom},{Mid+Tilt*.5+W*.065,Top},Glow,Clear);
        Coating.Edge({Left,Top},{Left+W*.28,Top},{Left+W*.28,Top+S},{Left,Top+S},SRGB(0xcaffff,.73f),Clear);
        Coating.Paint(Canvas);
    }

    void Panel(UCanvas* Canvas,float X,float Y,float W,float H,float Scale,float Corner)
    {
        if(W<=0||H<=0)return;
        const float S=FMath::Min(FMath::Max(.82f,Scale),.09f*FMath::Min(H,W));
        const auto Contour=[&](float Inset){return FContour(X,Y,W,H,Corner*Scale,Inset*S);};
        const FContour Rim=Contour(0),Lip=Contour(1.1f),Liner=Contour(3),Glass=Contour(4);
        const FTintAxis Axis(X,Y,W,H,165);
        const auto Top=SRGB(0x0e5961,.59f),Mid=SRGB(0x02141f,.69f),Base=SRGB(0x104851,.7f);
        const auto Shade=[&](FVector2D At)
        {
            const float T=Axis.At(At);
            return T<.54f?FMath::Lerp(Top,Mid,T/.54f):FMath::Lerp(Mid,Base,(T-.54f)/.46f);
        };
        FSurface Surface;
        Surface.Item.TriangleList.Reserve(96);
        // Subdivide at the second colour stop on each edge, so the transition
        // is straight across all eight sides even on unusually wide monitors.
        const FVector2D Center(X+.54f*W,Y+.54f*H);
        for(int I=0;I<8;++I)
        {
            const FVector2D A=Rim.P[I],B=Rim.P[(I+1)%8];
            const float TA=Axis.At(A),TB=Axis.At(B);
            if((TA-.54f)*(TB-.54f)<0)
            {
                const FVector2D Split=FMath::Lerp(A,B,(.54f-TA)/(TB-TA));
                Surface.Tri(Center,A,Split,Mid,Shade(A),Mid);
                Surface.Tri(Center,Split,B,Mid,Mid,Shade(B));
            }
            else Surface.Tri(Center,A,B,Mid,Shade(A),Shade(B));
        }
        Rim.Border(Surface,Lip,SRGB(0x8cfaf2,.78f),SRGB(0x84ebe2,.47f));
        Lip.Border(Surface,Liner,SRGB(0x03121c,.79f),SRGB(0x061920,.56f));
        Liner.Border(Surface,Glass,SRGB(0x7cf3e8,.3f),SRGB(0x7cf3e8,.16f));
        Glass.Border(Surface,Contour(FMath::Min(18.f,.48f*H/S)),SRGB(0x208581,.32f),SRGB(0x0e6466,0));
        Surface.Paint(Canvas);
    }
}
