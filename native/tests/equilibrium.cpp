#include "../kernel.hpp"
#include <cstdio>

int main() {
    Kernel::Equilibrium state;
    V graph[1+4*92]{}, frame[1+13*92]{};
    float sections[92]{};
    int errors=0;
    for(int i=0;i<92;i++){
        auto *r=graph+1+4*i;
        sections[i]=.75f;
        r[0].x=2.25f;
        r[2]={2,0,-1};
        r[3]={.5f,4,0};
    }
    for(int step=0;step<2;step++){
        if(step)for(int i=0;i<84;i++)graph[4+4*i].y=-1;
        state.publish(graph,92,sections);
        for(int i=0;i<92;i++){
            V *q=frame+1+i*13;
            // A second local split has already changed the active mask.
            q[12]={5,31,0};
            q[7]={31,-1,-1};
        }
        frame[8]={.1f,0,0};frame[9]={1,0,0};
        state.bind(frame,92);
        if(frame[8].y!=0 || frame[9].x!=1 || frame[13].z!=0)errors++;
        for(int i=1;i<92;i++){
            V *q=frame+1+i*13;
            float load=step&&i<84?-9.81f:39.24f;
            errors+=q[12].z!=load || q[7].y!=.75f || q[11].y!=.5f ||
                q[9].x!=-max(0.f,load) || q[9].z!=-2*max(0.f,load);
        }
    }
    std::printf("equilibrium 184 rows %d errors\n",errors);
    return errors!=0;
}
