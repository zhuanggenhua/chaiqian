#include "CantonShardStream.h"
#include "DynamicMeshBuilder.h"
#include "Materials/MaterialInterface.h"
#include "Materials/MaterialRenderProxy.h"
#include "PrimitiveSceneProxy.h"
#include "PrimitiveUniformShaderParametersBuilder.h"
#include "PrimitiveViewRelevance.h"
#include "SceneInterface.h"
#include "SceneView.h"
#include "StaticMeshResources.h"

struct FCantonShardPacket
{
    struct FBasis { FPackedNormal X,Z; };
    FBoxSphereBounds Extent=FBoxSphereBounds(ForceInit);
    TArray<FVector3f> Positions;
    TArray<FBasis> Basis;
    TArray<FVector2DHalf> UV;
    TArray<FColor> Colors;
    TArray<int32> Index;
};

namespace
{
using FShardUpload=TSharedPtr<const FCantonShardPacket,ESPMode::ThreadSafe>;

class FCantonShardProxy final : public FPrimitiveSceneProxy
{
    FStaticMeshVertexBuffers Buffers;
    FLocalVertexFactory Factory;
    FDynamicMeshIndexBuffer32 Elements;
    FMaterialRelevance Lighting;
    FMaterialRenderProxy* Surface;
    FShardUpload Initial;
    int32 Capacity=0,Vertices=0,Triangles=0;
public:
    explicit FCantonShardProxy(UCantonShardStream* Owner,const FShardUpload& Source)
        : FPrimitiveSceneProxy(Owner),Factory(GetScene().GetFeatureLevel(),"CantonShardStream"),
          Lighting(Owner->GetMaterialRelevance(GetScene().GetShaderPlatform())),
          Surface(Owner->GetMaterial(0)->GetRenderProxy()),Initial(Source) {}

    SIZE_T GetTypeHash() const override
    {
        static const uint8 Id=0;
        return reinterpret_cast<SIZE_T>(&Id);
    }
    uint32 GetMemoryFootprint() const override
    {
        return sizeof(*this)+GetAllocatedSize()+Elements.Indices.GetAllocatedSize();
    }
    void CreateRenderThreadResources(FRHICommandListBase& Cmd) override
    {
        if(Initial) Upload(Cmd,*Initial);
        Initial.Reset();
    }
    ~FCantonShardProxy() override
    {
        Factory.ReleaseResource();
        Elements.ReleaseResource();
        Buffers.PositionVertexBuffer.ReleaseResource();
        Buffers.StaticMeshVertexBuffer.ReleaseResource();
        Buffers.ColorVertexBuffer.ReleaseResource();
    }

    void Upload(FRHICommandListBase& Cmd,const FCantonShardPacket& Next)
    {
        TRACE_CPUPROFILER_EVENT_SCOPE(CantonShardUpload);
        Vertices=Next.Positions.Num();
        Triangles=Next.Index.Num()/3;
        if(!Triangles)return;
        if(Vertices>Capacity)
        {
            Capacity=FMath::RoundUpToPowerOfTwo(uint32(Vertices));
            Buffers.InitWithDummyData(Cmd,&Factory,Capacity,1);
            check(Buffers.StaticMeshVertexBuffer.GetTangentSize()==Capacity*sizeof(FCantonShardPacket::FBasis));
            check(Buffers.StaticMeshVertexBuffer.GetTexCoordSize()==Capacity*sizeof(FVector2DHalf));
        }
        if(Next.Index.Num()>Elements.Indices.Num())
        {
            Elements.ReleaseResource();
            Elements.Indices.SetNumZeroed(FMath::RoundUpToPowerOfTwo(uint32(Next.Index.Num())));
            Elements.InitResource(Cmd);
        }
        // The active draw range is exact. A five-sided pair and a four/six
        // pair have the same length but require different index contents.
        auto Write=[&Cmd](FRHIBuffer* Buffer,const auto& Data)
        {
            const uint32 Size=Data.Num()*sizeof(*Data.GetData());
            void* Dest=Cmd.LockBuffer(Buffer,0,Size,RLM_WriteOnly);
            FMemory::Memcpy(Dest,Data.GetData(),Size);
            Cmd.UnlockBuffer(Buffer);
        };
        Write(Buffers.PositionVertexBuffer.VertexBufferRHI,Next.Positions);
        Write(Buffers.StaticMeshVertexBuffer.TangentsVertexBuffer.VertexBufferRHI,Next.Basis);
        Write(Buffers.StaticMeshVertexBuffer.TexCoordVertexBuffer.VertexBufferRHI,Next.UV);
        Write(Buffers.ColorVertexBuffer.VertexBufferRHI,Next.Colors);
        Write(Elements.IndexBufferRHI,Next.Index);
    }

    FPrimitiveViewRelevance GetViewRelevance(const FSceneView* View) const override
    {
        FPrimitiveViewRelevance R;
        R.bDrawRelevance=IsShown(View);
        R.bDynamicRelevance=true;
        R.bShadowRelevance=IsShadowCast(View);
        R.bRenderInMainPass=ShouldRenderInMainPass();
        R.bRenderCustomDepth=ShouldRenderCustomDepth();
        R.bUsesLightingChannels=GetLightingChannelMask()!=GetDefaultLightingChannelMask();
        Lighting.SetPrimitiveViewRelevance(R);
        R.bVelocityRelevance=DrawsVelocity()&&R.bOpaque&&R.bRenderInMainPass;
        return R;
    }
    bool CanBeOccluded() const override {return !Lighting.bDisableDepthTest;}
    void GetDynamicMeshElements(const TArray<const FSceneView*>& Views,const FSceneViewFamily& Family,
                                uint32 Mask,FMeshElementCollector& Collector) const override
    {
        if(!Triangles)return;
        for(int32 I=0;I<Views.Num();++I)if(Mask&(1u<<I))
        {
            auto& Draw=Collector.AllocateMesh();
            Draw.Type=PT_TriangleList;
            Draw.VertexFactory=&Factory;
            Draw.MaterialRenderProxy=Surface;
            Draw.ReverseCulling=IsLocalToWorldDeterminantNegative();
            Draw.DepthPriorityGroup=SDPG_World;
            auto& Range=Draw.Elements[0];
            // Collector batches use uninitialised storage for draw ranges.
            // Offset, count and both vertex bounds must be set on every view.
            Range.IndexBuffer=&Elements;
            Range.FirstIndex=0;
            Range.MinVertexIndex=0;
            Range.NumPrimitives=Triangles;
            check(3*Range.NumPrimitives<=uint32(Elements.Indices.Num())&&Vertices<=Capacity);
            Range.MaxVertexIndex=Vertices-1;
            auto& Uniforms=Collector.AllocateOneFrameResource<FDynamicPrimitiveUniformBuffer>();
            FPrimitiveUniformShaderParametersBuilder Parameters;
            BuildUniformShaderParameters(Parameters);
            Uniforms.Set(Collector.GetRHICommandList(),Parameters);
            Range.PrimitiveUniformBufferResource=&Uniforms.UniformBuffer;
            Collector.AddMesh(I,Draw);
        }
    }
};
}

UCantonShardStream::FPacket UCantonShardStream::Pack(const TArray<FVector>& Points,const TArray<FVector>& Normals,
                                 const TArray<FVector2D>& UVs,const TArray<FColor>& Colors,const TArray<int32>& Indices)
{
    TRACE_CPUPROFILER_EVENT_SCOPE(CantonShardPack);
    check(Points.Num()==Normals.Num()&&Points.Num()==UVs.Num()&&Points.Num()==Colors.Num()&&Indices.Num()%3==0);
    auto P=MakeShared<FCantonShardPacket,ESPMode::ThreadSafe>();
    FBox BoundsLocal(ForceInit);
    const int32 Count=Points.Num();
    P->Positions.SetNumUninitialized(Count);
    P->Basis.SetNumUninitialized(Count);
    P->UV.SetNumUninitialized(Count);
    P->Index=Indices;
    P->Colors=Colors;
    for(int32 I=0;I<Count;++I)
    {
        BoundsLocal+=Points[I];
        P->Positions[I]=FVector3f(Points[I]);
        const FVector3f N(Normals[I]);
        const FVector3f T=FMath::Abs(N.Z)<.98f?FVector3f(-N.Y,N.X,0.f).GetSafeNormal():FVector3f(N.Z,0.f,-N.X).GetSafeNormal();
        P->Basis[I].X=T;
        P->Basis[I].Z=N;
        P->Basis[I].Z.Vector.W=127;
        P->UV[I]=FVector2DHalf(FVector2f(UVs[I]));
    }
    if(Count)P->Extent=FBoxSphereBounds(BoundsLocal);
    return P;
}

void UCantonShardStream::Publish(FPacket Data)
{
    check(IsInGameThread()&&Data);
    Extent=Data->Extent;
    Packet=MoveTemp(Data);
    UpdateBounds();
    MarkRenderTransformDirty();
    MarkRenderDynamicDataDirty();
}

int32 UCantonShardStream::PieceCount(bool Road) const
{
    if(!Packet||!IsRegistered()||!IsVisible()||!GetMaterial(0))return 0;
    const int32 V=Packet->Positions.Num(),I=Packet->Index.Num();
    if(Road)return 2*V>I&&(2*V-I)%12==0?(2*V-I)/12:0;
    return V%24==0&&I==36*(V/24)?V/24:0;
}

FBoxSphereBounds UCantonShardStream::CalcBounds(const FTransform& Transform) const
{
    return Extent.TransformBy(Transform);
}

FPrimitiveSceneProxy* UCantonShardStream::CreateSceneProxy()
{
    TRACE_CPUPROFILER_EVENT_SCOPE(CantonNewShardProxy);
    return GetMaterial(0)?new FCantonShardProxy(this,Packet):nullptr;
}

void UCantonShardStream::SendRenderDynamicData_Concurrent()
{
    Super::SendRenderDynamicData_Concurrent();
    if(SceneProxy&&Packet)
    {
        auto* Target=static_cast<FCantonShardProxy*>(SceneProxy);
        ENQUEUE_RENDER_COMMAND(CantonWriteShardData)(
            [Target,Data=Packet](FRHICommandListImmediate& Cmd){Target->Upload(Cmd,*Data);});
    }
}
