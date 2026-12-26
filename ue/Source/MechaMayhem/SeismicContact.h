#pragma once
#include "CantonBattle.h"
#include "CantonArena.h"

// Across rock, the sensor resolves the occupied terrain tile, not a body lock.
// A clear tunnel/shaft restores optical targeting. All distances are in cm.
struct FSeismicContact
{
    FVector Position;
    bool Buried=false;
    static constexpr double Cell=3200.;
    static constexpr double Radius=Cell*.7071067811865476;

    static FSeismicContact Observe(const AMechPawn& Observer,const AMechPawn& Target)
    {
        const FVector Base=Target.Frame().Base;
        const FVector Eye=Observer.Frame().Base+FVector(0,0,5200.*Observer.Frame().Scale);
        const FVector Heart=Base+FVector(0,0,4350.*Target.Frame().Scale);
        const auto& Plaza=*Observer.Plaza;
        if(Heart.Z>0||!Plaza.SoilBlocks(Eye,Heart))return {Base,false};
        auto Tile=[](double V,double Min,double Max)
        {
            return FMath::Clamp(Min+(FMath::FloorToDouble((V-Min)/Cell)+.5)*Cell,Min+Cell*.5,Max-Cell*.5);
        };
        FVector Site(Tile(Base.X,CantonArena::West,CantonArena::East),
                     Tile(Base.Y,CantonArena::North,CantonArena::South),0);
        Site.Z=Plaza.Ground(Site);
        return {Site,true};
    }
};
