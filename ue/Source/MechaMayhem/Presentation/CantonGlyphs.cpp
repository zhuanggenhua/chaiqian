#include "CantonGlyphs.h"
#include "CanvasItem.h"
#include "Engine/Font.h"

void CantonHUDArt::Caption(UCanvas* Canvas,const FString& Text,float X,float Y,float H,FLinearColor Color,float Align)
{
    // Ask Slate to rasterize the glyphs at the display size. Scaling the
    // engine's small cached glyphs up made the help page visibly soft.
    struct FCaptionItem final : FCanvasTextItem
    {
        using FCanvasTextItem::FCanvasTextItem;
        using FCanvasTextItem::GetTextSize;
    };
    FSlateFontInfo Face=UEngine::GetLargeFont()->GetLegacySlateFontInfo();
    Face.Size=FMath::Max(8,FMath::RoundToInt(H*.68f));
    FCaptionItem Item(FVector2D::ZeroVector,FText::FromString(Text),Face,Color);
    const FVector2D Size=Item.GetTextSize(1.f);
    if(Size.Y<=0)return;
    const double Scale=H/Size.Y;
    Item.Scale=FVector2D(Scale,Scale);
    Canvas->DrawItem(Item,FMath::RoundToFloat(float(X-Size.X*Scale*Align)),FMath::RoundToFloat(Y));
}

void CantonHUDArt::Module(AHUD& HUD,int Id,float X,float Y,float Size,FLinearColor Tint)
{
    const float S=Size/40.f;
    auto Stroke=[&](float X0,float Y0,float X1,float Y1,float Width=2.f)
    {
        HUD.DrawLine(X+X0*S,Y+Y0*S,X+X1*S,Y+Y1*S,Tint,FMath::Max(1.f,Width*S));
    };
    auto Frame=[&](float U,float V,float W,float H)
    {
        Stroke(U,V,U+W,V);Stroke(U+W,V,U+W,V+H);
        Stroke(U+W,V+H,U,V+H);Stroke(U,V+H,U,V);
    };
    switch(Id)
    {
    case 7: // Beam rifle and guide beam
        Frame(4,15,17,9);Stroke(6,24,4,32,4);Stroke(13,24,13,28);
        Stroke(21,17,31,17,3);Stroke(21,22,28,22);Stroke(32,19,39,19);
        Stroke(35,13,35,16);Stroke(35,23,35,26);break;
    case 8: case 12: // Shoulder pods / paired hand launchers
        Frame(4,9,32,22);
        for(int I=0;I<3;++I)for(int J=0;J<2;++J)
            Frame(8+I*9,13+J*9,5,5);
        if(Id==8){Stroke(12,31,10,37,4);Stroke(23,31,23,35);}
        else {Stroke(8,5,32,5,3);Stroke(8,35,32,35,3);}
        break;
    case 9:
        Frame(3,12,6,17);Stroke(10,9,38,20);Stroke(38,20,10,32);
        Stroke(10,9,10,32);Stroke(11,12,18,29);Stroke(18,13,23,27);Stroke(25,16,28,24);break;
    case 10:
        Stroke(20,3,34,8);Stroke(34,8,32,26);Stroke(32,26,20,37);
        Stroke(20,37,8,26);Stroke(8,26,6,8);Stroke(6,8,20,3);
        Stroke(20,8,20,31,3);Stroke(11,13,29,13);break;
    case 11: case 13:
        Frame(3,14,14,12);Stroke(6,10,16,10,3);
        Stroke(17,18,36,18,Id==11?5:2);Stroke(17,22,36,22);
        if(Id==11){Stroke(33,15,33,24,4);Stroke(7,29,14,29,3);}
        else for(int I=0;I<4;++I)Stroke(18+I*4,14,20+I*4,16);
        break;
    case 14:
        Stroke(6,10,30,28);Stroke(6,10,6,20);Stroke(6,20,13,27);
        Stroke(13,27,30,28);Stroke(17,28,15,34);Stroke(8,35,25,35,3);
        Stroke(17,18,24,10);Stroke(27,8,31,10);Stroke(31,10,33,14);
        Stroke(28,3,35,6);Stroke(35,6,38,13);break;
    case 15:
        Frame(3,13,34,17);Frame(7,17,9,9);Frame(24,17,9,9);
        Stroke(15,12,15,9);Stroke(15,9,25,9);Stroke(25,9,25,12);break;
    case 16: case 17: case 18:
        for(float Dir:{-1.f,1.f})
        {
            const float Edge=20+Dir*(17-(Id-16)*3);
            Stroke(20+Dir*3,6,Edge,10);Stroke(Edge,10,Edge-Dir*2,26);
            Stroke(Edge-Dir*2,26,20+Dir*4,34);Stroke(20+Dir*4,34,20,34);
            for(int J=0;J<19-Id;++J)Stroke(Edge-Dir*3,13+J*4,Edge-Dir*6,14+J*4);
        }
        Frame(16,13,8,11);Stroke(20,15,20,22,3);break;
    case 19: case 20:
        for(float Dir:{-1.f,1.f})
        {
            const float Axis=20+8*Dir;
            Frame(Axis-4,6,8,11);Stroke(Axis,18,Axis+Dir*2,29,Id==19?7:4);
            Stroke(Axis,30,Axis+Dir*7,34,4);Stroke(Axis-Dir*3,35,Axis+Dir*8,35);
            if(Id==20)Stroke(Axis+Dir*7,15,Axis+Dir*8,25,3);
        }
        break;
    default:break;
    }
}
