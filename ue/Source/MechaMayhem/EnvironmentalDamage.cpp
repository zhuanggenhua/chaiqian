#include "CantonBattle.h"
#include "CantonArena.h"
#include "Chaos/TriangleMeshImplicitObject.h"
#include "Components/StaticMeshComponent.h"
#include "Components/PointLightComponent.h"
#include "Materials/MaterialInstanceDynamic.h"
#include "PhysicsEngine/BodySetup.h"
#include "ProceduralMeshComponent.h"

namespace
{
    // A plate can glow independently of the other members of its assembly.
    // Fold these contacts into one damage sample per structural zone only
    // after computing the individual wet surfaces.
    struct FHotSurface
    {
        TMap<FName,AMechPawn::FImmersion> Plates;
        bool Near(const UPrimitiveComponent* Mesh) const
        {
            if(!Mesh||Mesh->bHiddenInGame||!Mesh->IsVisible())return false;
            const auto& Box=Mesh->Bounds;
            return Box.Origin.Z-Box.BoxExtent.Z<CantonArena::Lava;
        }
        void Vertex(FName Joint,const FVector& Point)
        {
            const double Depth=CantonArena::Lava-Point.Z;
            if(Depth<=0.||CantonArena::Margin(Point)<0.)return;
            auto& Zone=Plates.FindOrAdd(Joint);
            if(!Zone.Joint.IsNone()&&Depth<=Zone.Depth)return;
            Zone.Joint=Joint;
            Zone.Point=Point;
            Zone.Depth=Depth;
        }
        void Body(const FCombatFrame& Frame)
        {
            for(const auto& Pair:Frame.Parts)
            {
                auto* Mesh=Pair.Value.Mesh.Get();
                if(Pair.Value.Detached||!Near(Mesh))continue;
                const auto* Setup=Mesh->GetBodySetup();
                if(!Setup)continue;
                const FTransform& Pose=Mesh->GetComponentTransform();
                for(const auto& Shape:Setup->TriMeshGeometries)
                {
                    if(!Shape)continue;
                    const auto& V=Shape->Particles();
                    for(int32 I=0;I<int32(V.Size());++I)Vertex(Pair.Key,Pose.TransformPosition(FVector(V.GetX(I))));
                }
            }
        }
        void Fitting(UProceduralMeshComponent* Mesh,FName Joint,const FCombatFrame& Frame)
        {
            if(!Near(Mesh)||Joint.IsNone()||Frame.Parts.FindChecked(Joint).Detached)return;
            const FTransform& Pose=Mesh->GetComponentTransform();
            for(int I=0;I<Mesh->GetNumSections();++I)
            {
                const auto* Section=Mesh->GetProcMeshSection(I);
                if(!Section||!Section->bSectionVisible)continue;
                for(const auto& V:Section->ProcVertexBuffer)Vertex(Joint,Pose.TransformPosition(V.Position));
            }
        }
    };
}

static void ApplyWetPlates(AMechPawn& Unit,const FHotSurface& Contacts,float Dt)
{
    auto& F=Unit.Frame();
    auto& PlateHeat=Unit.PlateHeat;
    for(const auto& Pair:Contacts.Plates)
    {
        const auto& Zone=Pair.Value;
        auto& Deepest=Unit.Immersions.FindOrAdd(FCombatFrame::Section(Pair.Key));
        if(Deepest.Joint.IsNone()||Zone.Depth>Deepest.Depth)Deepest=Zone;
        auto* Mesh=F.Parts.FindChecked(Zone.Joint).Mesh.Get();
        if(!Mesh)continue;
        FVector Surface=Zone.Point;
        Surface.Z=CantonArena::Lava;
        const double Cap=Mesh->Bounds.Origin.Z+Mesh->Bounds.BoxExtent.Z;
        // Damage uses the deepest point. Move the heated band up the plate
        // as it sinks, but never project the band above the actual part.
        Surface.Z=FMath::Clamp(Surface.Z,Zone.Point.Z,FMath::Max(Zone.Point.Z,Cap));
        const FVector Local=Mesh->GetComponentTransform().InverseTransformPosition(Surface);
        auto& Heat=PlateHeat.FindOrAdd(Zone.Joint);
        Heat.LocalSite=Heat.Radius>0?FMath::Lerp(Heat.LocalSite,Local,1.-FMath::Exp(-7.*Dt)):Local;
        const float Cover=FMath::Clamp(Zone.Depth/540.f,0.f,1.f);
        Heat.Temperature=1.f-(1.f-Heat.Temperature)*FMath::Exp(-(2.4f+Cover)*Dt);
        Heat.Oxidation=FMath::Min(1.f,Heat.Oxidation+Dt*(.29f+.28f*Cover)*Heat.Temperature);
        Heat.Radius=FMath::Max(Heat.Radius,380.f+430.f*Heat.Temperature+340.f*Heat.Oxidation+395.f*Cover);
    }
    for(auto& Pair:PlateHeat)
    {
        auto& Heat=Pair.Value;
        if(Heat.Temperature==0.f)continue;
        if(!Contacts.Plates.Contains(Pair.Key))
        {
            Heat.Temperature*=FMath::Exp(-.82f*Dt);
            if(Heat.Temperature<.003f)Heat.Temperature=0.f;
        }
        auto* Mesh=F.Parts.FindChecked(Pair.Key).Mesh.Get();
        if(!Mesh)continue;
        const FVector& Site=Heat.LocalSite;
        const float Radius=Heat.Radius/FMath::Max(.001,Mesh->GetComponentScale().GetAbsMax());
        for(int32 I=0;I<Mesh->GetNumMaterials();++I)
        {
            auto* Mid=Cast<UMaterialInstanceDynamic>(Mesh->GetMaterial(I));
            if(!Mid)Mid=Mesh->CreateDynamicMaterialInstance(I);
            if(!Mid)continue;
            Mid->SetVectorParameterValue("ThermalSite",FLinearColor(Site.X,Site.Y,Site.Z));
            Mid->SetVectorParameterValue("ThermalState",FLinearColor(Radius,Heat.Temperature,Heat.Oxidation));
        }
    }
}

void AMechPawn::UpdatePlateHeat(float Dt,int32 Victim)
{
    // Position the shared fill light at the live contact band of all hot
    // plates. Fully submerged plates cannot illuminate the sky above them.
    FVector Center=FVector::ZeroVector;
    int32 Wet=0;
    for(const auto& Pair:PlateHeat)
    {
        if(Pair.Value.Temperature<=0||!Immersions.Contains(FCombatFrame::Section(Pair.Key)))continue;
        const auto& Part=Frame().Parts.FindChecked(Pair.Key);
        auto* Mesh=Part.Mesh.Get();
        if(!Mesh||Part.Detached)continue;
        FVector Surface=Mesh->GetComponentTransform().TransformPosition(Pair.Value.LocalSite);
        Surface.Z=CantonArena::Lava;
        if(Mesh->Bounds.Origin.Z+Mesh->Bounds.BoxExtent.Z<Surface.Z-220.||
           Mesh->Bounds.Origin.Z-Mesh->Bounds.BoxExtent.Z>Surface.Z+220.)continue;
        Center+=Surface;
        ++Wet;
    }
    if(!Wet)
    {
        if(MagmaLight&&MagmaLight->IsVisible())
        {
            MagmaLight->SetVisibility(false);
            Plaza->DisturbMagma(Victim,FVector::ZeroVector,0);
        }
        return;
    }
    Center/=double(Wet);
    if(!MagmaLight)
    {
        MagmaLight=NewObject<UPointLightComponent>(this);
        MagmaLight->SetMobility(EComponentMobility::Movable);
        MagmaLight->SetCastShadows(false);
        MagmaLight->SetLightColor(FLinearColor(1.f,.147f,.024f));
        MagmaLight->SetSourceRadius(430.f);
        MagmaLight->SetVolumetricScatteringIntensity(.37f);
        MagmaLight->SetVisibility(false);
        MagmaLight->RegisterComponent();
    }
    const FVector Aim=Center+FVector(0,0,235);
    const bool Tracking=MagmaLight->IsVisible();
    MagmaLight->SetVisibility(true);
    const float Area=FMath::Min(2.5f,FMath::Sqrt(float(Wet)));
    Plaza->DisturbMagma(Victim,Center,815.f*Area);
    MagmaLight->SetWorldLocation(Tracking?FMath::VInterpTo(MagmaLight->GetComponentLocation(),Aim,Dt,12.f):Aim);
    MagmaLight->SetAttenuationRadius(2210.f+Area*850.f);
    MagmaLight->SetIntensity(545000.f*Area);
}

void ACantonPilot::CheckMagma(float Dt)
{
    if(Battle->bEnded||Dt<=0.f)return;
    for(int32 Victim=0;Victim<2&&!Battle->bEnded;Victim++)
    {
        auto* Unit=Victim?Battle->Rival.Get():this;
        auto& F=Unit->Frame();
        auto Previous=MoveTemp(Unit->Immersions);
        Unit->SteamDelay-=Dt;
        FHotSurface Contact;
        Contact.Body(F);
        if(!Victim)
        {
            for(int32 I=0;I<=HammerIndex;++I)
            {
                auto* Mesh=Fittings[I].Get();
                if(!Mesh||(I==0&&!ThrowV.IsNearlyZero())||(I==1&&Barrier))continue;
                const FName Joint=I==HammerIndex?FName("ForeR"):Mesh->ComponentTags.IsEmpty()?NAME_None:Mesh->ComponentTags[0];
                Contact.Fitting(Mesh,Joint,F);
            }
            if(!Barrier)Contact.Fitting(ShieldHinge,"ForeL",F);
            Contact.Fitting(Arms->Receiver,"ForeR",F);
            Contact.Fitting(Arms->Rotor,"ForeR",F);
        }
        ApplyWetPlates(*Unit,Contact,Dt);
        Unit->UpdatePlateHeat(Dt,Victim);
        if(Unit->Immersions.IsEmpty())
        {
            if(!Previous.IsEmpty())UE_LOG(LogTemp,Display,TEXT("Magma clear victim=%d core=%.2f"),Victim,F.Hull());
            continue;
        }
        const auto First=Unit->Immersions.CreateConstIterator();
        if(Previous.IsEmpty())Cue(ECantonSfx::Magma,.44f,1.f,First.Value().Point);
        const bool Steam=Unit->SteamDelay<=0;
        if(Steam)Unit->SteamDelay=bReduced?.34f:.19f;
        for(auto& Pair:Unit->Immersions)
        {
            if(Battle->bEnded)break;
            auto& Zone=Pair.Value;
            if(F.Parts.FindChecked(Zone.Joint).Detached)continue;
            const auto* Last=Previous.Find(Pair.Key);
            Zone.PreviousSeconds=Last?Last->Seconds:0;
            Zone.Seconds=Zone.PreviousSeconds+Dt;
            const float Rate=12.f+24.f*FMath::Clamp(Zone.Depth/640.f,0.f,1.f);
            const float Before=F.Sections.FindChecked(Pair.Key).HP;
            if(!Last)
                UE_LOG(LogTemp,Display,TEXT("Canton lava victim=%d cause=depth zone=%s joint=%s hp=%.2f core=%.2f t=%.3f"),Victim,
                    *Pair.Key.ToString(),*Zone.Joint.ToString(),Before,F.Hull(),TestClock);
            if(Steam)
            {
                FVector Interface=Zone.Point;
                Interface.Z=CantonArena::Lava;
                const auto& Bounds=F.Parts.FindChecked(Zone.Joint).Mesh->Bounds;
                if(Bounds.Origin.Z+Bounds.BoxExtent.Z>=Interface.Z-220.)
                {
                    const double Azimuth=Zone.Seconds*14.+Zone.Point.Y*.003;
                    const FVector Out(FMath::Cos(Azimuth),FMath::Sin(Azimuth),0.);
                    const FVector Vent=Interface+Out*147.+FVector(0,0,36);
                    Puff(Vent,FVector::UpVector+Out*.32,450,.64f,true);
                    if(!bReduced)
                    {
                        Puff(Vent+FVector(0,0,113),FVector::UpVector+Out*.58,780,1.27f);
                        if(Arcs.Num()>1)
                            Arcs[1+SparkCursor++%(Arcs.Num()-1)]={Vent,Out*426.+FVector(0,0,920.),0,.72f,false};
                    }
                }
            }
            Damage(Victim,Zone.Joint,Zone.Point,Rate*Dt,0.f,true);
            if(!Last||FMath::FloorToInt(Zone.Seconds)!=FMath::FloorToInt(Zone.PreviousSeconds)||F.Sections.FindChecked(Pair.Key).HP<=0)
                UE_LOG(LogTemp,Display,TEXT("Magma exposure victim=%d zone=%s elapsed=%.3f hp=%.3f core=%.3f"),Victim,
                    *Pair.Key.ToString(),Zone.Seconds,F.Sections.FindChecked(Pair.Key).HP,F.Hull());
        }
    }
}

void ACantonPilot::RockContact(AMechPawn* Unit,FName Joint,FVector Point,float Speed)
{
    if(!Unit||!Battle||Battle->bEnded||!Unit->Frame().Parts.Contains(Joint)||Unit->Frame().Parts.FindChecked(Joint).Detached)return;
    if(Unit!=this&&Unit!=Battle->Rival.Get())return;
    const float Amount=FMath::Min(65.f,FMath::Max(0.f,Speed*Speed-240.f*240.f)*.000007f);
    if(Amount<=0)return;
    const int32 Victim=Unit!=this;
    const FName Zone=FCombatFrame::Section(Joint);
    const float Before=Unit->Frame().Sections.FindChecked(Zone).HP;
    Damage(Victim,Joint,Point,Amount,260.f);
    Cue(ECantonSfx::Rattle,.32f,.85f,Point);
    Puff(Point,FVector::UpVector,620,.74f);
    UE_LOG(LogTemp,Display,TEXT("Rock damage victim=%d part=%s speed=%.1f hp=%.2f->%.2f"),Victim,*Joint.ToString(),
        Speed,Before,Unit->Frame().Sections.FindChecked(Zone).HP);
}
