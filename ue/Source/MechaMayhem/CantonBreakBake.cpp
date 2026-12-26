#include "CantonBreakField.h"

#if WITH_EDITOR
#include "AssetRegistry/AssetRegistryModule.h"
#include "FractureEngineFracturing.h"
#include "GeometryCollection/GeometryCollection.h"
#include "GeometryCollection/GeometryCollectionObject.h"
#include "Materials/MaterialInterface.h"
#include "Misc/PackageName.h"
#include "UObject/Package.h"
#include "UObject/SavePackage.h"

namespace CantonFracture
{
    // A closed, clockwise prism. Service member dimensions are centimetres.
    // The eight-sided tube uses exactly the two rims in Plaza.bin.
    static TUniquePtr<FGeometryCollection> Prism(const FShape& Shape)
    {
        TArray<float> V;
        TArray<int32> T;
        const int32 N=Shape.bSteel?8:4;
        for(int32 End=0;End<2;End++)for(int32 I=0;I<N;I++)
        {
            const double Angle=I*2.*PI/N;
            const double X=Shape.bSteel?FMath::Cos(Angle):(I==1||I==2?1.:-1.);
            const double Y=Shape.bSteel?FMath::Sin(Angle):(I>=2?1.:-1.);
            V.Append({float(X*Shape.Size.X*.5),float(Y*Shape.Size.Y*.5),float((End-.5)*Shape.Size.Z)});
        }
        for(int32 I=0;I<N;I++)
        {
            const int32 J=(I+1)%N;
            T.Append({I,J,J+N,I,J+N,I+N});
        }
        for(int32 I=1;I<N-1;I++)T.Append({0,I+1,I,N,N+I,N+I+1});
        TUniquePtr<FGeometryCollection> G(FGeometryCollection::NewGeometryCollection(V,T,true));
        G->Parent[0]=INDEX_NONE;
        G->SimulationType[0]=FGeometryCollection::FST_Rigid;
        G->BoneName[0]=Shape.Name;
        return G;
    }

    static bool BuildMember(const FShape& Shape)
    {
        auto G=Prism(Shape);
        TArray<FVector> Seeds;
        if(Shape.Size.Z>Shape.Size.X)
        {
            for(int32 I=0;I<6;I++)
                Seeds.Add(Shape.Size*FVector(I%2?.16:-.19,I%3?.13:-.2,(I+.5)/6.-.5));
        }
        else
        {
            for(int32 I=0;I<3;I++)for(int32 J=0;J<2;J++)
                Seeds.Add(Shape.Size*FVector((I-1)*.33+J*.075,(J-.5)*.5+I*.018,I%2?.12:-.12));
        }
        FDataflowTransformSelection Selection;
        Selection.Initialize(1,true);
        const int32 First=FFractureEngineFracturing::VoronoiFracture(*G,Selection,Seeds,FTransform::Identity,
            731,1.f,FIslandSplitSettings(),0.f,0.f,.1f,.5f,2.f,1,10.f,false,25.f);
        if(First==INDEX_NONE||G->Children[0].Num()!=Seeds.Num()||!G->IsClustered(0))
        {
            UE_LOG(LogTemp,Error,TEXT("Canton fracture rejected %s index=%d children=%d"),Shape.Name,First,G->Children[0].Num());
            return false;
        }
        for(int32 I=0;I<G->MaterialID.Num();++I)G->MaterialID[I]=G->Internal[I]?1:0;
        G->ReindexMaterials();
        TArray<UMaterialInterface*> Materials;
        const TCHAR* Finish=!Shape.bSteel?TEXT("MI_BrokenPier"):
            Shape.Size.X==58.?TEXT("MI_BrokenDiagrid"):TEXT("MI_BrokenSteel");
        const TCHAR* Interior=Shape.bSteel?TEXT("MI_SteelCut"):TEXT("MI_Cut");
        for(const TCHAR* Mat:{Finish,Interior})
        {
            auto* M=LoadObject<UMaterialInterface>(nullptr,*(Path(Mat)+TEXT(".")+Mat));
            if(!M)return false;
            Materials.Add(M);
        }
        const FString PackageName=Path(Shape.Name);
        auto* Package=CreatePackage(*PackageName);
        Package->FullyLoad();
        auto* Asset=FindObject<UGeometryCollection>(Package,Shape.Name);
        if(!Asset)
        {
            Asset=NewObject<UGeometryCollection>(Package,FName(Shape.Name),RF_Public|RF_Standalone);
            FAssetRegistryModule::AssetCreated(Asset);
        }
        Asset->Modify();
        Asset->bMassAsDensity=false;
        Asset->bDensityFromPhysicsMaterial=false;
        Asset->Mass=Shape.MassKg;
        Asset->ResetFrom(*G,Materials,false);
        Asset->InvalidateCollection();
        Asset->UpdateGeometryDependentProperties();
        Asset->CreateSimulationData();
        Asset->RebuildRenderData();
        Asset->MarkPackageDirty();
        if(Asset->GetRootIndex()!=0)return false;
        const FString File=FPackageName::LongPackageNameToFilename(PackageName,FPackageName::GetAssetPackageExtension());
        FSavePackageArgs Args;
        Args.TopLevelFlags=RF_Public|RF_Standalone;
        if(!UPackage::SavePackage(Package,Asset,*File,Args))return false;
        UE_LOG(LogTemp,Display,TEXT("Canton fracture baked %s children=%d triangles=%d"),Shape.Name,G->Children[0].Num(),G->Indices.Num());
        return true;
    }
}
#endif

bool UCantonBreakField::BakeCollections()
{
#if WITH_EDITOR
    for(const auto& Shape:CantonFracture::Shapes)if(!CantonFracture::BuildMember(Shape))return false;
    return true;
#else
    return false;
#endif
}
