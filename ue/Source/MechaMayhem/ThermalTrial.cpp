#include "CantonBattle.h"
#if !UE_BUILD_SHIPPING
#include "CantonArena.h"
#include "Camera/CameraComponent.h"
#include "ProceduralMeshComponent.h"
#include "Misc/Paths.h"
#include "UnrealClient.h"

namespace
{
// Interrogate the actual draw mesh, including any accidental extra sections.
bool FloorOnly(ACantonPlaza* Plaza)
{
    using namespace CantonArena;
    auto* Mesh=Plaza->FindComponentByTag<UProceduralMeshComponent>(TEXT("CantonMagma"));
    if(!Mesh||!Mesh->IsVisible()||Mesh->GetNumSections()!=1||Mesh->GetCollisionEnabled()!=ECollisionEnabled::NoCollision)return false;
    auto* Section=Mesh->GetProcMeshSection(0);
    if(!Section||!Section->bSectionVisible||Section->ProcIndexBuffer.Num()!=6)return false;
    double Area=0.;
    FVector V[3];
    for(int32 I=0;I<Section->ProcIndexBuffer.Num();++I)
    {
        const FVector P=Mesh->GetComponentTransform().TransformPosition(Section->ProcVertexBuffer[Section->ProcIndexBuffer[I]].Position);
        if(FMath::Abs(P.Z-Lava)>.01||Margin(P)<-.01)return false;
        V[I%3]=P;
        if(I%3==2)Area+=.5*FMath::Abs((V[1]-V[0]).Cross(V[2]-V[0]).Z);
    }
    return FMath::Abs(Area-double(East-West)*(South-North))<1.;
}
}

void ACantonPilot::ThermalTrial(APlayerController* PC,float Old,bool Shaft)
{
    auto At=[&](float T){return Old<T&&TestClock>=T;};
    auto Snap=[&](float T,const TCHAR* Name)
    {
        if(At(T)&&FParse::Param(FCommandLine::Get(),TEXT("TrialStills")))
            FScreenshotRequest::RequestScreenshot(FPaths::ProjectSavedDir()/TEXT("Screenshots")/(FString(Name)+TEXT(".png")),false,false);
    };
    auto* Unit=Shaft?static_cast<AMechPawn*>(this):Battle->Rival.Get();
    auto& F=Unit->Frame();
    auto HP=[&](FName Name){return F.Sections.FindChecked(Name).HP;};
    auto Probe=[&](const TCHAR* Label,bool OK)
    {
        UE_LOG(LogTemp,Display,TEXT("Heat probe %s pass=%d t=%.2f base=%s footL=%.2f legL=%.2f footR=%.2f legR=%.2f core=%.2f zones=%d"),
            Label,OK,TestClock,*F.Base.ToCompactString(),HP("FootL"),HP("LegL"),HP("FootR"),HP("LegR"),F.Hull(),Unit->Immersions.Num());
    };
    if(At(2.7f))
    {
        const bool Bounds=CantonArena::Inside({-11717,4076,0})&&
            CantonArena::Inside({CantonArena::West,CantonArena::North,CantonArena::Lava+1})&&
            !CantonArena::Inside({CantonArena::West-1,0,0})&&!CantonArena::Inside({CantonArena::East+1,0,0})&&
            !CantonArena::Inside({0,CantonArena::North-1,0})&&!CantonArena::Inside({0,CantonArena::South+1,0})&&
            !CantonArena::Inside({0,0,CantonArena::Lava});
        UE_LOG(LogTemp,Display,TEXT("Arena limits pass=%d"),Bounds);
        if(Shaft)
        {
            F.Base=FVector(17300,25700,-3600);
            for(int Z=0;Z>=CantonArena::Lava;Z-=2400)Plaza->Excavate(FVector(17300,25700,Z),2860);
        }
        else
        {
            Probe(TEXT("floor-only"),FloorOnly(Plaza));
            // A deep north-bank R16 plateau distinguishes the actual field
            // from the -5.10 m grade of the adjacent plaza edge.
            Probe(TEXT("outer-grade"),FMath::Abs(Plaza->Grade({-17066.67,-24577.78,0})+1500.f)<1.f);
            F.Yaw=90;
            F.Base=FVector(CantonArena::East+2771,8600,0);
            F.Base.Z=Plaza->Grade(F.Base);
            F.bAnchored=false;
        }
    }
    if(!Shaft)
    {
        // The probe moves a real, posed chassis. Only the right ankle target
        // is raised, leaving both IK chains and all contact triangles live.
        static double RightAnkle=0;
        if(At(3.05f))
        {
            Probe(TEXT("surface-safe"),CantonArena::Margin(F.Base)<0&&FMath::Abs(F.Base.Z-Plaza->Grade(F.Base))<1.&&
                Unit->DownSpeed==0&&Unit->Immersions.IsEmpty()&&Unit->PlateHeat.IsEmpty()&&
                F.Health("FootL")==1&&F.Health("FootR")==1&&F.Hull()==100&&!Battle->bEnded);
            F.Base.X=CantonArena::East-3200;
            F.bAnchored=false;
        }
        if(At(3.35f))
        {
            Probe(TEXT("return-safe"),CantonArena::Inside(F.Base)&&FMath::Abs(F.Base.Z-Plaza->Grade(F.Base))<1.&&
                Unit->DownSpeed==0&&Unit->Immersions.IsEmpty()&&F.Hull()==100);
            for(int Z=0;Z>=CantonArena::Lava;Z-=2400)Plaza->Excavate(FVector(17300,25700,Z),3250);
            F.Base=FVector(17300,25700,CantonArena::Lava+750);
            RightAnkle=F.Parts.FindChecked("FootR").Offset.Z;
            F.Parts.FindChecked("FootR").Offset.Z+=730;
            F.bAnchored=false;
        }
        if(TestClock>=3.35f&&TestClock<8.25f)
        {
            // The seated left shin guard reaches to about 1.3 m above
            // the sole. A 1.55 m dip submerged two plates. Immerse just
            // the tread, leaving clearance for the live ankle solver.
            constexpr double SoleDipCm=55.;
            const bool Clear=TestClock>=4.35f&&TestClock<5.35f;
            F.Base.Z=CantonArena::Lava+(Clear?750.:-SoleDipCm);
            F.bAnchored=false;
            Unit->DownSpeed=0;
        }
        if(TestClock>=2.72f)
        {
            bFractureCamera=true;
            const bool Below=TestClock>=3.35f;
            FVector Center=F.Base;
            Center.Z=Below?FMath::Max(double(CantonArena::Lava)+130.,F.Base.Z+1450.):F.Base.Z+600.;
            const FVector Pivot=Center+FVector(0,0,4100.);
            const FVector Eye=Below?Plaza->TunnelEye(Pivot,Pivot+FVector(1870,1680,0)):Center+FVector(-1850,4130,1580);
            Lens->SetWorldLocationAndRotation(Eye,(Center-Eye).Rotation());
            Lens->SetFieldOfView(85);
        }
        static float Hot=0,Retreated=0,HeatAtExit=0;
        if(At(3.85f))
        {
            Hot=HP("FootL");
            Probe(TEXT("one-foot"),Hot>0&&F.Health("FootL")<1&&F.Health("CalfL")==1&&F.Health("FootR")==1&&
                F.Health("CalfR")==1&&F.Hull()==100&&Unit->Immersions.Num()==1&&
                Unit->Immersions.Contains("FootL")&&!Battle->bEnded);
        }
        if(At(4.35f))
        {
            const auto* Plate=Unit->PlateHeat.Find("FootL");
            HeatAtExit=Plate?Plate->Temperature:0.f;
            Probe(TEXT("plate-local"),HeatAtExit>0&&Plate->Oxidation>0&&!Unit->PlateHeat.Contains("FootR")&&
                !Unit->PlateHeat.Contains("CalfL")&&!Unit->PlateHeat.Contains("CalfR"));
            Probe(TEXT("continuous"),HP("FootL")<Hot&&HP("FootL")>0&&F.Hull()==100);
            F.bAnchored=false;
        }
        if(At(4.65f))Retreated=HP("FootL");
        if(At(5.35f))
        {
            const auto* Plate=Unit->PlateHeat.Find("FootL");
            Probe(TEXT("cooling"),Plate&&Plate->Temperature<HeatAtExit&&Plate->Temperature>0&&Plate->Oxidation>0);
            Probe(TEXT("withdraw"),Unit->Immersions.IsEmpty()&&Retreated==HP("FootL")&&Retreated>0&&F.Hull()==100);
            F.bAnchored=false;
        }
        if(At(8.25f))
        {
            Probe(TEXT("foot-loss"),F.Parts.FindChecked("FootL").Detached&&F.Health("CalfL")==1&&
                F.Health("FootR")==1&&F.Health("CalfR")==1&&F.Hull()==100&&
                Unit->Drive->Legs()==1&&!Battle->bEnded);
            F.Parts.FindChecked("FootR").Offset.Z=RightAnkle;
        }
        Snap(4.1f,TEXT("RimFoot"));
        Snap(7.95f,TEXT("RimLoss"));
        Snap(9.45f,TEXT("RimBurn"));
    }
    else
    {
        if(At(7.55f))Probe(TEXT("above"),Unit->DownSpeed>0&&!F.bAnchored&&F.FreeFoot<0&&
            F.Health("FootR")==1&&F.Health("FootL")==1&&F.Hull()==100);
        if(At(8.9f))Probe(TEXT("sinking"),F.Base.Z<CantonArena::Lava&&!F.bAnchored&&F.FreeFoot<0&&
            Unit->Immersions.Contains("FootL")&&Unit->Immersions.Contains("FootR")&&
            F.Health("FootL")<1&&F.Health("FootR")<1&&F.Hull()==100&&!Battle->bEnded);
        Snap(7.68f,TEXT("MagmaShaft"));
        Snap(8.85f,TEXT("MagmaBurn"));
        Snap(10.5f,TEXT("MagmaSinking"));
    }
    // The falling and single-foot fixtures differ in approach time. Check the
    // exposure interval instead of assuming the same arrival time.
    if(const auto* Core=Unit->Immersions.Find("Body"))
    {
        if(Core->Seconds>=1.f&&Core->PreviousSeconds<1.f)
            Probe(TEXT("core-heat"),F.Hull()>0&&F.Hull()<100&&!Battle->bEnded);
    }
    Snap(20.f,Shaft?TEXT("MagmaResult"):TEXT("RimResult"));
    if(At(21.f))
    {
        Probe(TEXT("core-failure"),Battle->bEnded&&Battle->MagmaVictim==(Shaft?0:1)&&F.Hull()==0&&
            (Shaft?Battle->Rival->Frame():Frame()).Hull()>0);
        PC->ConsoleCommand(TEXT("quit"));
    }
}
#endif
