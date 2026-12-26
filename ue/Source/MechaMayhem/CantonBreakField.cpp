#include "CantonBreakField.h"
#include "Presentation/CollapseFX.h"
#include "Camera/PlayerCameraManager.h"
#include "Components/StaticMeshComponent.h"
#include "Engine/StaticMesh.h"
#include "Engine/World.h"
#include "GameFramework/Actor.h"
#include "GameFramework/PlayerController.h"
#include "GeometryCollection/GeometryCollectionComponent.h"
#include "GeometryCollection/GeometryCollectionObject.h"
#include "KismetProceduralMeshLibrary.h"
#include "Materials/MaterialInterface.h"
#include "ProceduralMeshComponent.h"
#include "CantonArena.h"
#include "CantonSoilSweep.h"
#include "CantonBattle.h"
#include "CantonShardStream.h"
#include "Tasks/Task.h"
#include "Async/ParallelFor.h"
#include "CantonRubble.inl"

UCantonBreakField::UCantonBreakField()
{
    PrimaryComponentTick.bCanEverTick=true;
    PrimaryComponentTick.TickGroup=TG_PostPhysics;
}

UCantonBreakField* UCantonBreakField::Prepare(AActor& Owner)
{
    if(auto* Field=Owner.FindComponentByClass<UCantonBreakField>())return Field;
    auto* Field=NewObject<UCantonBreakField>(&Owner);
    for(const auto& Shape:CantonFracture::Shapes)
    {
        const FString Path=CantonFracture::Path(Shape.Name)+TEXT(".")+Shape.Name;
        auto* Asset=LoadObject<UGeometryCollection>(nullptr,*Path);
        if(!Asset||Asset->GetRootIndex()==INDEX_NONE)
            UE_LOG(LogTemp,Error,TEXT("Canton missing clustered Geometry Collection %s"),*Path);
        if(Asset)
        {
            UE_LOG(LogTemp,Display,TEXT("Canton %s asset=%s NaniteData=%d MeshData=%d NaniteEnabled=%d Fallback=%d"),
                Shape.bSteel?TEXT("steel"):TEXT("concrete"),*Asset->GetPathName(),Asset->HasNaniteData(),Asset->HasMeshData(),Asset->EnableNanite,Asset->bEnableNaniteFallback);
        }
        Field->Rest.Add(Asset);
    }
    Field->Rubble=MakeShared<FCantonRubble>(Owner);
    Field->RegisterComponent();
    return Field;
}

void UCantonBreakField::WatchService(UPrimitiveComponent* Body)
{
    Body->SetNotifyRigidBodyCollision(true);
    Body->OnComponentHit.AddDynamic(this,&UCantonBreakField::ServiceHit);
}

void UCantonBreakField::ServiceHit(UPrimitiveComponent* Body,AActor*,UPrimitiveComponent* OtherComp,
                                  FVector Impulse,const FHitResult& Hit)
{
    // Coalesce points on one contact manifold. Do not rebuild a body
    // during a physics callback or let its own flying splinters crush it.
    if(!OtherComp||!Body||!Hit.bBlockingHit)return;
    const double J=Impulse.Size();
    const bool Fixed=OtherComp->ComponentHasTag(TEXT("CantonServiceFacade"));
    const double Mass=Body->GetMass();
    if(J<Mass*(Fixed?1.5:12.))return;
    const TWeakObjectPtr<UPrimitiveComponent> Key(Body);
    auto Record=[&](CantonFracture::FServiceContact& Strongest)
    {
        if(J<=Strongest.Impulse)return;
        Strongest.Point=Hit.ImpactPoint;
        Strongest.Normal=Hit.ImpactNormal.GetSafeNormal();
        Strongest.Impulse=J;
        Strongest.Struck=OtherComp->GetFName();
        Strongest.Receiver=OtherComp;
        Strongest.Surface=Fixed?FName(TEXT("fixed")):
            OtherComp->IsSimulatingPhysics()?FName(TEXT("moving")):OtherComp->GetClass()->GetFName();
        Strongest.Relative=OtherComp->IsSimulatingPhysics()?
            OtherComp->GetPhysicsLinearVelocityAtPoint(Hit.ImpactPoint):OtherComp->GetComponentVelocity();
    };
    if(Fixed)
    {
        auto& All=Bearings.FindOrAdd(Key);
        auto* Previous=All.FindByPredicate([&](const auto& C){return C.Receiver.Get()==OtherComp;});
        Record(Previous?*Previous:All.AddDefaulted_GetRef());
    }
    if(J>=Mass*12.)Record(Contacts.FindOrAdd(Key));
}

TConstArrayView<CantonFracture::FServiceContact> UCantonBreakField::Bearing(UPrimitiveComponent* Body) const
{
    if(const auto* All=Bearings.Find(TWeakObjectPtr<UPrimitiveComponent>(Body)))return *All;
    return {};
}

const CantonFracture::FServiceContact* UCantonBreakField::Contact(UPrimitiveComponent* Body) const
{
    return Contacts.Find(TWeakObjectPtr<UPrimitiveComponent>(Body));
}

#include "CantonPaving.inl"

void UCantonBreakField::WakeDebris(AActor& Owner,FVector Impact,float Radius)
{
    if(auto* Field=Owner.FindComponentByClass<UCantonBreakField>();Field&&Radius>0.)
        Field->Rubble->Disturb(Impact,Radius);
}

void UCantonBreakField::ReleaseCladding(AActor& Owner,const FTransform& Pose,FVector Size,int32 Finish,
                                       FVector Impact,FVector Velocity,FVector Spin,bool Crush)
{
    auto& Batch=*Prepare(Owner)->Rubble;
    ++Batch.Cladding;
    const int Surface=Finish==0?FCantonRubble::Stone:Finish==3?FCantonRubble::Metal:FCantonRubble::Glass;
    const FVector Axis=(Pose.GetLocation()-Impact).GetSafeNormal();
    const double Area=Size.X*Size.Y*Size.Z/FMath::Max(1.,Size.GetMin());
    if(Area>=9000.&&(Surface==FCantonRubble::Glass||(Crush&&Surface==FCantonRubble::Stone)))
        UCantonCollapseFX::Spall(Owner,Pose,Size,Impact,Velocity,
            Surface==FCantonRubble::Glass?ECantonImpact::Glass:ECantonImpact::Concrete);
    const int Parts=Surface==FCantonRubble::Glass&&Area>9000.? (Area>72000.?4:2):
        Surface==FCantonRubble::Stone&&Area>48000.?2:1;
    const double Ejection=Crush?75.:Surface==FCantonRubble::Glass?460.:Surface==FCantonRubble::Metal?275.:180.;
    Batch.Fragment(Pose,Size,Surface,Velocity+Axis*Ejection+FVector(0.,0.,Ejection*.32),
        Spin+FVector::CrossProduct(FVector::UpVector,Axis)*1.8,Parts);
}

CantonFracture::FPlateCounts UCantonBreakField::ReleasePlate(AActor& Owner,const FTransform& Pose,
                                                            FVector Size,FVector Velocity,FVector Spin)
{
    auto& Batch=*Prepare(Owner)->Rubble;
    Batch.Launch(Pose,Size,Velocity,Spin);
    return Batch.Counts;
}

void UCantonBreakField::Release(AActor& Owner,ECantonMember Kind,const FTransform& World,
                                FVector Impact,FVector InheritedVelocity,FVector Spin,bool Crush)
{
    auto* Field=Prepare(Owner);
    const auto& Shape=CantonFracture::Shapes[int(Kind)];
    if(Crush&&!Shape.bSteel)
        UCantonCollapseFX::Spall(Owner,World,Shape.Size,Impact,InheritedVelocity,ECantonImpact::Concrete);
    auto& S=Field->Stats[int(Shape.bSteel)];
    ++S.Requested;
    auto* Asset=Field->Rest[int(Kind)].Get();
    // Reserve simulation slots per family. Overflow still receives an
    // impulse, contact with the environment, and a persistent resting pose.
    const auto Family=[](ECantonMember K)
    {
        return K==ECantonMember::DeckLarge?ECantonMember::DeckSmall:K;
    };
    int32 Used=0,Recycle=INDEX_NONE;
    for(int32 I=0;I<Field->Pieces.Num();++I)
    {
        const FPiece& Old=Field->Pieces[I];
        if(Family(Old.Kind)!=Family(Kind))continue;
        ++Used;
        if(!Old.bProven||Old.Age<(Shape.bSteel?1.5:.65))continue;
        if(Recycle==INDEX_NONE||Old.Age>Field->Pieces[Recycle].Age)Recycle=I;
    }
    const double Range=Field->Rubble->Distance(World.GetLocation());
    const int32 Budget=Range<16000.&&!Shape.bSteel?CantonFracture::NearConcrete:
        Range<24000.?CantonFracture::NearSteel:Range<48000.?6:2;
    const FVector Axis=(World.GetLocation()-Impact).GetSafeNormal();
    const FVector Velocity=InheritedVelocity+Axis*(Crush?70.:440.)+FVector(0,0,Crush?18.:165.);
    const FVector Angular=Spin+FVector::CrossProduct(FVector::UpVector,Axis)*(Crush?.45:1.65);
    if(!Asset||Asset->GetRootIndex()==INDEX_NONE||Used>Budget||(Used==Budget&&Recycle==INDEX_NONE))
    {
        ++S.Proxy;
        Field->Rubble->Fragment(World,Shape.Size,Shape.bSteel?FCantonRubble::Metal:FCantonRubble::Stone,
            Velocity,Angular,Range<24000.?(Shape.bSteel?3:4):2,Kind==ECantonMember::DeckSmall||Kind==ECantonMember::DeckLarge);
        return;
    }
    if(Used==Budget)Field->Retire(Recycle);
    auto* GC=NewObject<UGeometryCollectionComponent>(&Owner);
    if(Shape.bSteel)GC->ComponentTags.Add(TEXT("CantonSteel"));
    GC->SetMobility(EComponentMobility::Movable);
    GC->SetWorldTransform(World);
    GC->SetRestCollection(Asset);
    GC->SetCollisionProfileName(TEXT("PhysicsActor"));
    GC->SetCollisionEnabled(ECollisionEnabled::QueryAndPhysics);
    GC->SetCollisionResponseToChannel(ECC_Visibility,ECR_Block);
    GC->SetUseMaterialDamageModifiers(false);
    GC->SetEnableDamageFromCollision(false);
    GC->SetDamageThreshold({1000.f});
    GC->SetNotifyBreaks(true);
    GC->OnChaosBreakEvent.AddDynamic(Field,&UCantonBreakField::OnBreak);
    GC->RegisterComponent();
    if(!GC->IsSimulatingPhysics())GC->SetSimulatePhysics(true);
    auto& P=Field->Pieces.AddDefaulted_GetRef();
    P.Body=GC;
    P.Kind=Kind;
    P.Root=GC->GetRootIndex();
    P.Impact=Impact;
    P.Velocity=Velocity;
    P.Spin=Angular;
    auto& Peak=Shape.bSteel?Field->PeakSteel:Field->PeakConcrete;
    Peak=FMath::Max(Peak,Used+(Used==Budget?0:1));
}

// GetCurrentTransforms returns the component-space centres of the actual
// pieces. Preserve the individual final poses, including rotation relative
// to the initial mass frame, when releasing their Chaos slots.
void UCantonBreakField::Retire(int32 Index)
{
    auto& P=Pieces[Index];
    auto* GC=P.Body.Get();
    if(!GC){Pieces.RemoveAtSwap(Index);return;}
    const auto& Shape=CantonFracture::Shapes[int(P.Kind)];
    const int Finish=Shape.bSteel?FCantonRubble::Metal:FCantonRubble::Stone;
    const FTransform World=GC->GetComponentTransform();
    const auto Now=GC->GetCurrentTransforms();
    if(P.bProven&&Now.Num()==P.Before.Num())
    {
        const FVector Size=Shape.Size.Z>Shape.Size.X?Shape.Size*FVector(1.,1.,1./6.):Shape.Size*FVector(1./3.,.5,1.);
        for(int I=0;I<Now.Num();++I)if(I!=P.Root)
        {
            const FVector At=World.TransformPosition(Now[I].GetLocation());
            const FQuat Q=World.GetRotation()*Now[I].GetRotation()*P.Before[I].GetRotation().Inverse();
            FVector V(0.);
            if(P.Sample.IsValidIndex(I)&&P.Age>P.SampleTime+.001)
                V=World.TransformVector(Now[I].GetLocation()-P.Sample[I].GetLocation())/(P.Age-P.SampleTime);
            Rubble->Throw(FTransform(Q,At,World.GetScale3D()),Size,Finish,V,FVector::ZeroVector,P.Still>.45,
                P.Kind==ECantonMember::DeckSmall||P.Kind==ECantonMember::DeckLarge,!Shape.bSteel);
        }
    }
    else
    {
        Rubble->Fragment(World,Shape.Size,Finish,P.Velocity,P.Spin,3);
    }
    ++Stats[int(Shape.bSteel)].Retired;
    GC->DestroyComponent();
    Pieces.RemoveAtSwap(Index);
}

void UCantonBreakField::OnBreak(const FChaosBreakEvent& Event)
{
    for(auto& P:Pieces)if(P.Body.Get()==Event.Component.Get()&&P.bApplied)
    {
        ++P.Events;
        ++Stats[int(CantonFracture::Shapes[int(P.Kind)].bSteel)].Events;
        break;
    }
}

void UCantonBreakField::TickComponent(float Dt,ELevelTick Type,FActorComponentTickFunction* TickFunction)
{
    Super::TickComponent(Dt,Type,TickFunction);
    AfterSolve.Broadcast(Dt);
    if(!Loads.IsEmpty())ResolveLoads.Broadcast(Dt);
    Loads.Reset();
    Bearings.Reset();
    Settle.Broadcast(Dt);
    Contacts.Reset();
    for(int32 I=Pieces.Num()-1;I>=0;--I)
    {
        auto& P=Pieces[I];
        auto* GC=P.Body.Get();
        P.Age+=Dt;
        const auto& Shape=CantonFracture::Shapes[int(P.Kind)];
        if(!GC||P.Age>(Shape.bSteel?11.:6.))
        {
            Retire(I);
            continue;
        }
        if(P.bProven)
        {
            if(P.Age-P.SampleTime<.23)continue;
            auto Sample=GC->GetCurrentTransforms();
            bool Still=Sample.Num()==P.Sample.Num();
            for(int J=0;Still&&J<Sample.Num();++J)if(J!=P.Root)
                Still=Sample[J].GetLocation().Equals(P.Sample[J].GetLocation(),1.5)&&
                      Sample[J].GetRotation().Equals(P.Sample[J].GetRotation(),.02);
            P.Still=Still?P.Still+P.Age-P.SampleTime:0.;
            if(P.Still>.45){Retire(I);continue;}
            P.Sample=MoveTemp(Sample);
            P.SampleTime=P.Age;
            continue;
        }
        auto& S=Stats[int(Shape.bSteel)];
        if(!P.bApplied&&GC->IsPhysicsStateCreated()&&P.Root!=INDEX_NONE)
        {
            P.Before=GC->GetCurrentTransforms();
            if(P.Before.Num()<3)continue;
            P.bApplied=true;
            ++S.Applied;
            const float Reach=float(FVector::Distance(GC->GetComponentLocation(),P.Impact)+
                                    (Shape.Size*GC->GetComponentScale()).Size());
            GC->ApplyExternalStrain(P.Root,P.Impact,Reach,1,1.f,100000.f);
            // Chaos applies these only to children whose external strain
            // already meets the breaking threshold on the physics thread.
            GC->ApplyBreakingLinearVelocity(P.Root,P.Velocity);
            GC->ApplyBreakingAngularVelocity(P.Root,P.Spin);
        }
        if(!P.bApplied||P.bProven||!P.Events||!GC->IsRootBroken())continue;
        const auto Now=GC->GetCurrentTransforms();
        if(Now.Num()!=P.Before.Num())continue;
        // Rigid motion cannot change the separation between two child COMs.
        double Delta=0.;
        for(int32 A=0;A<Now.Num();++A)if(A!=P.Root)
            for(int32 B=0;B<A;++B)if(B!=P.Root)
            {
                const double D0=FVector::Distance(P.Before[A].GetLocation(),P.Before[B].GetLocation());
                const double D1=FVector::Distance(Now[A].GetLocation(),Now[B].GetLocation());
                Delta=FMath::Max(Delta,FMath::Abs(D1-D0));
            }
        if(Delta>1.)
        {
            P.bProven=true;
            ++S.Proven;
            UE_LOG(LogTemp,Display,TEXT("Canton Chaos break asset=%s events=%d rootBroken=1 children=%d separationCM=%.2f"),
                   Shape.Name,P.Events,Now.Num()-1,Delta);
            P.Sample=Now;
            P.SampleTime=P.Age;
        }
    }
    Rubble->Tick(Dt);
}

void UCantonBreakField::Report(AActor& Owner,bool bTower)
{
    const auto* Field=Prepare(Owner);
    const auto& S=Field->Stats[int(bTower)];
    const auto& R=*Field->Rubble;
    UE_LOG(LogTemp,Display,TEXT("Canton fracture occupancy concretePerFamily=%d steelPerFamily=%d"),
           Field->PeakConcrete,Field->PeakSteel);
    const auto& Plates=R.Counts;
    UE_LOG(LogTemp,Display,TEXT("Canton pile stacked=%d supportLost=%d airRehit=%d recuts=%d asphaltHits=%d bearingFaces=%d submerged=%d soilContacts=%d"),
        R.Stacked,R.StackLoss,R.AirHits,R.Recuts,R.RoadImpacts,R.PileIds.Num(),R.Submerged,R.SoilContacts);
    UE_LOG(LogTemp,Display,TEXT("Canton substrate confirmed=%d reused=%d inclined=%d"),
        R.SoilConfirmed,R.SoilReused,R.SlopeSeats);
    int32 ExpectedCover=0,Probes=0,Blocked=0,ShadowGroups=0,ShadowPieces=0;
    for(const auto& Entry:R.Settled)if(!Entry.Value.Resting.IsEmpty())
    {
        const auto& Group=Entry.Value;
        if(Group.Mesh.IsValid()&&Group.Mesh->CastShadow)
        {
            ++ShadowGroups;
            ShadowPieces+=R.CountVisible(Group);
        }
        if(!Group.Cover)continue;
        ExpectedCover+=Group.Resting.Num();
        constexpr int32 Span=FCantonRubble::FBatch::PageSize;
        for(int32 Start=0;Start<Group.Resting.Num();Start+=Span)
        {
            const auto& Plate=Group.Resting[Start];
            const FVector Ray=Plate.Q.GetAxisZ()*(Plate.Half.Z+12.);
            FHitResult Hit;
            FCollisionQueryParams Query(SCENE_QUERY_STAT(CantonSlabProbe),true);
            ++Probes;
            auto* Body=Group.Pages[Start/Span].Body.Get();
            if(Body->LineTraceComponent(Hit,Plate.P+Ray,Plate.P-Ray,Query))++Blocked;
        }
    }
    UE_LOG(LogTemp,Display,TEXT("Canton trajectory traces=%lld serialChecks=%lld disagreements=%lld cornerChecks=%lld badCorners=%lld"),
        R.Traced,R.Audited,R.Disagreed,R.AuditedCorners,R.BadCorners);
    UE_LOG(LogTemp,Display,TEXT("Canton collider pages span=%d rebuilt=%d retained=%d"),
        FCantonRubble::FBatch::PageSize,R.RecookedPieces,R.KeptPieces);
    const bool Support=R.Disagreed==0&&R.BadCorners==0&&R.Covers==ExpectedCover&&Probes==Blocked;
    UE_LOG(LogTemp,Display,TEXT("Canton resting stone shadow batches=%d pieces=%d"),ShadowGroups,ShadowPieces);
    const bool Complete=R.Published==R.Sent&&R.Published==R.Sleeping+R.Mobile.Num()&&Support&&
        Plates.Requested==Plates.Physical+Plates.Proxy&&Plates.Active+Plates.Retired==Plates.Physical;
    UE_LOG(LogTemp,Display,TEXT("Canton support checks=%d unsupported=%d covers=%d expected=%d probes=%d blocked=%d pass=%d"),
        R.Checks,R.Unsupported,R.Covers,ExpectedCover,Probes,Blocked,Support);
    UE_LOG(LogTemp,Display,TEXT("Canton rubble submitted=%d published=%d sleeping=%d moving=%d peakMoving=%d cladding=%d plates=%d live=%d retired=%d reused=%d updates=%d peakMs=%.3f revived=%d pass=%d"),
           R.Sent,R.Published,R.Sleeping,R.Mobile.Num(),R.PeakMoving,R.Cladding,Plates.Requested,Plates.Active,Plates.Retired,Plates.Reused,R.Updates,R.PeakMs,R.Revived,Complete);
    UE_LOG(LogTemp,Display,TEXT("Canton fracture trial target=%s requested=%d applied=%d events=%d separated=%d proxy=%d retired=%d pass=%d"),
           bTower?TEXT("tower"):TEXT("service"),S.Requested,S.Applied,S.Events,S.Proven,S.Proxy,S.Retired,
           Complete&&S.Applied>0&&S.Applied+S.Proxy==S.Requested&&S.Events>0&&S.Proven>0);
}
