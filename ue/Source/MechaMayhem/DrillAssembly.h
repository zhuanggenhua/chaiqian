#pragma once

#include "CoreMinimal.h"

class UMaterialInterface;
class UProceduralMeshComponent;

// The component remains a single selectable, throwable left-arm fitting.
// Local +X starts at the rotary bearing. Chassis scale belongs to the component.
struct FDrillAssembly
{
    static constexpr double HeavyHeightCm = 8004.;
    static constexpr double CmPerMetre = HeavyHeightCm / 7.14233;
    static constexpr double Stowed = 4.50;
    float Flare() const {return Deployment;}
    void Build(UProceduralMeshComponent& Mesh, UMaterialInterface* Finish, UMaterialInterface* Bright);
    void Deploy(UProceduralMeshComponent& Mesh, float Progress);
    double LengthCm() const { return Stowed * CmPerMetre; }

private:
    struct FSleeve
    {
        TArray<FVector> Rest, Normals;
    };
    FSleeve Sections[4];
    float Deployment = 0;
    TArray<FVector> Positions, Directions;
};
