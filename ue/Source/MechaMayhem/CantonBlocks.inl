// Per-building load paths for the grouped facade meshes. All distances are cm.
struct FCantonBlocks
{
    static constexpr double Lift=360.;
    struct FBuilding
    {
        FString Key;
        TArray<FVector> P;
        TWeakObjectPtr<UProceduralMeshComponent> Collider,Shell;
        TWeakObjectPtr<AStaticMeshActor> Single;
        TWeakObjectPtr<UMaterialInterface> Finish;
        double Cap[4]{},Next[4]{};
        double Base=0.,Timer=0.,LastDebris=-1.,Load=0.;
        int32 Fallen=0,Primary=-1;
        FVector Normal,Velocity;
        FVector Foot(double U,double V) const {return P[0]+(P[1]-P[0])*U+(P[3]-P[0])*V;}
        double Coord(FVector At,int J) const
        {
            const FVector Axis=P[J]-P[0];
            return (At-P[0]).Dot(Axis)/Axis.SizeSquared();
        }
        int Zone(FVector At) const {return int(Coord(At,1)>.5)+2*int(Coord(At,3)>.5);}
        bool IsMoving() const
        {
            for(int K=0;K<4;++K)if(Cap[K]>Next[K]+.1)return true;
            return false;
        }
        TArray<FVector> Cell(int K,double Low,double High,double Margin=0.) const
        {
            const double X=(K&1)*.5,Y=(K>>1)*.5;
            TArray<FVector> Vert;
            for(double Z:{Low,High})for(int J:{0,1,3,2})
            {
                FVector V=Foot(X+((J&1)?.5-Margin:Margin),Y+((J&2)?.5-Margin:Margin));
                V.Z=Z;
                Vert.Add(V);
            }
            return Vert;
        }
    };
    struct FPanel {int32 Building=-1;TArray<FVector> P;};
    struct FSource
    {
        bool Wall=false;
        TWeakObjectPtr<AStaticMeshActor> Original;
        TWeakObjectPtr<UProceduralMeshComponent> Visible;
        TArray<FPanel> Items;
        TSet<int32> Owners;
    };
    ACantonPlaza& Plaza;
    TArray<FBuilding> Buildings;
    TMap<FName,int32> ByName;
    TArray<FSource> Groups;
    TWeakObjectPtr<UMaterialInterface> Concrete;
    CantonFracture::FPlateCounts Plates;
    TOptional<FVector> FirstImpact;
    explicit FCantonBlocks(ACantonPlaza& Owner):Plaza(Owner){}

    static void Box(FBatch& Out,const TArray<FVector>& V)
    {
        const FVector C=(V[0]+V[6])*.5;
        auto Quad=[&](int A,int B,int D,int E)
        {
            const FVector N=(V[A]+V[D])*.5-C;
            Out.Face(V[A],V[B],V[D],N);
            Out.Face(V[A],V[D],V[E],N);
        };
        Quad(0,1,2,3);Quad(4,5,6,7);
        for(int K=0;K<4;++K)Quad(K,(K+1)%4,4+(K+1)%4,4+K);
    }

    UProceduralMeshComponent* CreateSkin()
    {
        auto* Skin=NewObject<UProceduralMeshComponent>(&Plaza);
        Skin->SetCanEverAffectNavigation(false);
        Skin->SetGenerateOverlapEvents(false);
        Skin->SetCollisionEnabled(ECollisionEnabled::NoCollision);
        Skin->RegisterComponent();
        return Skin;
    }

    // Query triangles and Chaos convexes are generated from exactly the same
    // four caps. Never leave the initial roof blocking a shot above the rubble.
    void ContactShape(FBuilding& B)
    {
        auto* SolidBlock=B.Collider.Get();
        TArray<TArray<FVector>> Shapes;
        FBatch Surface;
        for(int I=0;I<(B.Fallen?4:1);++I)
        {
            TArray<FVector> Poly=B.Fallen?B.Cell(I,B.P[0].Z,B.Cap[I]):B.P;
            for(FVector& V:Poly)V-=SolidBlock->GetComponentLocation();
            Box(Surface,Poly);
            Shapes.Add(MoveTemp(Poly));
        }
        SolidBlock->CreateMeshSection(0,Surface.Vert,Surface.Id,Surface.Normal,Surface.UV,{}, {},true);
        SolidBlock->SetCollisionConvexMeshes(Shapes);
    }

    void Add(const TCHAR* Label,const TArray<FVector>& Vertices)
    {
        auto& B=Buildings.AddDefaulted_GetRef();
        B.P=Vertices;B.Key=Label;
        ByName.Add(FName(Label),Buildings.Num()-1);
        B.Base=FMath::Max(B.P[0].Z+100.,500.);
        for(int I=0;I<4;++I)B.Next[I]=B.Cap[I]=B.P[4].Z;
        auto* Part=NewObject<UProceduralMeshComponent>(&Plaza);
        Part->bUseComplexAsSimpleCollision=false;
        Part->SetVisibility(false);
        Part->SetCastShadow(false);
        Part->SetCanEverAffectNavigation(false);
        Part->SetGenerateOverlapEvents(false);
        Part->SetCollisionEnabled(ECollisionEnabled::QueryAndPhysics);
        Part->SetCollisionObjectType(ECC_WorldStatic);
        Part->SetCollisionResponseToAllChannels(ECR_Ignore);
        Part->SetCollisionResponseToChannel(ECC_PhysicsBody,ECR_Block);
        Part->SetCollisionResponseToChannel(ECC_Visibility,ECR_Block);
        Part->ComponentTags.Add(TEXT("CantonBuilding"));
        Part->ComponentTags.Add(FName(Label));
        Part->SetWorldLocation(FBox(Vertices).GetCenter());
        B.Collider=Part;
        ContactShape(B);
        Part->RegisterComponent();
    }

    bool Init(const TMap<int32,AStaticMeshActor*>& Actors,UMaterialInterface* Slab)
    {
        Concrete=Slab;
        TArray<uint8> Data;
        if(!FFileHelper::LoadFileToArray(Data,*(FPaths::ProjectContentDir()/TEXT("Fabrication/BlockFaces.bin"))))return false;
        FMemoryReader R(Data);
        int32 Version,Count,NumGroups;
        R<<Version<<Count<<NumGroups;
        if(Version!=1||Count!=Buildings.Num()||NumGroups<1||NumGroups>162)return false;
        for(int G=0;G<NumGroups;G++)
        {
            int32 Id,Wall,Num;
            R<<Id<<Wall<<Num;
            if(!Actors.Contains(Id)||Num<1||Num>4096||R.TotalSize()-R.Tell()<100LL*Num)return false;
            FSource& Source=Groups.AddDefaulted_GetRef();
            Source.Original=Actors[Id]; Source.Wall=Wall!=0;
            for(int I=0;I<Num;I++)
            {
                FPanel& Panel=Source.Items.AddDefaulted_GetRef();
                R<<Panel.Building;
                if(Panel.Building!=-1&&!Buildings.IsValidIndex(Panel.Building))return false;
                for(int J=0;J<8;J++)
                {
                    FVector3f P;
                    R.Serialize(&P,12);
                    Panel.P.Emplace(P);
                }
                if(Panel.Building<0)continue;
                Source.Owners.Add(Panel.Building);
                if(Wall)
                {
                    FBuilding& B=Buildings[Panel.Building];
                    if(!B.P[0].Equals(Panel.P[0],.2))return false;
                    B.Finish=Source.Original->GetStaticMeshComponent()->GetMaterial(0);
                }
            }
        }
        if(!R.AtEnd())return false;
        // Quarter homes are separate placed actors. Match the actual mesh and
        // location, never traversal order or the editor-only actor label.
        for(TActorIterator<AStaticMeshActor> A(Plaza.GetWorld());A;++A)
        {
            if(A->Tags.Num()<2||!A->Tags[1].ToString().StartsWith(TEXT("SM_PR_Quarter")))continue;
            const FString Prefix=A->Tags[1].ToString()+TEXT("/");
            for(auto& B:Buildings)
            {
                if(!B.Key.StartsWith(Prefix))continue;
                const FVector Center=B.Foot(.5,.5);
                if(FVector::Dist2D(A->GetStaticMeshComponent()->Bounds.Origin,Center)>750.)continue;
                if(B.Single.IsValid())return false;
                B.Single=*A;
                B.Finish=A->GetStaticMeshComponent()->GetMaterial(0);
            }
        }
        for(auto& B:Buildings)
            if(!B.Finish.IsValid()){UE_LOG(LogTemp,Error,TEXT("Building source missing %s"),*B.Key);return false;}
        for(auto& Source:Groups)Source.Original->SetActorEnableCollision(false);
        for(auto& B:Buildings)if(B.Single.IsValid())B.Single->SetActorEnableCollision(false);
        UE_LOG(LogTemp,Display,TEXT("Canton near-bank building hulls=%d facadeGroups=%d"),Count,NumGroups);
        return true;
    }
    void Detach(int32 Index)
    {
        auto& B=Buildings[Index];
        if(B.Single.IsValid())B.Single->SetActorHiddenInGame(true);
        for(auto& Source:Groups)
        {
            if(!Source.Owners.Contains(Index))continue;
            if(!Source.Visible.IsValid())Source.Visible=CreateSkin();
            FBatch Keep;
            for(const FPanel& Panel:Source.Items)
            {
                if(Panel.Building>=0&&Buildings[Panel.Building].Fallen)continue;
                Box(Keep,Panel.P);
            }
            auto* Original=Source.Original.Get();
            Keep.Set(Source.Visible.Get(),0,Original->GetStaticMeshComponent()->GetMaterial(0),false);
            Original->SetActorHiddenInGame(true);
        }
        B.Shell=CreateSkin();
    }

    void Render(FBuilding& B)
    {
        FBatch Glazing,Fracture;
        for(int I=0;I<4;I++)
        {
            const double Top=B.Cap[I];
            Box(Glazing,B.Cell(I,B.P[0].Z,Top-28));
            Box(Fracture,B.Cell(I,Top-28,Top));
            if(Top>=B.P[4].Z-.2)continue;
            const double U=(I&1)*.5,V=(I>>1)*.5;
            // Two slipped slab edges and columns protruding from the scar.
            auto Part=[&](double X,double Y,double Width,double Depth,double Base,double Height,double Tilt)
            {
                TArray<FVector> P;
                for(double H:{0.,Height})for(int J:{0,1,3,2})
                {
                    FVector Pos=B.Foot(U+X+(J&1?Width:0.),V+Y+(J&2?Depth:0.));
                    Pos.Z=Top+Base+H+(J&1?Tilt:0.);
                    P.Add(Pos);
                }
                Box(Fracture,P);
            };
            Part(.04,.06,.23,.34,0,40,78);
            Part(.28,.14,.19,.32,58,32,-64);
            for(int J=0;J<5;J++)Part((J&1)?.045:.442,.035+.1*J,.011,.011,0,95.+(J*79+I*53)%145,0);
        }
        Glazing.Set(B.Shell.Get(),0,B.Finish.Get(),false);
        Fracture.Set(B.Shell.Get(),1,Concrete.Get(),false);
        ContactShape(B);
    }

    // Only apply the impulse once. Reconfiguring bodies is deferred to the
    // game tick so all contacts of the same physics step see the same roof.
    bool Strike(int32 Index,FVector At,FVector Normal,FVector Speed,double Impulse,int Band,const TCHAR* From,int Depth)
    {
        auto& B=Buildings[Index];
        const int Z=B.Zone(At);
        const double New=FMath::Max(B.Base,B.Next[Z]-Lift*Depth);
        if(New>=B.Next[Z]-.1)return false;
        B.Next[Z]=New;
        B.Normal=Normal; B.Velocity=Speed; B.Load=Impulse; B.Primary=Z;
        UE_LOG(LogTemp,Display,TEXT("Block load id=%s source=%s band=%d zone=%d impulse=%.1f z=%.2f target=%.2f t=%.3f"),*B.Key,From,Band,Z,Impulse,At.Z,New,Plaza.TowerDrop);
        return true;
    }
    void Hit(UPrimitiveComponent* Other,FVector At,FVector Normal,FVector Speed,double Impulse,int Band)
    {
        const int32* Id=ByName.Find(Other->ComponentTags[1]);
        if(!Id)return;
        FBuilding& B=Buildings[*Id];
        const bool Debris=Band<0;
        if(Debris&&Plaza.TowerDrop-B.LastDebris<.32)return;
        // Small shards may scrape the facade but do not crush a storey.
        if(Impulse<1.6e7)return;
        if(!Debris&&!FirstImpact.IsSet())FirstImpact=At;
        const int Depth=FMath::Clamp(FMath::RoundToInt(FMath::Sqrt(Impulse/1.15e8)),1,Debris?3:9);
        if(Strike(*Id,At,Normal,Speed,Impulse,Band,Debris?TEXT("debris"):TEXT("storey"),Depth))
            B.LastDebris=Plaza.TowerDrop;
    }

    int Blast(FVector At,double Radius)
    {
        int N=0;
        for(int Id=0;Id<Buildings.Num();Id++)
        {
            auto& B=Buildings[Id];
            if(B.Collider->Bounds.GetBox().ComputeSquaredDistanceToPoint(At)>Radius*Radius)continue;
            const double U=B.Coord(At,1),V=B.Coord(At,3);
            double Best=Radius;
            FVector Near=At;
            for(int I=0;I<4;I++)
            {
                const double X=(I&1)*.5,Y=(I>>1)*.5;
                FVector P=B.Foot(FMath::Clamp(U,X+.0001,X+.4999),FMath::Clamp(V,Y+.0001,Y+.4999));
                P.Z=FMath::Clamp(At.Z,B.P[0].Z,B.Cap[I]);
                const double D=FVector::Dist(P,At);
                if(D<Best){Best=D;Near=P;}
            }
            if(Best>=Radius)continue;
            const double Pen=Radius-Best;
            const FVector Axis=(At-Near).GetSafeNormal(.001,FVector::UpVector);
            if(Strike(Id,Near,Axis,-Axis*1900.,Pen*1.e6,-1,TEXT("weapon"),FMath::Clamp(FMath::RoundToInt(Pen/440.),1,6)))N++;
        }
        return N;
    }

    void Shed(FBuilding& B,int I)
    {
        const FVector Along=(B.P[1]-B.P[0]).GetSafeNormal();
        const FVector Across=(B.P[3]-B.P[0]).GetSafeNormal();
        const FVector Dir=(Along*((I&1)?1.:-1.)+Across*((I&2)?1.:-1.)).GetSafeNormal();
        FVector At=B.Foot((I&1)?.913:.087,(I&2)?.913:.087);
        At.Z=B.Cap[I]+140;
        if((B.Fallen%3)==1)
            UCantonCollapseFX::Impact(Plaza,At,Dir,B.Velocity*.35,B.Load*.14,ECantonImpact::Glass);
        // Every displaced bay releases both slabs. Only the concurrent
        // close-range rigid bodies consume Chaos slots.
        const FQuat Orientation=FRotationMatrix::MakeFromXY(Along,Across).ToQuat();
        for(int J=0;J<2;++J)
        {
            const double W=FMath::Min(335.,.103*FVector::Dist(B.P[0],B.P[1]));
            const double L=FMath::Min(244.,.085*FVector::Dist(B.P[0],B.P[3]));
            const FVector Origin=At+Along*((J?1.:-1.)*(W+8.))+FVector(0,0,90.*J);
            const FVector Slide=B.Velocity-B.Normal*B.Velocity.Dot(B.Normal);
            const FVector Velocity=Dir*(425.+(Plates.Requested*23)%264)+FVector(0,0,150.+120.*J)+Slide.GetClampedToMaxSize2D(140.)*FVector(1,1,0);
            const FVector Spin=FVector::CrossProduct(Dir,FVector::UpVector)*(J?1.27:.81);
            Plates=UCantonBreakField::ReleasePlate(Plaza,FTransform(Orientation,Origin),FVector(2.*W,2.*L,54.),Velocity,Spin);
        }
    }
    void Step(double Dt)
    {
        for(int Id=0;Id<Buildings.Num();++Id)
        {
            auto& B=Buildings[Id];
            if(!B.IsMoving())continue;
            B.Timer-=Dt;
            if(B.Timer>0)continue;
            B.Timer=.118;
            int Dropped=0,Spread=0;
            for(int I=0;I<4;I++)
            {
                const double Adj=FMath::Min(B.Cap[I^1],B.Cap[I^2]);
                B.Next[I]=FMath::Min(B.Next[I],Adj+2*Lift);
            }
            for(int I=0;I<4;I++)
            {
                if(B.Cap[I]<=B.Next[I]+.1)continue;
                B.Cap[I]=FMath::Max(B.Next[I],B.Cap[I]-Lift);
                if(++B.Fallen==1)Detach(Id);
                ++Dropped;
                if(B.Primary!=I)++Spread;
                Shed(B,I);
            }
            // Carry the last displaced load into the next step as well.
            for(int I=0;I<4;I++)
                B.Next[I]=FMath::Min(B.Next[I],FMath::Min(B.Cap[I^1],B.Cap[I^2])+2*Lift);
            Render(B);
            UE_LOG(LogTemp,Display,TEXT("Block floor id=%s drop=%d spread=%d floors=%d top=%.1f caps=%.1f,%.1f,%.1f,%.1f plates=%d moving=%d t=%.3f physical=%d proxy=%d live=%d retired=%d reused=%d slots=%d"),
                *B.Key,Dropped,Spread,B.Fallen,B.P[4].Z,B.Cap[0],B.Cap[1],B.Cap[2],B.Cap[3],Plates.Requested,B.IsMoving(),Plaza.TowerDrop,
                Plates.Physical,Plates.Proxy,Plates.Active,Plates.Retired,Plates.Reused,Plates.Slots);
        }
    }
};

#include "BlockChart.h"
void VisitCantonBlocks(const FCantonBlocks& Blocks,FVisitCantonZone Visit)
{
    for(const auto& B:Blocks.Buildings)
    {
        if(!B.Fallen)continue;
        for(int32 I=0;I<4;++I)
        {
            const double Loss=B.P[4].Z-B.Cap[I];
            if(Loss<=0.)continue;
            const double U=(I&1)*.5,V=(I>>1)*.5;
            Visit(FVector2D(B.Foot(U,V)),FVector2D(B.Foot(U+.5,V)),FVector2D(B.Foot(U+.5,V+.5)),FVector2D(B.Foot(U,V+.5)),
                FMath::Clamp(Loss/FMath::Max(1.,B.P[4].Z-B.Base),0.,1.));
        }
    }
}
