// Packed by Tools/Pearl/MakeTraffic.py. Metres authoring, centimetres in Chaos.
namespace CantonStreet
{
    // Mesh CCD cannot see a freshly cut surface until collision cooking
    // completes. Intersect the body's last step with the same solid/void
    // intervals that determine real weapon contacts, including tunnel roofs.
    static void SweepBody(ACantonPlaza& City,UBoxComponent& Body,FVector& Previous,int32& Contacts)
    {
        const FVector Now=Body.GetComponentLocation();
        const FVector Move=Now-Previous;
        FVector Contact,Normal;
        // The first step can already crush a car, before any excavation.
        // Sweep the uncut substrate too. Otherwise the first cut starts
        // with an invalid, already buried previous sample.
        if(Move.SizeSquared()>.0001&&
           CantonCave::SweepSoil(City,Previous,Now,Contact,Normal)&&Normal.Dot(Move)<0.)
        {
            const FVector V=Body.GetPhysicsLinearVelocity();
            const double Inward=FMath::Min(0.,V.Dot(Normal));
            // Keep the inscribed sphere on the free side. The solver still
            // handles contact at the corners, rotation and friction.
            const double Skin=Body.GetScaledBoxExtent().GetMin();
            const FVector Safe=Contact+Normal*Skin;
            Body.SetWorldLocation(Safe,false,nullptr,ETeleportType::TeleportPhysics);
            Body.SetPhysicsLinearVelocity(V-Normal*Inward*1.09);
            ++Contacts;
        }
        Previous=Body.GetComponentLocation();
    }

    struct FTrafficPanel
    {
        TArray<FVector> V,N;
        TArray<FVector2D> Surface;
        TArray<FColor> Color;
        TArray<int32> Id,Enamel;
        bool Read(FMemoryReader& R)
        {
            int32 Count=0;
            R<<Count;
            if(Count<=0||Count>20000||R.TotalSize()-R.Tell()<69LL*Count)return false;
            for(int J=0;J<Count;++J)
            {
                float Coat[5];uint8 Painted;
                FVector3f Normal;
                R.Serialize(Coat,20);R<<Painted;R.Serialize(&Normal,12);
                for(int Corner=0;Corner<3;Corner++)
                {
                    FVector3f P;
                    R.Serialize(&P,12);
                    Id.Add(V.Add(FVector(P)));
                    N.Add(FVector(Normal));
                    Surface.Add(FVector2D(Coat[3],Coat[4]));
                    if(Painted)Enamel.Add(Color.Num());
                    Color.Add(FLinearColor(Coat[0],Coat[1],Coat[2]).ToFColor(false));
                }
            }
            return !R.IsError();
        }
    };

    struct FParked
    {
        UBoxComponent* Body;
        UProceduralMeshComponent* Model;
        FVector Origin,Previous;
        bool bDented=false;
        bool bCrushed=false;
        bool bSlide=false;
        double MaxTravel=0,DeepestBurial=0;
        double InitialHeight=0;
        double HitSpeed=0;

        void Dent(FVector WorldPoint,double Energy)
        {
            const bool Crush=Energy>.65;
            if(bCrushed||(bDented&&!Crush))return;
            bDented=true;
            bCrushed=Crush;
            const FVector Local=Model->GetComponentTransform().InverseTransformPosition(WorldPoint);
            // Darken broken glazing, buckle thin roof and bonnet skins, keep the floor pan.
            for(int Section=0;Section<2;++Section)
            {
                FProcMeshSection* Panel=Model->GetProcMeshSection(Section);
                if(!Panel)continue;
                TArray<FVector> V;
                TArray<FColor> Tint;
                TArray<FVector> N;
                const auto& Points=Panel->ProcVertexBuffer;
                V.Reserve(Points.Num()); Tint.Reserve(Points.Num());
                for(auto& Vertex:Points)
                {
                    FVector P=Vertex.Position;
                    const double Weight=Crush?.87:.49*FMath::Clamp(1.-FVector::Dist2D(P,Local)*.0016,0.,1.);
                    const double Bend=FMath::Max(P.Z-57.,0.)*Weight;
                    const double Wrinkle=FMath::Sin(P.X*.069+P.Y*.041);
                    P.Z-=Bend*(.87+.11*Wrinkle);
                    P.Y+=Bend*.08*Wrinkle;
                    P.X+=Bend*.071;
                    V.Add(P);
                    auto C=Vertex.Color;
                    const double S=Section?.42:1.-Weight*(.69+.24*Wrinkle);
                    Tint.Emplace(uint8(C.R*S),uint8(C.G*S),uint8(C.B*S),255);
                }
                for(int I=0;I+2<V.Num();I+=3)
                {
                    const FVector Face=FVector::CrossProduct(V[I+2]-V[I],V[I+1]-V[I]).GetSafeNormal();
                    for(int J=0;J<3;J++)N.Add(Face);
                }
                Model->UpdateMeshSection(Section,V,N,{},Tint,{});
            }
            if(Crush)
            {
                FVector Half=Body->GetUnscaledBoxExtent();
                const double Delta=Half.Z-43.;
                const FVector Up=Body->GetUpVector();
                Half.Z=43.;
                Body->SetBoxExtent(Half);
                Body->SetWorldLocation(Body->GetComponentLocation()-Up*Delta,false,nullptr,ETeleportType::TeleportPhysics);
                Model->SetRelativeLocation(FVector(0,0,-Half.Z));
            }
        }
    };
    struct FTraffic
    {
        TArray<FParked> Cars;
        int32 SoilContacts=0;
        void Place(ACantonPlaza& City)
        {
            TArray<uint8> Data;
            auto* Coat=LoadObject<UMaterialInterface>(nullptr,TEXT("/Game/Finish/Materials/M_Traffic.M_Traffic"));
            if(!Coat||!FFileHelper::LoadFileToArray(Data,*(FPaths::ProjectContentDir()/TEXT("Fabrication/Traffic.bin")))||
                Data.Num()<4||FMemory::Memcmp(Data.GetData(),"CAB1",4))
            {UE_LOG(LogTemp,Error,TEXT("Canton traffic input missing"));return;}
            FMemoryReader Reader(Data);
            Reader.Seek(4);
            FTrafficPanel Models[3][2];
            for(auto& Car:Models)for(auto& Panel:Car)if(!Panel.Read(Reader))
            {UE_LOG(LogTemp,Error,TEXT("Canton traffic corrupt panel"));return;}
            if(!Reader.AtEnd()){UE_LOG(LogTemp,Error,TEXT("Unexpected traffic data"));return;}
            constexpr double Heights[]={166,173,225};
            constexpr double Lengths[]={236,230,256};
            static const FColor Paints[]={FColor(8,94,64),FColor(182,191,198),FColor(158,148,121),
                FColor(8,12,17),FColor(15,34,58),FColor(143,19,13),FColor(108,116,123)};
            struct FSpace { double X,Y,Yaw;int Model,Paint; };
            // Park parallel to the curb. Keep the three crossings and the actual
            // traffic lanes on the approach to the junction free of parked cars.
            const FSpace Row[]={
                {-51,13.42,1,1,1},{-43.85,13.43,-1,1,3},{-30.4,13.57,0,2,2},
                {-21.7,13.60,-2,0,0},{-12.4,13.57,0,1,4},{-5.7,13.60,2,0,0},
                {19,13.36,0,2,1},{32,13.55,1,1,3},{40,13.67,2,1,5},{50,13.43,0,0,0},
                {68,13.55,1,2,6},{-46,-13.62,180,0,0},{-34,-13.47,178,1,5},
                {-26,-13.61,180,2,1},{-12.5,-13.58,179,1,6},{-5.4,-13.46,181,1,1},
                {17,-13.54,180,1,4},{26.5,-13.46,183,0,0},{42.5,-13.5,180,2,2},
                {49,-13.6,180,1,3},{71,-13.6,179,1,1}
            };
            for(const FSpace& Slot:Row)
            {
                const int K=Slot.Model;
                const double H=Heights[K]*.5;
                FVector Origin(Slot.X*100.,32800.+Slot.Y*100.,0.);
                Origin.Z=City.Grade(Origin)+H+2.;
                auto* Body=NewObject<UBoxComponent>(&City);
                Body->InitBoxExtent(FVector(Lengths[K]-5.,93.,H));
                Body->SetWorldLocationAndRotation(Origin,FRotator(0,Slot.Yaw,0));
                Body->SetMobility(EComponentMobility::Movable);
                Body->SetCollisionProfileName(TEXT("PhysicsActor"));
                Body->SetCollisionResponseToChannel(ECC_Visibility,ECR_Block);
                Body->SetNotifyRigidBodyCollision(true);
                Body->ComponentTags.Add(TEXT("CantonVehicle"));
                Body->SetUseCCD(true);
                Body->RegisterComponent();
                auto* Model=NewObject<UProceduralMeshComponent>(&City);
                Model->SetMobility(EComponentMobility::Movable);
                Model->SetCollisionEnabled(ECollisionEnabled::NoCollision);
                Model->SetupAttachment(Body);
                Model->SetRelativeLocation(FVector(0,0,-H));
                Model->RegisterComponent();
                for(int J=0;J<2;J++)
                {
                    auto& Panel=Models[K][J];
                    for(int Id:Panel.Enamel)Panel.Color[Id]=Paints[Slot.Paint];
                    Model->CreateMeshSection(J,Panel.V,Panel.Id,Panel.N,Panel.Surface,Panel.Color,{},false);
                    Model->SetMaterial(J,Coat);
                }
                Body->SetMassOverrideInKg(NAME_None,K==2?2430.f:K==1?1880.f:1610.f,true);
                Body->SetAngularDamping(1.05f);
                Body->SetLinearDamping(.34f);
                Body->SetSimulatePhysics(true);
                Body->SetMaxDepenetrationVelocity(NAME_None,235.f);
                FParked& Car=Cars.AddDefaulted_GetRef();
                Car.Body=Body;Car.Model=Model;Car.Origin=Car.Previous=Origin;Car.InitialHeight=H;
            }
            UE_LOG(LogTemp,Display,TEXT("Canton traffic parked=%d"),Cars.Num());
        }
        void Pressure(ACantonPlaza& City,FVector At,double Radius)
        {
            for(auto& Car:Cars)
            {
                const FVector Pos=Car.Body->GetComponentLocation();
                const FVector D=Pos-At;
                const double Power=1.-D.Size()/(Radius*1.45+150.);
                if(Power<=0.||City.SoilBlocks(At+FVector(0,0,15.),Pos))continue;
                const double Gain=Power*Power*2460.*1700./FMath::Max(Car.Body->GetMass(),900.f);
                if(Power>.24)Car.Dent(At,Power);
                Car.Body->AddImpulse((D.GetSafeNormal2D()+FVector(0,0,FMath::Clamp(.47+.46*D.GetSafeNormal().Z,.18,.85)))*Gain,NAME_None,true);
                Car.Body->AddAngularImpulseInRadians(FVector::CrossProduct(FVector::UpVector,D.GetSafeNormal2D())*(Gain*.004),NAME_None,true);
                UE_LOG(LogTemp,Display,TEXT("Traffic impulse power=%.3f deltaCm=%.1f crushed=%d"),Power,Gain,Car.bCrushed);
            }
        }
        void Step(ACantonPlaza& City)
        {
            for(auto& Car:Cars)
            {
                const FVector Pos=Car.Body->GetComponentLocation();
                SweepBody(City,*Car.Body,Car.Previous,SoilContacts);
                Car.MaxTravel=FMath::Max(Car.MaxTravel,(Car.Previous-Car.Origin).Size());
                if(Car.Previous.Z<City.Grade(Car.Previous))
                {
                    // A centre in a real opening has a floor below it.
                    // Sample the current void interval, not street height.
                    const double Depth=City.FloorBelow(Car.Previous)-Car.Previous.Z;
                    if(Depth>Car.DeepestBurial)Car.DeepestBurial=Depth;
                }
                if(!Car.bSlide&&City.Ground(Pos)<Pos.Z-Car.InitialHeight-120.)
                {
                    Car.bSlide=true;
                    Car.Body->WakeAllRigidBodies();
                }
                if(Car.HitSpeed>330.)Car.Dent(Pos,Car.HitSpeed/1270.);
                Car.HitSpeed=0;
            }
        }
    };
}
