// Build outside the project with g++ -std=c++20 -O2.
// Two bearing points four metres apart. Check the first moments that
// cannot be carried by axial reactions, including after a web separates.
#include "../kernel.hpp"
#include <cstdio>
#include <memory>

int main() {
    auto k = std::make_unique<Kernel>();
    V setup[273]{};
    setup[0] = {-20,0,0};
    setup[17] = {-2,0,0};
    setup[18] = {2,0,0};
    k->run(setup,273);
    const auto &net = k->net;
    if (net.owner[0] == net.owner[1] || net.piers[1].x-net.piers[0].x != 4) return 1;
    auto near = [](double a, double b) {return std::abs(a-b)<1.e-5;};
    int errors = 0;
    {
        auto varied=std::make_unique<Kernel>();
        V rows[529]{};
        rows[0]={-20,0,0};
        rows[273]={.96f,3.26f,.96f};
        rows[273+64]={.69f,3.10f,.69f};
        varied->run(rows,529);
        const auto &sections=varied->spatial.section;
        if(varied->net.width!=16 || !near(sections[0].side,.96f)
           || !near(sections[64].span,3.10f) || !near(sections[80].span,3.26f)
           || !near(k->spatial.section[0].side,.69f)) ++errors;
        const float normal=MemberSway::series(1050,2450).k;
        if(MemberSway::series(1050,2450,sections[0]).k<=normal ||
           MemberSway::series(1050,2450,sections[64]).k<=normal) ++errors;
    }
    auto check = [&](float web, float demand, V offset, float transfer, V left, V right) {
        V level[16]{}, packet[65]{}, first[16]{};
        double delta[16]{};
        float masses[16]{10,10}, stress[16]{.3f,demand};
        level[0] = {1,web,0};
        level[1] = {1,0,0};
        first[1] = offset;
        k->spatial.balance(level,net,0,3,delta,packet,masses,stress,first);
        V a = packet[3+4*net.owner[0]], b = packet[3+4*net.owner[1]];
        if (!near(delta[0]+delta[1],0) || !near(delta[1],transfer)
            || !near(a.x,left.x) || !near(a.z,left.z) || !near(b.x,right.x) || !near(b.z,right.z)
            || !near(delta[1]*4+(10+delta[0])*a.x+(10+delta[1])*b.x,offset.x)
            || !near((10+delta[0])*a.z+(10+delta[1])*b.z,offset.z)) {
            ++errors;
            std::printf("delta = %g %g, arms = (%g,%g) (%g,%g)\n",delta[0],delta[1],a.x,a.z,b.x,b.z);
        }
    };
    check(.29f,.3f,{},0,{},{});
    check(.29f,.3f,{8,0,4},2,{0,0,.2f},{0,0,.2f});
    check(.29f,1,{8,0,4},0,{.4f,0,.2f},{.4f,0,.2f});
    check(0,.3f,{8,0,4},0,{},{.8f,0,.4f});
    // Test both drift directions, including the wide intact and partly
    // cut piers. A slide may dissipate energy but may not negate the
    // restoring force of the parallel elastic skeleton.
    auto &s=k->support_sweep;
    s.cyclic_enabled=8;
    s.lateral=2;
    float wide=.96f*.96f/(.69f*.69f);
    for(float section:{.38f,1.f,wide*.80f,wide}) {
        float share=SupportSweep::strut_share(section,8);
        if(!near(share,.85f*std::min(1.f,section)))++errors;
        auto &h=s.struts[0].slip;
        h[0]={};h[1]={};
        for(float drift:{.095f,.03f,.01f,0.f,-.095f,-.03f,-.01f,0.f}) {
            float relief=s.return_face(drift,h[0].x,h[1].x,share,3);
            float restore=drift-share*relief;
            if(drift && restore*drift<=0)++errors;
            s.set_shear(0,{1,0,0},{0,0,1},section,{drift,0,0},section);
            if(s.shear_k[0][0]<=0)++errors;
        }
    }
    std::printf("offset_load cases=4 unload_cycles=4 errors=%d\n",errors);
    return errors > 0;
}
