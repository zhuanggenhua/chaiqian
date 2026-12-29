#pragma once
// The flow cut identifies *whether* a floor can carry a load. An arbitrary
// augmenting path is not a reaction distribution: the first donor visited
// can end up carrying the entire upper stack. Keep the two tasks separate.
// This header follows cut() in kernel.hpp. Capacity units are those of the
// material graph. Only the final transfer is in units of tributary mass.
namespace office_load {
inline bool direct(const V *row,unsigned mask,const float *kg,double *delta) {
    struct Seat { int id; double web,conductance; };
    double used[16]{},shift[16]{};
    for(unsigned pending=mask;pending;pending&=pending-1){
        int i=std::countr_zero(pending);
        double excess=row[i].x;
        if(excess<=1.e-6)continue; // Same residual tolerance as cut().
        Seat adjacent[4];
        int count=0;
        double sum=0;
        auto connect=[&](int j,double web){
            if(!(mask>>j&1)||web<=1.e-6||row[j].x>=-1.e-6)return;
            // Treat remaining web and seat capacities as relative tangent
            // stiffnesses in series. Equal reactions for equal load paths.
            double spare=-row[j].x;
            double k=web*spare/(web+spare);
            adjacent[count++]={j,web,k};
            sum+=k;
        };
        if(i%4)connect(i-1,row[i-1].y);
        if(i%4<3)connect(i+1,row[i].y);
        if(i>=4)connect(i-4,row[i-4].z);
        if(i<12)connect(i+4,row[i].z);
        if(count==0)return false;
        for(int k=0;k<count;k++){
            auto [j,web,g]=adjacent[k];
            double flow=excess*(g/sum);
            // Test all sources against the same initial capacities.
            // Never commit a partial solve or reserve by traversal order.
            if(flow>web||(used[j]+=flow)>-row[j].x)return false;
            double mass=flow*kg[i];
            shift[i]-=mass;
            shift[j]+=mass;
        }
    }
    for(int i=0;i<16;i++)delta[i]+=shift[i];
    return true;
}

struct Symmetries {
    int index[8][16]{};
    constexpr Symmetries(){
        for(int s=0;s<8;s++)for(int i=0;i<16;i++){
            int x=i%4,z=i/4;
            if(s&1)x=3-x;
            if(s&2)z=3-z;
            index[s][i]=s&4?4*x+z:4*z+x;
        }
    }
};
inline constexpr Symmetries transforms{};
}

inline void share_load(const V *row,unsigned mask,const float *kg,double *delta) {
    if(office_load::direct(row,mask,kg,delta))return;
    // Saturated or indirect paths need the full residual graph. Average
    // feasible max flows under all relabellings that preserve the 4x4 grid.
    // The convex combination preserves capacity, total flow and balance.
    // Rotate the measured link strengths with the labels, even on a
    // rectangular plan. No strength is inferred from the coordinate sign.
    for(auto &map:office_load::transforms.index){
        V relabelled[16]{};
        float weights[16]{};
        double shift[16]{};
        unsigned active=0;
        for(unsigned pending=mask;pending;pending&=pending-1){
            int i=std::countr_zero(pending);
            int a=map[i];
            active|=1u<<a;
            relabelled[a].x=row[i].x;
            weights[a]=kg[i];
            auto link=[&](int j,float strength){
                if(!(mask>>j&1))return;
                int b=map[j];
                V &edge=relabelled[min(a,b)];
                if(std::abs(a-b)==1)edge.y=strength;
                else edge.z=strength;
            };
            if(i%4<3)link(i+1,row[i].y);
            if(i<12)link(i+4,row[i].z);
        }
        cut(relabelled,int(active),weights,shift);
        for(int i=0;i<16;i++)delta[i]+=.125*shift[map[i]];
    }
}

// A residual cut gives a witness for *collective* overload; it does not
// imply that every seat inside the witness has lost its load path. Remove
// the section with the lowest capacity/demand ratio, then test whether
// neighbouring seats can carry the remaining loads through the actual
// surviving graph. The removed tributary becomes a dynamic load at handoff.
// Work per cell, not per carrier. Partial failures must retain their own
// bits for remnant fracture. A tied pair is tested in the same iteration.
inline unsigned local_yield(const V *flux,unsigned mask,const V *level,unsigned witness) {
    unsigned failed=0;
    while(witness){
        unsigned first=0;
        double least=1;
        for(unsigned pending=witness;pending;pending&=pending-1){
            int i=std::countr_zero(pending);
            if(flux[i].x<=1.e-6f)continue;
            double capacity=level[i].x;
            double ratio=capacity/(capacity+flux[i].x);
            if(ratio<least){
                least=ratio;
                first=1u<<i;
            }else if(ratio==least)first|=1u<<i;
        }
        if(!first)break;
        failed|=first;
        mask&=~first;
        if(!mask)break;
        witness=cut(flux,int(mask));
    }
    return failed;
}
