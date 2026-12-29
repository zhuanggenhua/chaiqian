#include "../kernel.hpp"
#include <memory>
#include <cstdio>

int main(){
    auto k=std::make_unique<Kernel>();
    auto &net=k->net;
    net.live=true;net.width=16;
    for(int i=0;i<16;i++){
        net.sizes[i]=1;net.cells[i][0]=net.owner[i]=i;
    }
    int errors=0,checks=0;
    auto test=[&](V other,float height,int expected,float area=1){
        V p[]={{-52,0,0},{16,1,area},{-2,1,-2},{2,4,2},other,{-1,height,-1},{1,height+3,1}};
        k->run(p,7);
        ++checks;
        if(p[0].x!=52 || p[0].y!=expected || p[1].z!=int(expected!=0)){
            ++errors;std::printf("guard expected=%d actual=%.1f\n",expected,p[0].y);
        }
    };
    test({0,1,0},-1,0);      // still joined by a bearing
    test({0,1,0},-1,2,0);    // an empty seat cannot join two falling islands
    test({0,0,0},-1,1);      // live, supported receiver
    test({17,1,0},1,2);
    V cells[32]{};
    cells[16]={1,1,0};
    net.seed_bonds(cells,32);
    test({17,1,0},1,0);      // continuous diaphragm
    cells[16].y=0;
    net.seed_bonds(cells,32);
    test({17,1,0},1,2);      // a cut before the first beam frame
    cells[16].y=1;
    net.have_beam_frame=true;
    net.seed_bonds(cells,32);
    test({17,1,0},1,2);      // never rejoin a failed beam
    net.bonded[MaterialNet::edge(16,17)]=true;
    test({17,0,0},1,1);
    test({-1,0,0},3,1);      // another building
    test({-1,0,0},4.01f,0);
    test({-1,0,0},4,1);
    test({255,1,1},4,2);
    V pairs[]={{-52,1,0},{16,1,0},{-2,1,-2},{2,4,2},
                {17,0,0},{-2,1,-2},{1,4,2},{18,0,0},{0,1,-2},{2,4,2},
                {19,0,0},{8,1,-2},{9,4,2}};
    k->run(pairs,13);
    ++checks;
    if(pairs->y!=1 || pairs[1].z!=1 || pairs[4].z!=-1 ||
        pairs[7].z!=-1 || pairs[10].z!=0)++errors;
    // Receiver in the hole of the first compound, then actual contact
    // with the right-hand strip. Repeat with an external receiver.
    for(bool foreign:{false,true})for(bool contact:{false,true}){
        V arms[]={{-52,0,2},{16,1,0},{-6,-1,-3},{6,1,3},
                    {foreign?-1.f:18.f,0,0},{-1,-1,-1},{contact?5.f:1.f,1,1},
                    {16,0,0},{-6,-1,-3},{-5,1,3},{16,0,0},{5,-1,-3},{6,1,3}};
        k->run(arms,13);
        checks++;
        if(arms->x!=52 || arms->y!=int(contact) || arms[1].z!=int(contact))errors++;
    }
    V row[14]{};row[0].x=1.f/90;
    auto q=row+1;
    q[7]={.1f,0,-1};q[12].z=-1;
    bearings(row,1,16,true);
    ++checks;
    if(std::abs(q[11].y/max(1.f,q[7].x)+9.81f)>1.e-6f)++errors;
    std::printf("air_contact checks=%d errors=%d\n",checks,errors);
    return errors!=0;
}
