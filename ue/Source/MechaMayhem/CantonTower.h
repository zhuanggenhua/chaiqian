#pragma once
#include "CantonBattle.h"

// Plaza.bin supplies the actual tapered rings in world centimetres. Keep
// their orientation, thickness and station numbers across hits and release.
namespace CantonTower
{
    inline constexpr int Columns=24;
    inline constexpr int Lifts=45;
    inline constexpr int Sectors=48;
    inline constexpr double Pitch=1000.;
    inline constexpr double SectionHeight=6000.;

    inline int Node(int Lift,int Column)
    {
        return Lift*Columns+(Column+Columns)%Columns;
    }

    inline bool Light(int Kind)
    {
        return Kind==0||Kind==4||Kind==5||Kind==9||Kind==10||Kind==11||Kind==13;
    }

    inline bool Skeleton(int Kind)
    {
        return Kind==6||Kind==8||Kind==17;
    }

    inline bool Physical(int Kind)
    {
        return Skeleton(Kind)||Kind==1||Kind==3||Kind==7||Kind==12||Kind==14;
    }

    inline void AddMember(FCitySurface& S,int First,int Count)
    {
        const int Id=S.Members.Num();
        auto& Member=S.Members.AddDefaulted_GetRef();
        Member.First=First;
        Member.Count=Count;
        for(int I=0;I<Count;I++)
        {
            Member.Center+=S.Positions[First+I];
            S.MemberOf.Add(Id);
        }
        Member.Center/=double(Count);
        const int Lift=FMath::RoundToInt(Member.Center.Z/Pitch);
        if(S.Index==4||S.Index==5)Member.Anchor=Node(Lift,Id%Columns);
        else if(S.Index==9||S.Index==10)Member.Anchor=Node(Lift,2*(Id%12));
        else if(S.Index==2||S.Index==15||S.Index==16||S.Index==18)Member.Anchor=Node(Lift,Id%Columns);
    }

    inline void Sector(FCitySurface& S,FVector A,FVector B,double Low,double High,double InnerA,double InnerB)
    {
        const int First=S.Positions.Num();
        A.Z=B.Z=0;
        const FVector Z(0,0,High-Low);
        const FVector Foot(0,0,Low);
        for(FVector P:{A,B,B*InnerB,A*InnerA})S.Positions.Add(P+Foot);
        for(int I=0;I<4;++I)S.Positions.Add(S.Positions[First+I]+Z);
        AddMember(S,First,8);
        auto Face=[&](int I,int J,int K)
        {
            const FVector P=S.Positions[First+I];
            const FVector N=FVector::CrossProduct(S.Positions[First+K]-P,S.Positions[First+J]-P);
            if(N.Dot(P-S.Members.Last().Center)<0.)Swap(J,K);
            S.Triangles.Append({First+I,First+J,First+K});
        };
        for(int I=0;I<4;++I)
        {
            const int J=(I+1)%4;
            Face(I,J,J+4);
            Face(I,J+4,I+4);
        }
        Face(0,1,2);Face(0,2,3);Face(4,5,6);Face(4,6,7);
    }

    inline bool Prepare(FCitySurface& S)
    {
        const int Kind=S.Index;
        if(Kind==17)
        {
            // Original: one 450 m prism per column. Interpolate both ordered
            // twelve-point rims, including the slight inclination of the ends.
            if(S.Positions.Num()!=Columns*24||S.Triangles.Num()!=Columns*44*3)return false;
            TArray<FVector> Source=MoveTemp(S.Positions);
            TArray<int32> Indices=MoveTemp(S.Triangles);
            for(int K=0;K<Lifts;++K)for(int J=0;J<Columns;++J)
            {
                const int First=S.Positions.Num();
                for(int End=0;End<2;++End)for(int I=0;I<12;++I)
                {
                    const int V=J*24+I;
                    S.Positions.Add(FMath::Lerp(Source[V],Source[V+12],double(K+End)/Lifts));
                }
                for(int I=J*132;I<(J+1)*132;++I)S.Triangles.Add(First+Indices[I]-24*J);
                AddMember(S,First,24);
            }
        }
        else if(Kind==3||Kind==7||Kind==12)
        {
            const bool Core=Kind==3;
            const int Rings=Core?1:45;
            if(S.Positions.Num()!=Rings*Sectors*2)return false;
            TArray<FVector> Source=MoveTemp(S.Positions);
            S.Triangles.Reset();
            for(int Ring=0;Ring<Rings;++Ring)
            {
                const int First=Ring*2*Sectors;
                const double Bottom=Source[First].Z,Top=Source[First+Sectors].Z;
                const int Levels=Core?FMath::CeilToInt((Top-Bottom)/Pitch):1;
                for(int Level=0;Level<Levels;++Level)for(int I=0;I<Sectors;++I)
                {
                    const FVector A=Source[First+I],B=Source[First+(I+1)%Sectors];
                    auto Inner=[&](FVector P)
                    {
                        // Windows are a skin. A slab runs only to the core.
                        if(Kind==7)return FMath::Min(.96,730./P.Size2D());
                        return 1.-(Core?85.:38.)/P.Size2D();
                    };
                    const double Low=Bottom+Pitch*Level;
                    Sector(S,A,B,Low,FMath::Min(Top,Low+Pitch),Inner(A),Inner(B));
                }
            }
        }
        else
        {
            int First=0;
            while(First<S.Positions.Num())
            {
                int Count=16;
                if(Kind==1&&First<160)Count=40;
                if(Kind==9||Kind==10)Count=12;
                if(Kind>=13&&Kind<=16)Count=24;
                if(Kind==18)Count=20;
                if(First+Count>S.Positions.Num())return false;
                AddMember(S,First,Count);
                First+=Count;
            }
        }
        // The same primitive owns its display faces, collision and anchors.
        // A new export with welded cross-member triangles needs a new mapping.
        for(int I=0;I<S.Triangles.Num();I+=3)
        {
            const int A=S.MemberOf[S.Triangles[I]];
            if(A!=S.MemberOf[S.Triangles[I+1]]||A!=S.MemberOf[S.Triangles[I+2]])return false;
        }
        return true;
    }
}
