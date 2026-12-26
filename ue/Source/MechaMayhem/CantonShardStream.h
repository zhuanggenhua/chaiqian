#pragma once

#include "CoreMinimal.h"
#include "Components/MeshComponent.h"
#include "CantonShardStream.generated.h"

struct FCantonShardPacket;

// A material district keeps its GPU buffers across changes in shard topology.
// Only cover districts need a separate, synchronously updated physics mesh.
UCLASS(Transient)
class UCantonShardStream final : public UMeshComponent
{
    GENERATED_BODY()
public:
    using FPacket=TSharedPtr<const FCantonShardPacket,ESPMode::ThreadSafe>;
    void Publish(FPacket Data);
    static FPacket Pack(const TArray<FVector>& Points,const TArray<FVector>& Normals,
                 const TArray<FVector2D>& UVs,const TArray<FColor>& Colors,const TArray<int32>& Indices);
    int32 PieceCount(bool Road) const;

    int32 GetNumMaterials() const override {return 1;}
    FBoxSphereBounds CalcBounds(const FTransform& Transform) const override;
    FPrimitiveSceneProxy* CreateSceneProxy() override;
    void SendRenderDynamicData_Concurrent() override;

private:
    FBoxSphereBounds Extent=FBoxSphereBounds(ForceInit);
    TSharedPtr<const FCantonShardPacket,ESPMode::ThreadSafe> Packet;
};
