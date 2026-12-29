#pragma once
// One graph per building. Addresses are material cells, independent of
// the rigid-body grouping. Floor layout comes from the catalogue.
struct MaterialNet {
    int width=4;
    bool live=false;
    int owner[16]{},lane[16]{},cells[16][4]{},sizes[16]{};
    V centres[16]{},piers[256]{};
    V grid[256][25]{};
    bool bonded[512]{};
    // A support cut can arrive before the first dynamic beam solve.
    // Seed only from the current material rims until that solve owns
    // the crack history. Never restore a yielded strip from its mesh.
    bool have_beam_frame=false;
    void seed_bonds(const V *cells,int count){
        if(have_beam_frame)return;
        std::fill_n(bonded,512,false);
        for(int a=0;a<count;a++){
            if(cells[a].x<0)continue;
            if(a%4<3 && a+1<count && cells[a].y>0 && cells[a+1].x>=0)
                bonded[edge(a,a+1)]=true;
            if((a&15)<12 && a+4<count && cells[a].z>0 && cells[a+4].x>=0)
                bonded[edge(a,a+4)]=true;
        }
    }
    // This snapshot follows bonded[] and is reset by each structural solve.
    // The cohesive law owns the damage history, never the presentation grid.
    bool lip_weld=[]{
        const auto *s=std::getenv("CQ_LIP_WELD");
        return !s || s[0]!='0';
    }();
    float opening[512]{};
    bool tip_field=false;
    bool finite_turn=[]{
        const char *s=std::getenv("CQ_FINITE_TURN");
        return s && *s=='1';
    }();
    int graded_front=[]{
        const char *s=std::getenv("CQ_GRADED");
        return s?std::atoi(s):0;
    }();
    // Distribute the *increment* of a strip's irreversible damage over
    // the material endpoints. Keep total work and the mean compliance of
    // the tested cohesive law. Neither lip can heal when torsion reverses.
    static float split_damage(float previous,float bias,float damage,float lo,float hi){
        float added=2.f*max(0.f,damage-previous);
        float left=clamp(previous-bias,0.f,1.f);
        float right=clamp(previous+bias,0.f,1.f);
        float split=lo+hi>1.e-10f ? hi/(lo+hi) : .5f;
        float more=min(1.f-right,max(added*split,added-(1.f-left)));
        return clamp(right+more-damage,-min(damage,1.f-damage),min(damage,1.f-damage));
    }
    bool bond_law=[]{
        const auto *s=std::getenv("CQ_BOND_LAW");
        return s && s[0]=='1';
    }();
    // Half the difference of the high and low material point damage.
    float opening_bias[512]{};
    int slot(int id)const{return (id>>4)*width+owner[id&15];}
    int cell(int s,int k)const{return s/width*16+cells[s%width][k];}
    static int edge(int a,int b){return 2*min(a,b)+int(std::abs(a-b)==1);}
    // Interior patch springs share the same *committed* opposing rim
    // samples as inter-carrier strips. A hole away from the rim does
    // not by itself cut this ligament. No speculative voxel reads.
    bool intra_rim=[]{
        const auto *s=std::getenv("CQ_INTRA_RIM");
        return !s || s[0]!='0';
    }();
    bool intra_active=false;
    uint8_t missing[512]{};
    void commit_rims(const V *sections,const V *cuts,int count){
        if(!intra_rim)return;
        std::fill_n(missing,512,0);
        intra_active=false;
        auto bits=[](float x){return x>=0 && x<=65535?unsigned(x):0u;};
        for(int a=0;a<256;a++)for(int d:{1,4}){
            if(d==1?(a&3)==3:(a&15)>=12)continue;
            int b=a+d;
            if(owner[a&15]!=owner[b&15])continue;
            auto l=sections+2*a,r=sections+2*b;
            if(l->x<0 && r->x<0)continue;
            unsigned web=0;
            if(l->x>0 && r->x>0)
                web=d==1?(bits(l->z)&bits(r->y)):(bits(l[1].y)&bits(r[1].x));
            if(web==65535u)continue;
            missing[edge(a,b)]=uint8_t(16-std::popcount(web));
            intra_active=true;
        }
        for(int k=0;k<count;k++){
            auto [x,y,w]=cuts[k];
            if(!(x>=0 && x<y && y<256 && w==0))continue;
            int a=int(x),b=int(y);
            if(!((b-a==1 && (a&3)<3) || (b-a==4 && (a&15)<12)))continue;
            if(owner[a&15]!=owner[b&15])continue;
            missing[edge(a,b)]=16;
            intra_active=true;
        }
    }
    // Collapse strongly connected DOFs for the expensive Jolt broad phase.
    // Material addresses, seams and bearing reactions remain per cell.
    void build(V *p,bool catalogue){
        for(int id=0;id<256;id++){
            V a=catalogue?p[17+id]:V{((id&3)-1.5f)*6.5f,0,(((id>>2)&3)-1.5f)*5.25f};
            piers[id]={a.x,0,a.z};
        }
        struct Edge {int a,b;float score;};
        Edge list[24]; int n=0,group[16];
        for(int i=0;i<16;i++){
            group[i]=-1; sizes[i]=0; centres[i]={};
            for(int d:{1,4}){
                if(d==1?i%4==3:i>=12)continue;
                float k=d==1?p[i+1].y:p[i+1].z;
                if(k>0)list[n++]={i,i+d,k};
            }
        }
        // Grow the corners. Extend each patch only through real
        // ligaments, keeping its inertia local to one bay in either axis.
        for(;;){
            int seed=-1,r=-1;
            for(int i=0;i<16;i++)if(group[i]<0){
                int x=i%4*2-3,z=i/4*2-3;
                if(x*x+z*z>r){seed=i;r=x*x+z*z;}
            }
            if(seed<0)break;
            group[seed]=seed;
            int lo=seed%4,hi=lo,lz=seed/4,hz=lz;
            for(;;){
                float best=0;int next=-1;
                for(int e=0;e<n;e++){
                    auto [a,b,k]=list[e];
                    if(group[b]==seed)std::swap(a,b);
                    if(group[a]!=seed||group[b]>=0||k<=best)continue;
                    int x=b%4,z=b/4;
                    if(max(hi,x)-min(lo,x)>1||max(hz,z)-min(lz,z)>1)continue;
                    next=b;best=k;
                }
                if(next<0)break;
                group[next]=seed;
                lo=min(lo,next%4);hi=max(hi,next%4);
                lz=min(lz,next/4);hz=max(hz,next/4);
            }
        }
        // A residual two-seat tongue has no transverse lever arm.
        // Retain both independent rotations along that hinge.
        for(int i=0;i<16;i++)if(group[i]==i && std::count(group,group+16,i)==2){
            for(int j=0;j<16;j++)if(group[j]==i)group[j]=j;
        }
        width=0;
        int key[16]{};
        for(int i=0;i<16;i++){
            if(!key[group[i]])key[group[i]]=++width;
            int q=key[group[i]]-1;
            owner[i]=q;lane[i]=sizes[q];cells[q][sizes[q]++]=i;
            centres[q]+=V{(i%4-1.5f)*6.5f,0,(i/4-1.5f)*5.25f};
            p[i+1]={float(q),float(lane[i]),float(group[i])};
        }
        for(int i=0;i<width;i++)centres[i]=centres[i]*(1.f/sizes[i]);
        p[0]={float(width),0,0};live=true;
    }
    // Resolve mixed-mode opening at this endpoint, not just at the strip
    // centre. Two differently rotated lips may close at one end while
    // opening at the other. Compression always stays in the shared field.
    void lip_offsets(const V *p,const int *id,const int *q,V *pos,int n,V *shift,int corner) const {
        struct Link { int from,to; float damage; V jump; };
        Link links[4];
        int count=0;
        float sum=0;
        for(int b=1;b<n;++b)for(int a=0;a<b;++a){
            int d=id[b]-id[a];
            if(d!=1&&d!=4)continue;
            bool shared=q[a]==q[b];
            int e=edge(id[a],id[b]);
            if(shared?(intra_active && missing[e]==16):!bonded[e])continue;
            float damage=shared?0.f:opening[e];
            if((bond_law || graded_front || tip_field) && !shared){
                bool high=d==1 ? corner/5>((id[a]>>2)&3) : corner%5>(id[a]&3);
                damage=clamp(damage+(high?1.f:-1.f)*opening_bias[e],0.f,1.f);
            }
            V jump{};
            if(damage>0){
                // Material ids increase along +X and +Z. A common
                // rotation carries the contact normal with both lips.
                int axis=d==1?0:2;
                V normal=p[1+4*q[a]+axis]+p[1+4*q[b]+axis];
                V gap=pos[b]-pos[a];
                float compression=min(0.f,gap.dot(normal))/max(1.e-12f,normal.dot(normal));
                jump=(gap-normal*compression)*damage;
                sum+=damage;
            }
            links[count++]={a,b,damage,jump};
        }
        // Only a complete four-cell fan has a cycle. Its two paths from
        // 0 to 3 are (01,13) and (02,23), in row-major order. Distribute
        // their mismatch in proportion to compliance. Intact links remain
        // exactly coincident. Any three of the corrected edges now suffice.
        if(count==4&&sum>0){
            V error=(links[0].jump+links[2].jump-links[1].jump-links[3].jump)*(1.f/sum);
            --count;
            for(int k=0;k<count;++k)
                links[k].jump+=error*((k&1?1.f:-1.f)*links[k].damage);
        }
        // Integrate the differences on each tree, then remove them before
        // the usual mean projection. Adding them back preserves that mean.
        int group[4]={0,1,2,3};
        for(int k=0;k<count;++k){
            auto &e=links[k];
            int old=group[e.to],next=group[e.from];
            V move=shift[e.from]+e.jump-shift[e.to];
            for(int j=0;j<n;++j)if(group[j]==old){
                shift[j]+=move;
                group[j]=next;
            }
        }
        for(int j=0;j<n;++j)pos[j]=pos[j]-shift[j];
    }
    // The material cells touching a corner share one position only
    // inside their connected fan. A torn edge must not weld on contact.
    template<class Patch> void weld(V *p,const int *mask,const Patch *patch) {
        if(lip_weld)weld_grid<true>(p,mask,patch);
        else weld_grid<false>(p,mask,patch);
    }
    template<bool lips,class Patch> void weld_grid(V *p,const int *mask,const Patch *patch) {
        const int start=1+4*width*16;
        for(int level=0;level<16;level++){
            float reach[16]{},travel[16]{};
            for(int i=0;i<25;i++){
                int x=i%5,z=i/5;
                V anchor={(x-2)*6.5f,(level+1)*3.6f-.17f,(z-2)*5.25f};
                int id[4]{},q[4]{},sets[4]{},n=0;
                V pos[4]{};
                bool partial=false,split_fan=false;
                for(int v=max(0,z-1);v<=min(3,z);v++)for(int u=max(0,x-1);u<=min(3,x);u++){
                    int a=4*v+u,s=level*width+owner[a];
                    if(!(mask[s]>>lane[a]&1))continue;
                    V *pose=p+1+4*s;
                    id[n]=level*16+a;q[n]=s;sets[n]=n;
                    pos[n]=M(pose)*(anchor+patch[id[n]].deflection)+pose[3];
                    for(int j=0;j<n;j++){
                        int d=id[n]-id[j];
                        if(d!=1&&d!=4)continue;
                        if(q[n]!=q[j]){
                            int e=edge(id[n],id[j]);
                            if(!bonded[e])continue;
                            if constexpr(lips)partial|=opening[e]>0;
                        }else if(intra_active && missing[edge(id[n],id[j])]==16){
                            split_fan=true;continue;
                        }
                        int old=sets[n],next=sets[j];
                        for(int k=0;k<=n;k++)if(sets[k]==old)sets[k]=next;
                    }
                    n++;
                }
                V shift[4]{};
                if constexpr(lips)if(partial)lip_offsets(p,id,q,pos,n,shift,i);
                for(int j=0;j<n;j++){
                    bool first=true;
                    for(int k=0;k<j;k++)if(q[k]==q[j])first=false;
                    if(!first)continue;
                    V mean{};int count=0;
                    for(int k=0;k<n;k++)if(sets[j]==sets[k]){mean+=pos[k];count++;}
                    int s=q[j],a=s%width;
                    V *pose=p+1+4*s;
                    if constexpr(lips)if(partial)mean+=shift[j]*float(count);
                    // One sample per carrier and corner until topology
                    // separates it. Prefer a surviving linked fan to an
                    // isolated lip; average ties rather than favouring
                    // the lower material ID. Other carriers already have
                    // independent samples on either side of a through cut.
                    if(split_fan && count<n){
                        int best=count;
                        for(int k=j+1;k<n;k++)if(q[k]==s && sets[k]!=sets[j]){
                            bool seen=false;
                            for(int u=j+1;u<k;u++)if(q[u]==s&&sets[u]==sets[k])seen=true;
                            if(seen)continue;
                            V sum{};int size=0;
                            for(int u=0;u<n;u++)if(sets[k]==sets[u]){sum+=pos[u];size++;}
                            if(size<best)continue;
                            if(size>best){best=size;mean={};count=0;}
                            if constexpr(lips)if(partial)sum+=shift[k]*float(size);
                            mean+=sum;count+=size;
                        }
                    }
                    V delta=M(pose).local(mean*(1.f/count)-pose[3])-anchor;
                    reach[a]=max(reach[a],delta.dot(delta));
                    V d=delta-grid[s][i];
                    travel[a]=max(travel[a],d.dot(d));
                    p[start+26*s+1+i]=delta;
                    grid[s][i]=delta;
                }
            }
            for(int a=0;a<width;a++){
                int s=level*width+a;
                p[start+26*s]={float(mask[s]),std::sqrt(reach[a]),std::sqrt(travel[a])};
            }
        }
    }
};
namespace office {
// Affine-precise interpolation is essential: smoothing only the local
// displacements would open a false gap between differently rotated
// carriers, even with matching endpoints. Clamped
// samples cover projecting mullions beyond the outermost slab.
inline V net_sample(const V *r,V p,V *dx=nullptr,V *dz=nullptr) {
    float x=clamp(p.x/6.5f+2,0.f,4.f),z=clamp(p.z/5.25f+2,0.f,4.f);
    int a=min(3,int(x)),b=min(3,int(z));x-=a;z-=b;r+=5*b+a;
    float u=x,v=z;
    if(dx)*dx=((r[1]-r[0])*(1-v)+(r[6]-r[5])*v)*(1.f/6.5f);
    if(dz)*dz=((r[5]-r[0])*(1-u)+(r[6]-r[1])*u)*(1.f/5.25f);
    return (r[0]*(1-u)+r[1]*u)*(1-v)+(r[5]*(1-u)+r[6]*u)*v;
}
}
