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
    std::printf("offset_load cases=4 errors=%d\n",errors);
    return errors > 0;
}
