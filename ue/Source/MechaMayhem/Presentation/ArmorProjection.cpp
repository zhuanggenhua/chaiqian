#include "../CantonBattle.h"
#include "Chaos/TriangleMeshImplicitObject.h"
#include "Components/StaticMeshComponent.h"
#include "Engine/Texture2D.h"
#include "PhysicsEngine/BodySetup.h"
#include "ProceduralMeshComponent.h"

namespace CantonProjection
{
    // Each section has a separate alpha mask so current HP can tint it
    // without repeating the geometry work. Rows: rival, equipped, spent.
    constexpr int Width=216,Height=224,Stride=Width*2;
    constexpr int PixelCount=Stride*Height;
    static const FName Sections[]={NAME_None,"Body","Head","Cannon","ArmL","ArmR","LegL","LegR","FootL","FootR"};
    static int SectionIndex(FName Joint)
    {
        const FName Section=FCombatFrame::Section(Joint);
        for(int I=1;I<UE_ARRAY_COUNT(Sections);++I)if(Sections[I]==Section)return I;
        return 0;
    }

    struct FSample
    {
        float Depth=-FLT_MAX;
        uint8 Part=0,Alpha=0;
        void Hit(float Z,uint8 Section,uint8 Opacity)
        {
            if(Z>Depth){Depth=Z;Part=Section;Alpha=Opacity;}
        }
    };
    struct FDiagram
    {
        TArray<FSample> Surface;
        int32 Triangles=0;
        FDiagram(){Surface.SetNum(PixelCount);}
        static FVector3f Project(FVector Local)
        {
            // +Y is the machine's right. Standing in front reverses it.
            constexpr double Scale=Height*.904/7500.;
            return FVector3f(Width*.5-Local.Y*Scale,Height*.952-Local.Z*Scale,Local.X);
        }
        void Face(uint8 Id,FVector3f A,FVector3f B,FVector3f C)
        {
            ++Triangles;
            const auto U=B-A,V=C-A;
            const float Area=U.X*V.Y-U.Y*V.X;
            if(FMath::Abs(Area)<.01f)return;
            const int32 L=FMath::Max(2,FMath::CeilToInt(FMath::Min3(A.X,B.X,C.X)));
            const int32 R=FMath::Min(Width-3,FMath::FloorToInt(FMath::Max3(A.X,B.X,C.X)));
            const int32 T=FMath::Max(2,FMath::CeilToInt(FMath::Min3(A.Y,B.Y,C.Y)));
            const int32 D=FMath::Min(Height-3,FMath::FloorToInt(FMath::Max3(A.Y,B.Y,C.Y)));
            const float Slope=FMath::Abs((U.Z*V.Y-V.Z*U.Y)/Area)+FMath::Abs((V.Z*U.X-U.Z*V.X)/Area);
            const uint8 Tone=Slope<18.f?88:Slope<54.f?49:26;
            const float Inv=1.f/Area;
            for(int Y=T;Y<=D;++Y)for(int X=L;X<=R;++X)
            {
                const float I=((X-A.X)*V.Y-(Y-A.Y)*V.X)*Inv;
                const float J=((Y-A.Y)*U.X-(X-A.X)*U.Y)*Inv;
                if(I<0||J<0||I+J>1)continue;
                const float Depth=A.Z+I*U.Z+J*V.Z;
                Surface[Y*Stride+X].Hit(Depth,Id,Tone);
                Surface[Y*Stride+Stride-1-X].Hit(-Depth,Id,Tone);
            }
        }
        // The rigid sections already use their own render mesh for complex
        // collision. Read that cooked geometry, never a renderer GPU buffer.
        void Body(const FCombatFrame& Frame,const FTransform& Origin)
        {
            for(const auto& Pair:Frame.Parts)
            {
                auto* Mesh=Pair.Value.Mesh.Get();
                if(!Mesh||Mesh->bHiddenInGame)continue;
                auto* Setup=Mesh->GetBodySetup();
                if(!Setup)continue;
                const auto Transform=Mesh->GetComponentTransform().GetRelativeTransform(Origin);
                const uint8 Id=SectionIndex(Pair.Key);
                for(const auto& Hull:Setup->TriMeshGeometries)
                {
                    if(!Hull)continue;
                    const auto& Points=Hull->Particles();
                    const auto& Tris=Hull->Elements();
                    auto ProjectVertex=[&](int32 Index)
                    {
                        return Project(Transform.TransformPosition(FVector(Points.GetX(Index))));
                    };
                    auto Scan=[&](const auto& Indices)
                    {
                        for(const auto& I:Indices)Face(Id,ProjectVertex(I[0]),ProjectVertex(I[1]),ProjectVertex(I[2]));
                    };
                    if(Tris.RequiresLargeIndices())Scan(Tris.GetLargeIndexBuffer());
                    else Scan(Tris.GetSmallIndexBuffer());
                }
            }
        }
        void Fitting(UProceduralMeshComponent* Mesh,FName Joint,const FTransform& Origin)
        {
            if(!Mesh||!Mesh->IsVisible()||Mesh->bHiddenInGame)return;
            const auto Transform=Mesh->GetComponentTransform().GetRelativeTransform(Origin);
            const uint8 Id=SectionIndex(Joint);
            for(int32 I=0;I<Mesh->GetNumSections();++I)
            {
                const auto* Section=Mesh->GetProcMeshSection(I);
                if(!Section||!Section->bSectionVisible)continue;
                const auto& Indices=Section->ProcIndexBuffer;
                auto Point=[&](int32 N)
                {
                    return Project(Transform.TransformPosition(Section->ProcVertexBuffer[Indices[N]].Position));
                };
                for(int32 N=0;N+2<Indices.Num();N+=3)Face(Id,Point(N),Point(N+1),Point(N+2));
            }
        }
        int Write(TArray<TArray<FColor>>& Layers,int Row)const
        {
            int32 Pixels=0;
            for(int32 I=0;I<Surface.Num();++I)
            {
                const FSample& Sample=Surface[I];
                if(!Sample.Part)continue;
                uint8 Alpha=Sample.Alpha;
                for(int32 Step:{-1,1,-Stride,Stride})
                {
                    const auto& Next=Surface[I+Step];
                    if(Next.Part&&Next.Part!=Sample.Part){Alpha=0;break;}
                    if(!Next.Part||Surface[I+2*Step].Part!=Sample.Part)Alpha=255;
                    else if(FMath::Abs(Next.Depth-Sample.Depth)>195.f)Alpha=FMath::Max<uint8>(Alpha,140);
                }
                Layers[Sample.Part][Row*PixelCount+I].A=Alpha;
                ++Pixels;
            }
            return Pixels;
        }
    };

    void Make(TMap<FName,TObjectPtr<UTexture2D>>& Masks,const FCombatFrame& Frame,const FCombatFrame& Rival,
        const TArray<TObjectPtr<UProceduralMeshComponent>>& Fittings,UProceduralMeshComponent* Hinge)
    {
        const double Start=FPlatformTime::Seconds();
        TArray<TArray<FColor>> Layers;
        Layers.SetNum(UE_ARRAY_COUNT(Sections));
        for(int32 I=1;I<Layers.Num();++I)Layers[I].Init(FColor(255,255,255,0),PixelCount*3);
        auto Rest=[](const FCombatFrame& F)
        {
            return FTransform(FRotator(0,F.Yaw,0),F.Base,FVector(F.Scale));
        };
        FDiagram Enemy,Self;
        Enemy.Body(Rival,Rest(Rival));
        const FTransform Origin=Rest(Frame);
        Self.Body(Frame,Origin);
        if(!Self.Triangles||!Enemy.Triangles)
        {
            UE_LOG(LogTemp,Error,TEXT("Missing cooked armor triangles self=%d rival=%d"),Self.Triangles,Enemy.Triangles);
            Masks.Empty();
            return;
        }
        const int32 EnemyPixels=Enemy.Write(Layers,0);
        for(int32 I=2;I<Fittings.Num();++I)
        {
            auto* Mesh=Fittings[I].Get();
            if(Mesh&&!Mesh->ComponentTags.IsEmpty())Self.Fitting(Mesh,Mesh->ComponentTags[0],Origin);
        }
        const int32 SpentPixels=Self.Write(Layers,2);
        Self.Fitting(Fittings[0].Get(),TEXT("ForeL"),Origin);
        Self.Fitting(Fittings[1].Get(),TEXT("ForeL"),Origin);
        Self.Fitting(Hinge,TEXT("ForeL"),Origin);
        const int32 ActivePixels=Self.Write(Layers,1);
        TMap<FName,TObjectPtr<UTexture2D>> Built;
        for(int32 I=1;I<Layers.Num();++I)
        {
            const TConstArrayView64<uint8> Bytes(reinterpret_cast<const uint8*>(Layers[I].GetData()),Layers[I].Num()*sizeof(FColor));
            auto* Texture=UTexture2D::CreateTransient(Stride,Height*3,PF_B8G8R8A8,NAME_None,Bytes);
            if(!Texture){UE_LOG(LogTemp,Error,TEXT("Failed to allocate armor diagram"));Masks.Empty();return;}
            Texture->Filter=TF_Bilinear;
            Texture->AddressX=TA_Clamp;
            Texture->AddressY=TA_Clamp;
            Texture->UpdateResource();
            Built.Add(Sections[I],Texture);
        }
        Masks=MoveTemp(Built);
        UE_LOG(LogTemp,Display,TEXT("Armor projection parts=%d triangles=%d/%d pixels=%d/%d/%d build=%.2fms"),
            Masks.Num(),Self.Triangles,Enemy.Triangles,ActivePixels,SpentPixels,EnemyPixels,(FPlatformTime::Seconds()-Start)*1000.);
    }
}
