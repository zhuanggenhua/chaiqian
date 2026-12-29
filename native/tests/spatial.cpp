#include "../kernel.hpp"
#include <cassert>
#include <cstdio>
using office_solver::Spatial;
int main(){
    Spatial solver;
    V packet[27]{{1.f/90,0,0}},*a=packet+1,*b=a+13;
    for(auto q:{a,b}){
        q[0]={1,0,0};q[1]={0,1,0};q[2]={0,0,1};
        q[7]={.5f,0,0};
        q[8]={.1f,0,0};q[9]={0,.25f,0};q[10]={0,0,.3f};
        q[12].x=1;
    }
    auto init=[&]{
        a[11]=b[11]={};a[12]=b[12]={1,2,0};
        assert(solver.begin(packet,2));
        a[12]=b[12]={};
    };
    for(V axis:{V{1,0,0},V{0,1,0},V{0,0,1}}){
        init();
        solver.material(0,1,{},axis*100,axis*50,{800,800,800},{700,700,700});
        solver.solve(2);
        assert((b[11]+a[11]).len()<.001f);
        assert((b[12]+a[12]).len()<.001f);
        float expected=100/(1+800*packet->x*packet->x);
        assert(std::abs(b[11].dot(axis)-expected)<.002f);
        assert(b[12].dot(axis)>40 && b[12].dot(axis)<50);
    }
    // A skew section couples the two bending directions. Compare
    // against the full 2x2 backward-Euler equation, including the
    // sign of the product of inertia and unequal inverse inertias.
    for(float c:{-.73f,.73f}){
        init();
        V torque{9,0,-3};
        V k{21000,12000,9000};
        solver.material(0,1,{},{},torque,{1,1,1},k,c);
        solver.solve(2);
        V m=b[12];
        V d={.2f*m.x,0,.6f*m.z};
        V reaction={k.x*(d.x+c*d.z),0,k.z*d.z};
        reaction.z+=c*reaction.x;
        assert((m+reaction*(packet->x*packet->x)-torque).len()<.003f);
        assert((m+a[12]).len()<.001f);
    }
    init();
    solver.column(0,1,0,{2,0,3},{},{},0,2,0);
    solver.solve(2);
    assert(a[11].len()<.0001f && b[12].len()<.0001f); // shared gravity
    init();
    b[3].y=.18f;
    solver.column(0,1,0,{2,0,3},{},{},0,2,0);
    solver.solve(2);
    assert(solver.fibres[0].pulled>.1f && b[11].y<0);
    assert(b[12].x>0 && b[12].z<0);
    init();
    b[3].y=.03f;
    solver.column(0,1,0,{2,0,3},{},{},0,2,0);
    solver.solve(2);
    assert(std::abs(b[11].y)<.001f); // slack
    init();
    b[3].y=-.23f;
    solver.column(0,1,0,{2,0,3},{},{},0,2,0);
    solver.solve(2);
    assert(solver.fibres[0].crushed>.1f && b[11].y>0);
    assert(solver.fibres[1].pulled==0 && solver.fibres[1].crushed==0);
    init();
    b[3].y=.90f;
    solver.column(0,1,0,{2,0,3},{},{},0,2,0);
    solver.solve(2);
    assert(std::abs(b[11].y)<.001f);
    init();
    b[3].y=.45f;
    solver.column(0,1,0,{2,0,3},{},{},0,2,0);
    solver.solve(2);
    assert(std::abs(b[11].y)<.001f);
    init();
    // A bent column must not imprint the crushed side onto the steel
    // on its opposite face, even after the owner reads back the mean.
    b[3]={};
    b[0]={.6f,.8f,0};b[1]={-.8f,.6f,0};
    solver.column(0,1,1,{},{},{},0,2,0);
    auto &faces=solver.cross_section[1].face;
    assert(faces[0].crushed>0 && faces[1].crushed==0);
    assert(faces[1].pulled>0 && faces[0].pulled==0);
    solver.solve(2);
    assert((a[11]+b[11]).len()<.001f);
    init();
    b[0]=a[0];b[1]=a[1];
    solver.column(0,1,1,{},{},{},solver.fibres[1].crushed,2,0);
    assert(faces[1].crushed==0 && faces[0].pulled==0);
    assert(faces[1].pulled>0 && faces[0].crushed>0);
    // A standing pair can balance eccentricity inside its footprint,
    // but may neither use nonexistent seats nor exceed their capacity.
    MaterialNet net;
    net.piers[0]={-1,0,0};net.piers[1]={1,0,0};
    V level[16]{{1,1,0},{1,0,0}};
    V arm={.8f,0,.3f};
    V balanced=solver.bearing_residual(net,0,3,level,arm,.5f);
    assert(std::abs(balanced.x-.3f)<.0001f && balanced.z==arm.z);
    assert(solver.bearing_residual(net,0,1,level,arm,1).x==arm.x);
    V loads[9]{};double shift[16]={-.5,.5};
    float incoming[16]={1,1},required[16]={.5f,.5f};
    level[0].x=.5f;loads[4].y=loads[8].y=1;
    loads[2].x=-1;loads[6].x=1;
    auto balance=[&]{solver.balance(level,net,0,3,shift,loads,incoming,required);};
    balance();
    assert(loads[3].x==0 && loads[7].x==0 && shift[0]==-.5);
    net.owner[1]=1;net.have_beam_frame=true;
    balance();
    assert(loads[7].x==0 && shift[0]==-.5);
    net.bonded[net.edge(0,1)]=true;
    balance();
    assert(std::abs(shift[0])<1.e-6 && std::abs(shift[1])<1.e-6);
    assert(loads[3].len()<1.e-6 && loads[7].len()<1.e-6);
    // The lost seat cannot be recruited to hide a real overhang.
    // Remaining bending is one metre per unit of load, even far from origin.
    for(float x:{0.f,2300.f}){
        net.piers[0].x=x-1;net.piers[1].x=x+1;
        level[0].x=0;shift[0]=-1;shift[1]=1;loads[3]=loads[7]={};
        balance();
        assert(shift[0]==-1 && shift[1]==1 && std::abs(loads[7].x+1)<1.e-6);
    }
    // A two-dimensional transfer can balance both bending axes without
    // reinstating the missing corner. Check both resultant and moment.
    {
        MaterialNet grid;
        grid.width=16;
        V seats[16]{},packet[65]{};
        double reactions[16]{};
        float gravity[16]{},demand[16]{};
        constexpr unsigned live=0x33;
        for(int i:{0,1,4,5}){
            grid.owner[i]=i;grid.piers[i]={float(i%4)*6,0,float(i/4)*5};
            seats[i]={i?1.f:0.f,1,1};
            gravity[i]=1;demand[i]=.44f;
        }
        reactions[0]=-1;reactions[5]=1;
        solver.balance(seats,grid,0,live,reactions,packet,gravity,demand);
        assert(reactions[0]==-1);
        double sum=0;V moment{};
        for(int i:{0,1,4,5}){
            sum+=reactions[i];moment+=grid.piers[i]*float(reactions[i]);
            assert(1+reactions[i]>=-1.e-5 && 1+reactions[i]<=seats[i].x/.44+1.e-5);
        }
        assert(std::abs(sum)<1.e-5 && moment.len()<1.e-5);
    }
    init();
    a[4]={-3,-1,0};b[4]={4,1,0};
    a[6]={1,-2,3};b[6]={-3,1,2};
    solver.material(0,1,{1,2,-1},{70,-140,100},{0,60,0},{800,600,700},{50,100,50});
    solver.solve(2);
    assert((a[11]+b[11]).len()<.001f);
    assert((a[4].cross(a[11])+b[4].cross(b[11])+a[12]+b[12]).len()<.003f);
    a[4]=b[4]=a[6]=b[6]={};
    init();
    solver.bars.push_back({0,1,{2,0,0},{0,.02f,0},.08f,900,.052f});
    solver.solve(2);
    assert(b[11].len()<.001f && b[12].len()<.001f);
    init();
    solver.bars.push_back({0,1,{2,0,0},{0,.2f,0},.08f,900,.052f});
    solver.solve(2);
    assert(b[11].y<0 && b[11].y>=-900*.052f-.001f && b[12].z<0);
    assert((a[11]+b[11]).len()<.001f);
    V stack[40]{{1.f/90,0,0}};
    for(int i=0;i<3;i++){
        V *q=stack+1+i*13;
        q[0]={1,0,0};q[1]={0,1,0};q[2]={0,0,1};
        q[7]={2,1,-1};q[12].x=1;
    }
    assert(solver.begin(stack,3));
    Spatial::Curve rigid{1,1,{{-2,-3,1},{0,0,1},{2,3,1}},{},1};
    solver.project_curve(rigid,1.f/8100);
    for(int i=0;i<3;i++)assert(solver.body[i].linear.len()<1.e-7f);
    V drift{.07f,0,-.03f};
    Spatial::Curve arc{1,1,{{0,-3.6f,0},drift,drift+V{0,3.6f,0}},drift,1};
    solver.project_curve(arc,1.f/8100);
    assert(solver.body[1].linear.len()<1.e-7f);
    arc.set={};
    solver.project_curve(arc,1.f/8100);
    assert(solver.body[1].linear.dot(drift)<0);
    // A catalogue change must alter the fibre spacing and clear span
    // without manufacturing stress at rest.
    b[3]={};
    init();
    solver.section[64]={.96f,3.10f};
    solver.column(0,1,64,{},{},{},0,2,0);
    assert(solver.joints.size()==5);
    const auto &fibre=solver.joints[0];
    assert(std::abs(fibre.anchor.y-1.55f)<1.e-5f);
    assert(std::abs(fibre.anchor.x+.96f*.2886751346f)<1.e-5f);
    assert(fibre.gap.len()<1.e-5f && fibre.span==3.10f);
    solver.solve(2);
    assert(b[11].len()<.001f);
    std::puts("spatial: six axes, skew tangent, pressure limits, fibre history, transfer, plastic drift and momentum OK");
}
