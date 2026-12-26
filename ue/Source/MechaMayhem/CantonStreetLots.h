#pragma once

// UE centimetres. The two floor plates match the baked fracture assets.
namespace CantonStreet
{
    enum class EUse : uint8 { Apartments, Offices, Arcade, Studios };
    struct FLot
    {
        int X, Front, Floors, Facing;
        bool Wide;
        EUse Use;
        double Width() const {return Wide?2600.:1600.;}
        double Depth() const {return Wide?2100.:1100.;}
        int Height(int I,int J) const
        {
            const int Row=Facing<0?J:3-J;
            if(Use==EUse::Apartments)return Floors-(Row==0&&I!=2?2:((Row<=1&&I!=2)||I==0)?1:0);
            if(Use==EUse::Studios)return Floors-(I==0||I==3?2:0);
            if(Use==EUse::Arcade)return Floors-(Row==0?1:(Row==3&&I==3?2:0));
            return Floors-((Row==3||((I==3||I==0)&&Row>=2))?2:0);
        }
    };
    inline constexpr FLot Lots[]={
        {-8300,35600, 7,-1,false,EUse::Studios},
        {-5800,35600,13,-1,true, EUse::Offices},
        {-3200,35600, 6,-1,false,EUse::Arcade},
        { -700,35600,11,-1,true, EUse::Apartments},
        { 1800,35800, 8,-1,false,EUse::Studios},
        { 4400,35600,16,-1,true, EUse::Offices},
        { 7100,35600, 9,-1,false,EUse::Apartments},
        {-8300,30000, 8, 1,false,EUse::Arcade},
        {-4800,29000, 6, 1,false,EUse::Studios},
        { 3600,30000,15, 1,true, EUse::Offices},
        { 6200,30000, 9, 1,false,EUse::Apartments},
        { 8000,29800,12, 1,false,EUse::Studios}
    };

    // UV2.y carries the building palette and the finish detail, independent
    // of fracture material. There are still only four draw sections per mesh.
    enum class EDetail : uint8 { Plain, Tile, Stucco, Fin, Rail, Fan, Blade, Sign, Grille, Shop, Screen, Cornice, RoofMembrane, ProjectingSign };
    static_assert(int(EDetail::ProjectingSign)<16,"Service UV2 packs a four-bit detail into each palette");
    struct FSurface
    {
        int Slot;
        EDetail Detail;
        constexpr FSurface(int InSlot,EDetail InDetail=EDetail::Plain):Slot(InSlot),Detail(InDetail){}
    };
    inline int FacadeCode(const FLot& Lot)
    {
        // The three office parcels read as a flush curtain wall, vertical
        // limestone piers and a south-bank sunshade stack respectively.
        if(Lot.Use==EUse::Offices)return Lot.Facing>0?6:(Lot.X<0?4:5);
        return 1+int(Lot.Use)*3+(FMath::Abs(Lot.X/100)+Lot.Floors+(Lot.Facing<0?1:0))%3;
    }

    // Every sill, canopy, partition and rooftop unit belongs to a structural
    // bay. No second cosmetic building remains when that bay leaves its pier.
    template<class FAdd>
    void FitOut(const FLot& Lot,int I,int J,int K,double DX,double DY,FAdd&& Add)
    {
        constexpr int Stone=0,Glass=1,Office=2,Metal=3;
        const bool Flats=Lot.Use==EUse::Apartments;
        const bool Business=Lot.Use==EUse::Offices;
        const bool Arcade=Lot.Use==EUse::Arcade;
        const bool Roof=K+1==Lot.Height(I,J);
        const int Row=Lot.Facing<0?J:3-J;
        const int Seed=FMath::Abs(Lot.X/100)+11*I+19*J+K*7;
        const double Sign=Lot.Facing;
        const double Side=I<2?-1.:1.;
        // The stair/lift core is separated from the offices by a real central
        // corridor. Stagger door reveals so a breach exposes several rooms.
        if((I==1||I==2)&&Row<3)
        {
            const double Back=-Sign;
            const double Door=Side*(DX*.5-56.);
            Add({-Side*55,Back*DY*.455,163},{DX-110,14,326},Stone,50);
            Add({Door,Back*DY*.455,286},{110,14,80},Stone,31);
            if(Row==2)
            {
                Add({-Side*(DX*.5-12),0,163},{21,DY-18,326},Stone,63);
                Add({-Side*79,Back*(DY*.455-12),118},{114,9,236},Metal,32);
            }
        }
        if((K>0||Row>0)&&((I+J+K)%3==0||Row==0))
        {
            // Desks, storage units and worktops are inside the glass line.
            const double U=Side*(DX*.5-88.);
            Add({U,0,46},{114,67,92},Seed%3==0?Stone:Metal,24);
            Add({U,0,96},{126,78,8},Stone,20);
            if(Business)Add({U,20,124},{62,10,46},Metal,12);
        }
        for(int Axis=0;Axis<2;++Axis)for(int Dir:{-1,1})
        {
            const int X=I+(Axis?0:Dir),Y=J+(Axis?Dir:0);
            const bool Outside=X<0||Y<0||X>=4||Y>=4;
            const int Next=Outside?0:Lot.Height(X,Y);
            if(Next>K&&!Roof)continue;
            const double W=Axis?DX:DY;
            const double Edge=(Axis?DY:DX)*.5;
            const FVector Out=Axis?FVector(0,Dir,0):FVector(Dir,0,0);
            const FVector Along=Axis?FVector::ForwardVector:FVector::RightVector;
            auto Strip=[&](double U,double Offset,double H,double Width,double Depth,double Height,FSurface Mat,float HP)
            {
                Add(Out*(Edge+Offset)+Along*U+FVector(0,0,H),
                    Axis?FVector(Width,Depth,Height):FVector(Depth,Width,Height),Mat,HP);
            };
            if(Roof&&Next<=K)
            {
                Strip(0,-11,394,W-2,20,68,Stone,41);
                Strip(0,-11,431,W,27,7,Metal,19);
            }
            if(Next>K)continue;
            const bool Front=Axis&&Dir==Lot.Facing;
            const bool Lobby=Front&&K==0;
            const bool Entry=Lobby&&I==1;
            const int Style=(FacadeCode(Lot)-1)%3;
            const int Section=Axis?I:J;
            const int Key=Seed+53*Axis+17*Dir;
            const FSurface Brick(Stone,EDetail::Tile), Plaster(Stone,EDetail::Stucco);
            const FSurface Blade(Metal,EDetail::Fin), Cap(Stone,EDetail::Cornice);
            const FSurface Frame(Metal,EDetail::Rail), Vent(Metal,EDetail::Grille);
            const FSurface Wall=Business?Cap:Arcade||Style==1?Brick:Plaster;
            // Blank stairwells and screened plant shafts interrupt the glazing.
            if(!Axis&&(J==(Style==0?2:1))&&(!Business||Dir>0))
            {
                Strip(0,-13,163,W-2,25,326,Wall,78);
                Strip(0,2,180,W*.42,9,142,Vent,29);
                Strip(0,13,104,W*.46,35,10,Cap,31);
                Strip(-W*.39,7,180,12,17,360,Frame,19);
                continue;
            }
            const bool Loggia=Front&&K>0&&((Flats&&(I!=2||Style==0))||(Arcade&&(I==0||I==3)));
            const bool Curtain=Business&&!Lobby;
            const bool Store=Lobby&&!Entry;
            const double Recess=Lobby?(Arcade?92.:51.):Loggia?42.:Curtain?23.:18.;
            const double Sill=Lobby?8.:Loggia?19.:Curtain?(Style==2?55.:32.):88.;
            const double Head=Lobby?254.:Loggia?277.:Curtain?312.:Arcade?265.:252.;
            const double Cheek=Lobby?18.:Curtain?9.:Loggia?22.:W*(Arcade?.17:.133);
            const double Opening=W-2*Cheek;
            const FSurface Pane=Lobby?FSurface(Office,EDetail::Shop):FSurface(Curtain?Office:Glass);
            const double Mid=.5*(Head+Sill);
            const double GlassH=Head-Sill;
            for(int End:{-1,1})
                Strip(End*(W-Cheek)*.5,-Recess*.5,163,Cheek-1,Recess+17,326,Curtain?Blade:Wall,57);
            Strip(0,-.5*Recess,(Head+326)*.5,Opening,Recess+17,326-Head,Curtain?Blade:Wall,48);
            if(Entry)
            {
                const double Leaf=(Opening-176.)*.5;
                for(int Wing:{-1,1})
                {
                    Strip(Wing*(Opening-Leaf)*.5,-Recess,Head*.5,Leaf-4,8,Head,Pane,19);
                    Strip(Wing*90.,-Recess+6,Head*.5,10,21,Head,Frame,35);
                }
            }
            else
            {
                Strip(0,-.5*Recess,Sill*.5,Opening,Recess+15,Sill,Curtain?Blade:Wall,58);
                Strip(0,-Recess,Mid,Opening,8,GlassH,Pane,22);
                const int Divisions=Curtain?(Style==2?3:4):Opening>390.?3:2;
                for(int D=1;D<Divisions;++D)
                    Strip(Opening*(double(D)/Divisions-.5),10-Recess,Mid,7,13,GlassH,Frame,22);
                if(!Curtain)Strip(0,9-Recess,Head-42,Opening,12,6,Frame,19);
            }
            if(Lobby)
            {
                // Low shopfront glass, an uninterrupted entrance and a canopy
                // fascia. Ground footprint <=2.2 m.
                const double Awning=Arcade?212.:Business?165.:117.;
                Strip(0,Awning*.5-9,324,W-1,Awning,12,Blade,44);
                if(!Store)Strip(0,Awning-15,311,W-3,12,26,Frame,28);
                if(Store)
                {
                    // The old fascia was behind a 2 m canopy: even the targets
                    // closest to the pilot had completely hidden storefronts.
                    Strip(0,Awning-6,296,W-13,14,61,{Metal,EDetail::Sign},39);
                    Strip(-W*.39,Awning*.49,297,9,Awning*.86,9,Frame,25);
                    Strip(W*.39,Awning*.49,297,9,Awning*.86,9,Frame,25);
                    Strip(0,-Recess+12,30,Opening-4,24,52,Blade,33);
                    if(Arcade&&I==0)
                        Strip(-W*.42,76,214,12,85,93,{Metal,EDetail::Sign},21);
                }
                else Strip(0,22,284,W-8,32,48,Vent,30);
                if(Arcade)
                {
                    Strip(-W*.5+22,Awning-33,148,38,38,296,Plaster,76);
                    Strip(-W*.5+22,Awning-33,25,48,48,50,Cap,44);
                }
            }
            else if(Loggia)
            {
                const double Projection=Flats?127.:89.;
                Strip(0,Projection*.5-16,6,W-2,Projection+37,16,Cap,62);
                Strip(0,Projection,35,W-2,14,48,Wall,36);
                Strip(0,Projection,111,W-2,9,7,Frame,21);
                for(int Post=0;Post<=3;++Post)
                    Strip((Post/3.-.5)*(W-16),Projection,83,6,7,52,Frame,17);
                Strip(-W*.5+10,Projection*.5,155,17,Projection,310,Wall,48);
                if(I==3||!Flats)Strip(W*.5-10,Projection*.5,59,16,Projection,102,Cap,30);
                if(Key%5<2)
                {
                    Strip(W*.26,Projection*.64,44,88,43,60,Plaster,15);
                    Strip(W*.26,Projection*.64,78,96,48,11,Brick,14);
                }
                if(Flats&&Key%4==1)Strip(0,Projection*.59,258,W-34,8,6,Frame,15);
            }
            else if(Curtain)
            {
                // Three rhythms: flush spandrels, vertical piers or horizontal fins.
                const double Fin=Style==0?19.:Style==1?45.:23.;
                Strip(-W*.5+10,Fin*.5,180,18,Fin,360,Blade,43);
                Strip(0,5,342,W-1,24,34,Blade,37);
                if(Style==1)
                {
                    // Group the two central bays around a double-height
                    // limestone spine. The depth of the return casts a real
                    // shadow on the existing mullions from oblique views.
                    Strip(0,Fin*.5,180,22,Fin,360,Cap,40);
                    if(Section==2)Strip(-W*.5+10,26,180,42,Front?99.:47.,360,Cap,54);
                    if(Front&&K%4==3)Strip(0,37,325,W-1,84,13,Cap,35);
                }
                else if(Style==2)
                {
                    const double Hood=Front?116.:46.;
                    Strip(0,Hood*.5-4,324,W-1,Hood,11,Cap,38);
                    Strip(0,Hood-10,308,W-1,8,21,Blade,26);
                    if(Front)
                    {
                        Strip(0,Hood-18,279,W-1,20,7,Blade,19);
                        for(int Wing:{-1,1})
                            Strip(Wing*W*.33,Hood*.5-11,298,9,Hood-14,47,Frame,27);
                    }
                }
                else if(K%4==3)Strip(0,Front?31.:14.,325,W-1,Front?76.:37.,12,Cap,35);
            }
            else
            {
                Strip(0,8,Sill-3,Opening+23,38,11,Cap,33);
                Strip(0,8,Head+6,Opening+26,Arcade?68.:45.,11,Cap,36);
                if(Arcade)
                {
                    Strip(-W*.5+19,11,166,33,32,331,Cap,38);
                    Strip(-W*.5+19,16,306,49,43,24,Plaster,27);
                }
                else if(Front&&K>0&&Key%4==1)
                    Strip(0,10,166,Opening,7,141,{Metal,EDetail::Screen},20);
            }
            // Blade boards bolt to a single pier and leave with its bay.
            // The lower ends clear the arcade and the balcony rails.
            if(Front&&I==2&&!Business&&K==(Arcade?2:3))
            {
                const double U=-W*.5+19.;
                const double Stand=Loggia?130.:44.;
                const double BoardDepth=Loggia?87.:Arcade?134.:117.;
                Strip(U,Stand+BoardDepth*.5,164,25,BoardDepth,492,{Metal,EDetail::ProjectingSign},37);
                for(int End:{-1,1})
                {
                    Strip(U,Stand*.5,164+End*139.,14,Stand+11,15,Frame,26);
                    Strip(U,Stand+BoardDepth*.5,164+End*248.,31,BoardDepth+5,7,Blade,16);
                }
            }
            if(!Business&&K>0&&!Loggia&&Key%7<3)
            {
                // Split AC case, stamped grille and a side conduit. The fan
                // mask is in the material so it follows the detached unit.
                const double UnitX=(Section%2?-1:1)*(W*.5-63.);
                Strip(UnitX,24,46,92,42,64,{Metal,EDetail::Fan},29);
                Strip(UnitX,24,10,101,49,8,Frame,24);
            }
            if(!Lobby&&!Business&&Section==1&&!Loggia)
                Strip(-W*.5+9,18,180,11,12,360,Frame,21);
        }
        if(Roof&&I>0&&I<3&&Row==2)
        {
            // Lift overruns, plant housings, raised ventilation caps.
            const double W=DX*.81,D=DY*.73,H=I==1?219.:123.;
            Add({0,0,360+H*.5},{W,D,H},I==1?Stone:Metal,65);
            Add({0,0,368+H},{W+22,D+22,16},Metal,40);
            for(int L=0;L<4;++L)
                Add({0,Sign*(D*.5+7),390+L*21.},{W*.8,18,8},Metal,23);
            if(Business)
                for(int U:{-1,1})Add({U*W*.25,0,414+H},{W*.32,D*.7,76},Stone,32);
        }
        if(Roof&&Row==1&&(I==0||I==3)&&(!Arcade||I==0))
        {
            // Service skids with plinths, duct returns and a supply plenum.
            // Use the same breakable envelope as the penthouse above.
            const double BodyX=Business?188.:139.,BodyY=Business?123.:84.;
            const double Height=Business?122.:91.;
            Add({0,0,367},{BodyX+24,BodyY+27,14},Stone,44);
            Add({0,0,374+Height*.5},{BodyX,BodyY,Height},{Metal,EDetail::Grille},34);
            Add({0,0,377+Height},{BodyX+7,BodyY+7,6},{Metal,EDetail::Fin},23);
            const double Run=(DX-BodyX)*.5-26.;
            Add({-Side*(BodyX+Run)*.5,0,403},{Run,38,32},Metal,28);
            Add({-Side*(DX*.5-43.),0,373},{34,38,26},Metal,25);
        }
    }
}
