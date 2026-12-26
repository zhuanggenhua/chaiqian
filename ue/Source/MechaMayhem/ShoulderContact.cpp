#include "CantonBattle.h"
#include "Components/StaticMeshComponent.h"
#include "Engine/World.h"
#include "Camera/CameraComponent.h"
#include "ProceduralMeshComponent.h"

// Track the two live upper-arm sockets after IK. Pairwise distance is swept
// in relative space, including when only the opposing controller is moving.
void ACantonPilot::ShoulderContacts(float Dt)
{
    auto& A=Frame();
    auto& E=Battle->Rival->Frame();
    FCombatFrame* Units[]={&A,&E};
    const FName Joint[]={"UpperL","UpperR"};
    FVector Now[2][2],Delta[2][2];
    bool Valid[2][2]={};
    for(int32 u=0;u<2;++u)for(int32 i=0;i<2;++i)
    {
        auto& F=*Units[u];
        auto& Track=Shoulders[u][i];
        const auto& Part=F.Parts.FindChecked(Joint[i]);
        Track.ScrapeDelay=FMath::Max(0.f,Track.ScrapeDelay-Dt);
        const bool Live=!Drilling&&!Battle->bEnded&&!Part.Detached&&F.Fall<=0;
        const FVector P=Part.Mesh->GetComponentLocation();
        Now[u][i]=P;
        Delta[u][i]=P-Track.Previous;
        Valid[u][i]=Live&&Track.Active&&Delta[u][i].SizeSquared()<FMath::Square(3200.);
        Track.Previous=P;
        Track.Active=Live;
        if(!Valid[u][i]||Track.ScrapeDelay>0||Delta[u][i].Size()<35.*Dt)continue;
        FCollisionQueryParams Query(SCENE_QUERY_STAT(ShoulderScrape),true,this);
        Query.AddIgnoredActor(Battle->Rival);
        FHitResult Hit;
        if(!GetWorld()->SweepSingleByChannel(Hit,P-Delta[u][i],P,FQuat::Identity,ECC_Visibility,FCollisionShape::MakeSphere(805*F.Scale),Query))continue;
        if(Hit.GetComponent()==Barrier.Get())continue;
        const FVector At=Hit.bStartPenetrating?P-Hit.Normal*650*F.Scale:Hit.ImpactPoint;
        if(!Plaza->Fracture(At,1060*F.Scale,ACantonPlaza::ELoad::Chassis))continue;
        Track.ScrapeDelay=.19f;
        F.Twist=i?-4:4;
        Scar(F.Parts.FindChecked(Joint[i]),At,350);
        Debris(At,Hit.ImpactNormal,540,true);
        Puff(At,-Delta[u][i].GetSafeNormal(),1570,.84f);
        Cue(Sfx::Rattle,.32f,.85f,At);
        Shock=FMath::Max(Shock,.47f);
        UE_LOG(LogTemp,Display,TEXT("Shoulder scrape unit=%d side=%d"),u,i);
    }
    // Use the same stepped silhouette as the web ram test. Both pawns
    // sample their own path, including externally driven knockback.
    for(int32 u=0;u<2;++u)
    {
        auto& F=*Units[u];
        auto& Path=Paths[u];
        const FVector Travel=F.Base-Path.Previous;
        const bool Moving=Path.Active&&Travel.Size2D()>Dt*70.&&Travel.Size2D()<3000.;
        Path.Previous=F.Base;
        Path.Active=!(u==0&&Drilling)&&!Battle->bEnded&&F.Fall<=0;
        Path.ScrapeDelay-=Dt;
        if(!Moving||!Path.Active||Path.ScrapeDelay>0)continue;
        const double Scale=864.*F.Scale;
        const bool ArmsLive=F.Health("UpperL")>0||F.Health("UpperR")>0;
        const double Radius[]={1.46,1.55,ArmsLive?2.21:1.54,1.23};
        const double Height[]={1.37,3.38,5.56,7.32};
        int32 Cuts=0;
        FVector Center=FVector::ZeroVector;
        for(int32 k=0;k<4;++k)
        {
            if(k==3&&F.Health("Skull")<=0)continue;
            const FVector At=F.Base+FVector(0,0,Height[k]*Scale);
            if(!Plaza->Fracture(At,Radius[k]*Scale,ACantonPlaza::ELoad::Chassis))continue;
            ++Cuts;
            Center+=At;
        }
        Path.ScrapeDelay=Cuts?.17f:.055f;
        if(!Cuts)continue;
        const FVector Dir=Travel.GetSafeNormal2D();
        const FVector Point=Center/Cuts+Dir*(1.24*Scale);
        Debris(Point,-Dir,660+110*Cuts,false);
        Shock=FMath::Max(Shock,.42f+.14f*Cuts);
        Freeze=FMath::Max(Freeze,.018f+.008f*Cuts);
        UE_LOG(LogTemp,Display,TEXT("Chassis breach unit=%d bands=%d"),u,Cuts);
    }
    const double Reach=(A.Scale+E.Scale)*915.;
    for(int i=0;i<2;++i)for(int j=0;j<2;++j)
    {
        bool& Held=Touching[i][j];
        if(!Valid[0][i]||!Valid[1][j]){Held=false;continue;}
        const FVector D=Now[1][j]-Now[0][i];
        const FVector Step=Delta[1][j]-Delta[0][i];
        const FVector Prev=D-Step;
        if(Held)
        {
            // Torso roll and the impulse itself can separate the sockets briefly.
            // Rearm only outside the combined shoulder envelopes.
            if(D.Size()>Reach+650.&&FVector::Dist2D(A.Base,E.Base)>Reach+
                A.Parts.FindChecked(Joint[i]).Offset.Size2D()*A.Scale+
                E.Parts.FindChecked(Joint[j]).Offset.Size2D()*E.Scale+450.)Held=false;
            continue;
        }
        const double T=FMath::Clamp(-Prev.Dot(Step)/FMath::Max(.0001,Step.SizeSquared()),0.,1.);
        if((Prev+T*Step).SizeSquared()>Reach*Reach)continue;
        const FVector Normal=Prev.GetSafeNormal2D();
        const double Approach=-Normal.Dot(Step)/FMath::Max(.001f,Dt);
        if(Approach<95.)continue;
        Held=true;
        const FVector At=Now[0][i]+D*(A.Scale/(A.Scale+E.Scale));
        const float Energy=FMath::Clamp(float(Approach/1600.),.18f,1.f);
        const double Ratio=FMath::Clamp(double(Arms->Build.Mass)/FMath::Max(1,Battle->Rival->Arms->Build.Mass),.52,1.55);
        const FVector Axis=(E.Base-A.Base).GetSafeNormal2D();
        const FVector Impulse=(Normal*.64+Axis*.36).GetSafeNormal2D()*(1160.*Energy);
        E.Momentum=(E.Momentum+Impulse*Ratio).GetClampedToMaxSize(1850.);
        A.Momentum=(A.Momentum-Impulse*.58/Ratio).GetClampedToMaxSize(1450.);
        A.Twist=(i?-1:1)*Energy*10;
        E.Twist=(j?-1:1)*Energy*11;
        Scar(A.Parts.FindChecked(Joint[i]),At,410*Energy);
        Scar(E.Parts.FindChecked(Joint[j]),At,410*Energy);
        const FVector Vent=(FVector::CrossProduct(Normal,FVector::UpVector)*
            (FVector::CrossProduct(Normal,FVector::UpVector).Dot(Lens->GetComponentLocation()-At)>0?1.:-1.)+FVector::UpVector*.55).GetSafeNormal();
        const FVector Edge=At+Vent*(850.*A.Scale);
        Debris(Edge,Vent,460+360*Energy,true);
        // Fast grazing trails clear the pauldrons, then fall under gravity.
        if(Arcs.Num()>1)for(int k=0;k<(bReduced?5:27);++k)
        {
            const FVector Dir=(Vent+FVector::UpVector*FMath::FRandRange(.1f,1.1f)+FMath::VRand()*.48f).GetSafeNormal();
            Arcs[1+SparkCursor++%(Arcs.Num()-1)]={Edge,Dir*(3800.+Energy*FMath::FRandRange(3200.f,8300.f)),0,.43f,false};
        }
        Cue(Sfx::Clash,.24f+.32f*Energy,.89f,At);
        Shock=FMath::Max(Shock,.28f+.64f*Energy);
        if(Energy>.48f)Freeze=FMath::Max(Freeze,.052f*Energy);
        ++ContactCount;
        LastContactSpeed=Approach;
        UE_LOG(LogTemp,Display,TEXT("Shoulder pair=%d/%d speed=%.0f recoil=%.0f impulse=%.0f freeze=%.3f sparks=%d"),i,j,Approach,A.Momentum.Size(),E.Momentum.Size(),Freeze,SparkCursor);
    }
}
