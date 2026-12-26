// Both the visible box mesh and collision queries use this same taper.
static FVector BoxPoint(const FShard& Part,FVector UnitPoint,FVector* Normal=nullptr)
{
    FVector P=UnitPoint*Part.Half;
    if(Part.Split!=INDEX_NONE)
    {
        const int J=Part.Split,K=Part.Across;
        const double Cut=(UnitPoint[J]<0.?Part.CutA:Part.CutB)*Part.Half[J];
        P[J]+=Cut*UnitPoint[K];
        if(Normal&&Part.Half[K]>0.)
        {
            (*Normal)[K]-=(*Normal)[J]*Cut/Part.Half[K];
            Normal->Normalize();
        }
    }
    return P;
}

// Exact distance from the centre to the supporting plane in WorldDir.
// A prism and an obliquely cut beam need not have symmetric extents.
static double Extent(const FShard& Part,FVector WorldDir)
{
    const FVector D=Part.Q.UnrotateVector(WorldDir);
    if(Part.Road)
    {
        const auto& V=Part.Road->Corner;
        double Reach=D.Dot(V[0]);
        for(int I=1;I<V.Num();++I)Reach=FMath::Max(Reach,D.Dot(V[I]));
        return FMath::Abs(D.Z)*Part.Half.Z+Reach;
    }
    if(Part.Split==INDEX_NONE)return D.GetAbs().Dot(Part.Half);
    const int J=Part.Split,K=Part.Across,L=3-J-K;
    const double X=D[J]*Part.Half[J],Y=D[K]*Part.Half[K];
    return FMath::Abs(D[L])*Part.Half[L]+FMath::Max(-X+FMath::Abs(Y+Part.CutA*X),
                                                     X+FMath::Abs(Y+Part.CutB*X));
}

// Nearest point in a convex prism. Clamp along the extrusion and project
// onto the polygon in its own plane; a blast inside the solid has distance 0.
static FVector ClosestLocal(const FShard& Part,FVector Local)
{
    if(!Part.Road&&Part.Split==INDEX_NONE)
        return FBox(-Part.Half,Part.Half).GetClosestPointTo(Local);
    const int J=Part.Road?0:Part.Split,K=Part.Road?1:Part.Across,L=3-J-K;
    const double Height=FMath::Clamp(Local[L],-Part.Half[L],Part.Half[L]);
    Local[L]=0.;
    FVector Box[4];
    const FVector* V=Part.Road?Part.Road->Corner.GetData():Box;
    const int Count=Part.Road?Part.Road->Corner.Num():4;
    if(!Part.Road)for(int I=0;I<Count;++I)
    {
        FVector U(0.);
        U[J]=(I==0||I==3)?-1.:1.;
        U[K]=I<2?-1.:1.;
        Box[I]=BoxPoint(Part,U);
    }
    FVector Best=Local;
    double Nearest=MAX_dbl;
    bool Inside=true;
    for(int I=0;I<Count;++I)
    {
        const FVector Edge=V[(I+1)%Count]-V[I],Delta=Local-V[I];
        if(Edge[J]*Delta[K]-Edge[K]*Delta[J]<0.)Inside=false;
        const double Len2=Edge.SizeSquared();
        if(Len2<=0.)continue;
        const FVector P=V[I]+Edge*FMath::Clamp(Delta.Dot(Edge)/Len2,0.,1.);
        const double Dist2=FVector::DistSquared(Local,P);
        if(Dist2<Nearest){Nearest=Dist2;Best=P;}
    }
    if(Inside)Best=Local;
    Best[L]=Height;
    return Best;
}

// Centre-of-mass support query for low-cost rubble. Only stable bearing
// faces enter the grid. A shard may rest on an older face, never on itself
// or a child. Removing the parent invalidates that support on the next probe.
struct FTop
{
    FVector N;
    FRing Rim;
};
TMap<int32,FTop> PileIds;
TMultiMap<FIntPoint,int32> PileGrid;
int NextRestId=0;
static FIntPoint Bin(FVector P)
{
    return FIntPoint(int32(FMath::FloorToInt(P.X/180.)),int32(FMath::FloorToInt(P.Y/180.)));
}
template<typename F>
static void Overlap(const FTop& Top,F Visit)
{
    FBox Bounds(ForceInit);
    for(const auto& Point:Top.Rim)Bounds+=Point;
    const auto Lo=Bin(Bounds.Min),Hi=Bin(Bounds.Max);
    for(int Y=Lo.Y;Y<=Hi.Y;++Y)
        for(int X=Lo.X;X<=Hi.X;++X)Visit(FIntPoint(X,Y));
}

static int BearingAxis(const FShard& Part,const FVector& LocalUp)
{
    if(Part.Seat)return FMath::Abs(Part.Seat)-1;
    const FVector U=LocalUp.GetAbs();
    return Part.Road?2:(U.X>U.Y?(U.X>U.Z?0:2):(U.Y>U.Z?1:2));
}

static FTop BearingFace(const FShard& Part,int Axis,double Sign)
{
    FTop Top;
    if(Part.Road)
    {
        Top.N=Part.Q.GetAxisZ()*Sign;
        const FVector P=Part.P+Top.N*Part.Half.Z;
        Top.Rim.Reserve(Part.Road->Corner.Num());
        for(const auto& Point:Part.Road->Corner)Top.Rim.Add(P+Part.Q.RotateVector(Point));
    }
    else
    {
        auto Point=[&](double X,double Y)
        {
            FVector U(0.);
            U[Axis]=Sign;U[(Axis+1)%3]=X;U[(Axis+2)%3]=Y;
            return Part.P+Part.Q.RotateVector(BoxPoint(Part,U));
        };
        auto& V=Top.Rim;
        V.Add(Point(-1.,-1.));V.Add(Point(1.,-1.));
        V.Add(Point(1.,1.));V.Add(Point(-1.,1.));
        Top.N=(V[1]-V[0]).Cross(V[3]-V[0]).GetSafeNormal()*Sign;
    }
    return Top;
}

void RegisterSurface(FShard& Part)
{
    if(Part.Finish==Glass||Part.Half.GetMax()<26.||Part.Half.GetMin()<4.)return;
    const FVector Local=Part.Q.UnrotateVector(FVector::UpVector);
    const int Axis=BearingAxis(Part,Local);
    const FTop Top=BearingFace(Part,Axis,Part.Seat?(Part.Seat<0?1.:-1.):(Local[Axis]>=0.?1.:-1.));
    if(Top.N.Z<.65)return;
    const auto& V=Top.Rim;
    if(!Part.Road&&(V[2]-V[0]).Cross(V[3]-V[1]).SizeSquared()<FMath::Square(8.*550.))return;
    Part.RestId=++NextRestId;
    PileIds.Add(Part.RestId,Top);
    Overlap(Top,[&](FIntPoint Key){PileGrid.Add(Key,Part.RestId);});
}
void Unregister(FShard& Part)
{
    if(auto* Top=PileIds.Find(Part.RestId))
    {
        Overlap(*Top,[&](FIntPoint Key){PileGrid.RemoveSingle(Key,Part.RestId);});
        PileIds.Remove(Part.RestId);
    }
    Part.RestId=Part.SupportId=0;
}
int FindLanding(FVector Start,FVector End,FVector& Point,FVector& Normal) const
{
    if(End.Z>=Start.Z||PileIds.IsEmpty())return 0;
    int Id=0;
    double Near=1.;
    const FVector Travel=End-Start;
    const auto First=Bin(Start),Last=Bin(End);
    auto Probe=[&](FIntPoint Key)
    {
        for(auto It=PileGrid.CreateConstKeyIterator(Key);It;++It)
        {
            const auto& Top=PileIds.FindChecked(It.Value());
            const double Speed=-Top.N.Dot(Travel);
            if(Speed<.01)continue;
            const auto& V=Top.Rim;
            const double T=Top.N.Dot(Start-V[0])/Speed;
            if(T<0.||T>=Near)continue;
            const FVector P=Start+T*Travel;
            // A flipped slab reverses the XY winding. Accept either
            // orientation, but reject points outside any polygon edge.
            int Sides=0;
            FVector A=V.Last();
            for(const auto& B:V)
            {
                const double Cross=(B.X-A.X)*(P.Y-A.Y)-(B.Y-A.Y)*(P.X-A.X);
                if(Cross<0.)Sides|=1;
                if(Cross>0.)Sides|=2;
                if(Sides==3)break;
                A=B;
            }
            if(Sides==3)continue;
            Near=T;Point=P;Normal=Top.N;Id=It.Value();
        }
    };
    for(int X=FMath::Min(First.X,Last.X);X<=FMath::Max(First.X,Last.X);++X)
        for(int Y=FMath::Min(First.Y,Last.Y);Y<=FMath::Max(First.Y,Last.Y);++Y)Probe({X,Y});
    return Id;
}
