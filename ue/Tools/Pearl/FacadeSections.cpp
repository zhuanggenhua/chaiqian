// Offline adapter. Run from a VS Developer prompt, not inside UnrealBuildTool.
// The actual geometry recipe lives in CantonStreetLots.h.
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <set>
using uint8=unsigned char;
struct FMath { static int Abs(int X){return std::abs(X);} };
struct FVector {
    double X,Y,Z;
    FVector(double x,double y,double z):X(x),Y(y),Z(z){}
    FVector operator*(double s)const{return {s*X,s*Y,s*Z};}
    FVector operator+(FVector b)const{return {X+b.X,Y+b.Y,Z+b.Z};}
    static const FVector ForwardVector,RightVector;
};
const FVector FVector::ForwardVector(1,0,0), FVector::RightVector(0,1,0);
#include "../../Source/MechaMayhem/CantonStreetLots.h"

int main(){
    using namespace CantonStreet;
    int number=0;
    std::set<int> palettes;
    for(const auto& Lot:Lots){
        const int style=FacadeCode(Lot);
        palettes.insert(style);
        const double dx=Lot.Width()/4.,dy=Lot.Depth()/4.;
        int pieces=0,signs=0,fans=0,bays=0,blades=0,roofs=0;
        double maxWeight=0;
        for(int i=0;i<4;++i)for(int j=0;j<4;++j)for(int k=0;k<Lot.Height(i,j);++k){
            ++bays;
            double weight=9;
            const FVector center(Lot.X+(i-1.5)*dx,Lot.Front-Lot.Facing*2*dy+(j-1.5)*dy,k*360.);
            auto write=[&](FVector c,FVector size,FSurface finish,float hp){
                c=c+center;
                assert(size.X>0 && size.Y>0 && size.Z>0 && hp>0);
                assert(finish.Slot>=0 && finish.Slot<4 && int(finish.Detail)<16);
                assert(std::abs(c.X-Lot.X)+size.X*.5<=Lot.Width()*.5+50.);
                const double reach=Lot.Facing*(c.Y-Lot.Front);
                assert(reach+size.Y*.5<=220 && reach-size.Y*.5>=-Lot.Depth()-50.);
                assert(c.Z+size.Z*.5<=Lot.Floors*360+330);
                ++pieces;
                signs+=finish.Detail==EDetail::Sign;
                blades+=finish.Detail==EDetail::ProjectingSign;
                roofs+=finish.Detail==EDetail::RoofMembrane;
                fans+=finish.Detail==EDetail::Fan;
                std::printf("%d,%d,%d,%d,%d,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f\n",number,style,
                    i+4*j+16*k,finish.Slot,int(finish.Detail),c.X,c.Y,c.Z,size.X,size.Y,size.Z);
            };
            const bool door=i==1&&j==(Lot.Facing<0?0:3);
            write({door?127.:0.,0,163},{69,69,326},0,142);
            const bool top=k+1==Lot.Height(i,j);
            write({0,0,343},{dx-2,dy-2,34},{0,top?EDetail::RoofMembrane:EDetail::Plain},105);
            FitOut(Lot,i,j,k,dx,dy,[&](FVector c,FVector size,FSurface finish,float hp){
                weight+=std::min(.18,size.X*size.Y*size.Z*.00000036);
                write(c,size,finish,hp);
            });
            maxWeight=std::max(weight,maxWeight);
        }
        assert(signs>=3 && (Lot.Use==EUse::Offices || fans>0));
        assert(blades==(Lot.Use==EUse::Offices?0:1) && roofs==16);
        std::fprintf(stderr,"lot=%d style=%d bays=%d pieces=%d signs=%d fans=%d maxBayMass=%.3f\n",
            number,style,bays,pieces,signs,fans,maxWeight);
        ++number;
    }
    assert(number==12 && palettes.size()>=9);
}
