// World-locked Voronoi joints. Only expose the difference between the
// previous excavation and this strike, even when several excavation
// brushes overlap in a single shot. All distances below are centimetres.
void UCantonBreakField::EjectPaving(AActor& Owner,FVector At,double Radius,FVector Incoming,int Seed,
        TConstArrayView<FVector4> OldCuts,TConstArrayView<FVector4> NewCuts,
        TConstArrayView<FVector4> OldMounds)
{
    auto* City=CastChecked<ACantonPlaza>(&Owner);
    FBox Region(ForceInit);
    for(const auto& Cut:NewCuts)
    {
        const FVector Center(Cut);
        if(FMath::Abs(Center.Z-City->GradeBefore(Center,OldMounds))>Cut.W+300.)continue;
        Region+=Center-FVector(Cut.W);
        Region+=Center+FVector(Cut.W);
    }
    if(!Region.IsValid)return;
    using FRing=FCantonRubble::FRing;
    using FSectionArea=FCantonRubble::FSectionArea;
    constexpr double Pitch=176.;
    // Jitter stays within 0.37 of a grid cell. Any point is closer than
    // sqrt(2)*.87 pitches to its own cell's seed. A Voronoi neighbour
    // therefore cannot be further than twice this covering radius.
    constexpr double Reach=1.24*Pitch;
    constexpr int Halo=3;
    const FBox Window=Region.ExpandBy(2.*Reach+Pitch);
    auto Candidates=[&](TConstArrayView<FVector4> History)
    {
        TArray<FVector4> Local;
        for(const auto& V:History)
            if(V.X+V.W>=Window.Min.X&&V.X-V.W<=Window.Max.X&&
               V.Y+V.W>=Window.Min.Y&&V.Y-V.W<=Window.Max.Y)Local.Add(V);
        return Local;
    };
    const auto NearbyCuts=Candidates(OldCuts),NearbyMounds=Candidates(OldMounds);
    const int X0=FMath::FloorToInt((Region.Min.X-Reach)/Pitch)-Halo;
    const int Y0=FMath::FloorToInt((Region.Min.Y-Reach)/Pitch)-Halo;
    const int NX=FMath::CeilToInt((Region.Max.X+Reach)/Pitch)-X0+Halo+1;
    const int NY=FMath::CeilToInt((Region.Max.Y+Reach)/Pitch)-Y0+Halo+1;
    TArray<FVector> Sites;
    Sites.Reserve(NX*NY);
    for(int Y=Y0;Y<Y0+NY;++Y)for(int X=X0;X<X0+NX;++X)
    {
        FRandomStream Joint(int32(GetTypeHash(FIntPoint(X,Y))));
        Sites.Emplace((X+.5+Joint.FRandRange(-.37f,.37f))*Pitch,
                      (Y+.5+Joint.FRandRange(-.37f,.37f))*Pitch,0.);
    }
    auto Meets=[&](const FVector& Site,const FVector4& Cut)
    {
        return FVector::DistSquared2D(Site,FVector(Cut))<FMath::Square(Cut.W+Reach);
    };
    // An inscribed contour approximates each plane/sphere intersection.
    // Use the same chord positions when the cut becomes history. At 22 m
    // radius the maximum sagitta of a 48-sided contour is under 5 cm.
    constexpr int Arcs=48;
    FVector Normals[Arcs];
    for(int I=0;I<Arcs;++I)
    {
        const double Angle=2.*UE_PI*I/Arcs;
        Normals[I]=FVector(FMath::Cos(Angle),FMath::Sin(Angle),0.);
    }
    const double Inset=FMath::Cos(UE_PI/Arcs);
    FRandomStream Noise(Seed);
    const FVector Downrange=Incoming.GetSafeNormal().GetSafeNormal2D()*Incoming.GetSafeNormal().Size2D();
    auto* Batch=Prepare(Owner)->Rubble.Get();
    FCantonRubble::FShapeCounts Shapes;
    int32 Pieces=0;
    double Removed=0.,SolidArea=0.;
    struct FSpray {FVector Site=FVector::ZeroVector,Flow=FVector::ZeroVector;double Area=0.;};
    FSpray Spray[12];
    auto Piece=[&](const FRing& Ring,const FVector& Origin,const FQuat& Q)
    {
        const FSectionArea Section(Ring);
        const double Area=Section.Area;
        if(Area<1.)return;
        const FVector Center=Origin+Q.RotateVector(Section.Center);
        FVector Surface=Center;
        Surface.Z=City->GradeBefore(Center,NearbyMounds);
        auto Inside=[&](TConstArrayView<FVector4> Cuts)
        {
            for(const auto& C:Cuts)
                if(FVector::DistSquared(Surface,FVector(C))<C.W*C.W)return true;
            return false;
        };
        // Guard steep scarps where the pre-impact grade bends significantly
        // inside one rigid tile. Never mine through the old void twice.
        if(Inside(NearbyCuts)||!Inside(NewCuts))return;
        Removed+=Area;
        const FVector Delta=Center-At;
        const double Load=FMath::Clamp(1.-Delta.Size()/(Radius*1.27),.04,1.);
        const FVector Out=Delta.GetSafeNormal2D();
        const double Energy=FMath::Sqrt(Radius*980.)*FMath::Sqrt(Load);
        const FVector Flow=(Out*(1.08-.52*Load)+Downrange*.29+FVector::UpVector*(.52+.86*Load))
                            *Energy*Noise.FRandRange(.62f,1.18f);
        const int Sector=FMath::Clamp(FMath::FloorToInt((FMath::Atan2(Delta.Y,Delta.X)+UE_PI)*(6./UE_PI)),0,11);
        auto& Jet=Spray[Sector];
        Jet.Site+=Center*Area;
        Jet.Flow+=Flow*Area;
        Jet.Area+=Area;
        if(Area<1500.)return;
        double Span2=0.;
        for(int I=0;I<Ring.Num();++I)for(int J=I+1;J<Ring.Num();++J)
            Span2=FMath::Max(Span2,(Ring[I]-Ring[J]).SizeSquared());
        const double Longest=FMath::Sqrt(Span2);
        // Keep the pressure and aggregate thresholds independent of how
        // many sides the original tile or surviving perimeter has.
        if(Area<Longest*12.||Load>Noise.FRandRange(.21f,.92f))return;
        const double Thickness=FMath::Min(Noise.FRandRange(16.f,39.f)*1.,Area/Longest);
        const FVector Spin=(FVector::CrossProduct(FVector::UpVector,Out)+Noise.VRand()*.83)
            *FMath::Clamp(Energy/Longest*.86,1.3,11.);
        Batch->Paving(Ring,Section,Origin,Q,Thickness,Flow,Spin,Q.UnrotateVector(Origin));
        Shapes.Add(Ring.Num());
        ++Pieces;
        SolidArea+=Area;
    };
    for(int Y=Halo;Y<NY-Halo;++Y)for(int X=Halo;X<NX-Halo;++X)
    {
        const FVector Site=Sites[Y*NX+X];
        bool Nearby=false;
        for(const auto& Cut:NewCuts)if(Meets(Site,Cut)){Nearby=true;break;}
        if(!Nearby)continue;
        const double Left=FMath::Max(-Reach,CantonArena::West-Site.X);
        const double Right=FMath::Min(Reach,CantonArena::East-Site.X);
        const double Front=FMath::Max(-Reach,CantonArena::North-Site.Y);
        const double Back=FMath::Min(Reach,CantonArena::South-Site.Y);
        if(Left>=Right||Front>=Back)continue;
        FRing Tile;
        Tile.Emplace(Left,Front,0.);Tile.Emplace(Right,Front,0.);
        Tile.Emplace(Right,Back,0.);Tile.Emplace(Left,Back,0.);
        for(int DY=-Halo;DY<=Halo;++DY)for(int DX=-Halo;DX<=Halo;++DX)
        {
            if(!DX&&!DY)continue;
            const FVector D=Sites[(Y+DY)*NX+X+DX]-Site;
            const double D2=D.SizeSquared();
            if(D2<4.*Reach*Reach)FCantonRubble::Slice(Tile,D,.5*D2);
        }
        FCantonRubble::CleanRing(Tile);
        if(Tile.Num()<3)continue;
        // Fit a tangent from the pre-impact perimeter. Keep the exact XY
        // footprint even on slopes when projecting onto this rigid plane.
        FVector Origin(0.);
        for(auto& P:Tile)
        {
            P+=Site;
            P.Z=City->GradeBefore(P,NearbyMounds);
            Origin+=P;
        }
        Origin/=Tile.Num();
        FVector Up(0.);
        for(int I=1;I+1<Tile.Num();++I)Up+=(Tile[I]-Tile[0]).Cross(Tile[I+1]-Tile[0]);
        if(!Up.Normalize()||Up.Z<=0.)continue;
        const FQuat Q=FQuat::FindBetweenNormals(FVector::UpVector,Up);
        double Bound2=0.;
        for(auto& P:Tile)
        {
            P-=Origin;
            P.Z=-(P.X*Up.X+P.Y*Up.Y)/Up.Z;
            P=Q.UnrotateVector(P);
            P.Z=0.;
            Bound2=FMath::Max(Bound2,P.SizeSquared());
        }
        const double Bound=FMath::Sqrt(Bound2);
        TArray<FRing,TInlineAllocator<4>> Available;
        Available.Add(MoveTemp(Tile));
        // Each clip peels disjoint convex outside polygons for the next
        // brush. Only its captured interior can become a physical plate.
        // Old cuts consume first, then each new cut consumes only once.
        auto Apply=[&](TConstArrayView<FVector4> Cuts,bool Emit)
        {
            for(const auto& Cut:Cuts)
            {
                if(Available.IsEmpty())return;
                if(!Meets(Site,Cut))continue;
                FVector C=Q.UnrotateVector(FVector(Cut)-Origin);
                const double R2=Cut.W*Cut.W-C.Z*C.Z;
                if(R2<=0.)continue;
                C.Z=0.;
                const double R=FMath::Sqrt(R2),Edge=R*Inset;
                if(C.SizeSquared()>=FMath::Square(R+Bound))continue;
                if(Edge>=Bound&&C.SizeSquared()<=FMath::Square(Edge-Bound))
                {
                    if(Emit)for(const auto& V:Available)Piece(V,Origin,Q);
                    Available.Reset();
                    return;
                }
                const int Start=FMath::RoundToInt((FMath::Atan2(-C.Y,-C.X)+2.*UE_PI)*Arcs/(2.*UE_PI));
                for(int Index=Available.Num()-1;Index>=0;--Index)
                {
                    FRing Inside=Available[Index];
                    TArray<FRing,TInlineAllocator<4>> Outside;
                    // Clip nearest chord first, alternating around it. This
                    // avoids extraneous cuts along distant arc extensions.
                    for(int K=0;K<Arcs&&Inside.Num()>=3;++K)
                    {
                        const int Shift=(K&1)?(K+1)/2:-K/2;
                        const FVector& N=Normals[(Start+Shift+Arcs)%Arcs];
                        const double D=N.Dot(C)+Edge;
                        if(D>=Bound)continue;
                        bool Crosses=false;
                        for(const auto& P:Inside)if(N.Dot(P)>D){Crosses=true;break;}
                        if(!Crosses)continue;
                        FRing Offcut;
                        FCantonRubble::Slice(Inside,N,D,&Offcut);
                        FCantonRubble::CleanRing(Offcut);
                        if(Offcut.Num()>=3)Outside.Add(MoveTemp(Offcut));
                    }
                    FCantonRubble::CleanRing(Inside);
                    if(Inside.Num()<3)continue;
                    if(Emit)Piece(Inside,Origin,Q);
                    Available.RemoveAtSwap(Index,1,EAllowShrinking::No);
                    for(auto& V:Outside)Available.Add(MoveTemp(V));
                }
            }
        };
        Apply(NearbyCuts,false);
        Apply(NewCuts,true);
    }
    if(Removed<=0.)return;
    int Jets=0;
    for(const auto& Jet:Spray)if(Jet.Area>2400.)
    {
        const FVector Wind=Jet.Flow/Jet.Area;
        UCantonCollapseFX::Impact(Owner,Jet.Site/Jet.Area,FVector::UpVector,
            FVector(Wind.X,Wind.Y,-Wind.Z),Jet.Area*.038*Wind.Size(),ECantonImpact::Ground);
        ++Jets;
    }
    City->OnPavementBreak.Broadcast(At,float(FMath::Clamp(FMath::Sqrt(Removed)/3150.,.06,1.)));
    UE_LOG(LogTemp,Display,TEXT("Canton paving newAreaM2=%.3f solidM2=%.3f finesM2=%.3f pieces=%d jets=%d prior=%d tri=%d quad=%d pent=%d hex=%d sevenPlus=%d maxSides=%d"),
        Removed*.0001,SolidArea*.0001,(Removed-SolidArea)*.0001,Pieces,Jets,OldCuts.Num(),
        Shapes.Tri,Shapes.Quad,Shapes.Pent,Shapes.Hex,Shapes.SevenPlus,Shapes.MaxSides);
}
