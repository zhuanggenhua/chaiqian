#pragma once
// Carrier connectivity across *all* levels. A floor can stay attached
// through an adjacent web or hang from a continuous pier above a gap.
// Rebuild only on equilibrium changes, independently of Jolt handles.
struct SupportIslands {
    int width=0,height=0,count=0;
    unsigned present[16]{},bearing[16]{},side[256]{};
    bool yield[256]{},mobile[256]{},suspended[256]{};
    void read(const V *cells,const MaterialNet &net,int h,const V *packet=nullptr){
        width=net.width;height=h;count=h*width;
        for(int l=0;l<h;l++){
            auto *row=cells+16*l;
            for(int i=0;i<16;i++){
                if(row[i].x<0)continue;
                int a=net.owner[i];
                present[l]|=1u<<a;
                if(row[i].x>0)bearing[l]|=1u<<a;
                auto join=[&](int j,float capacity){
                    if(capacity<=0 || row[j].x<0)return;
                    int b=net.owner[j];
                    if(a==b)return;
                    side[l*width+a]|=1u<<b;
                    side[l*width+b]|=1u<<a;
                };
                if(i%4<3)join(i+1,row[i].y);
                if(i<12)join(i+4,row[i].z);
            }
        }
        // A post can lose all of its bearing while the lower floor is
        // still in place. Find overhead ties through uninterrupted posts
        // before routing gravity. A direct web at this level keeps the
        // usual static transfer; only an overhead-only path hangs here.
        // commit() later checks that the remote end actually reaches ground.
        unsigned overhead=0;
        for(int l=h-1;l>=0;l--){
            unsigned lateral=0;
            for(int q=0;q<width;q++)if(side[l*width+q])lateral|=1u<<q;
            // Anchored bar pairs preserve the kinematic path until
            // pull-out. They never enter the concrete capacities. Their
            // dynamic force is integrated by the existing rod solver.
            unsigned steel=0;
            if(packet)for(int q=0;q<width;q++){
                int k=l*width+q;
                unsigned bars=unsigned(packet[2+4*k].x)&present[l]&~(1u<<q);
                if(!bars)continue;
                side[k]|=bars;
                steel|=1u<<q;
            }
            unsigned hanging=present[l]&(overhead|steel)&~(bearing[l]|lateral);
            for(unsigned run=hanging;run;run&=run-1)
                suspended[l*width+std::countr_zero(run)]=true;
            overhead=(overhead|steel|lateral)&bearing[l];
        }
        for(int l=1;l<h;l++)for(int q=0;q<width;q++)if(present[l]>>q&1){
            suspended[l*width+q]|=!(present[l-1]>>q&1) || suspended[(l-1)*width+q];
        }
    }
    void commit(V *p,int *starts,float &reserve,int &worst,bool free_above=false){
        // Build an island from surviving ground contacts. A locally
        // yielded seat is a moving boundary. It cannot anchor an island.
        unsigned rooted[16]{};
        int todo[256],head=0,tail=0;
        auto visit=[&](int l,int q){
            if(!(present[l]>>q&1) || (rooted[l]>>q&1) || yield[l*width+q])return;
            rooted[l]|=1u<<q;
            todo[tail++]=l*width+q;
        };
        std::fill_n(starts,width,height);
        for(int q=0;q<width;q++)if(bearing[0]>>q&1)visit(0,q);
        while(head<tail){
            int k=todo[head++],l=k/width,q=k%width;
            for(unsigned adj=side[k];adj;adj&=adj-1)visit(l,std::countr_zero(adj));
            if(l && (bearing[l]>>q&1))visit(l-1,q);
            if(l+1<height && (bearing[l+1]>>q&1))visit(l+1,q);
        }
        for(int k=0;k<count;k++){
            int q=k%width,l=k/width;
            if(!(present[l]>>q&1) || (rooted[l]>>q&1))continue;
            mobile[k]=true;
            // The trial equilibrium preceded the cut. An unrooted but
            // intact storey above another mobile storey no longer has
            // that preload. It has weight, not a new ground reaction.
            // A failed seat still needs the contact solver at this step.
            if(free_above && l>0 && mobile[k-width] && !yield[k] && p[1+4*k].x>0){
                p[4+4*k].y=-1;
                p[4+4*k].x=p[1+4*k].x;
            }
            starts[q]=min(starts[q],l);
            // The neutral point and eccentricity are in the XZ plane.
            // Use the spare lane for per-row ownership, not a cut height.
            p[2+4*k].y=1;
            if(reserve>0){reserve=-.0001f;worst=k;}
        }
    }
};
