#pragma once

// Included after voxel's shared vector and buffer helpers. A worker owns
// both the source snapshot and output until publication. No Godot object,
// RID, mutex or mutable process-global storage enters the voxel loop.
namespace voxel {
struct CutGrid {
    struct Box { V origin, size; };
    static_assert(sizeof(Box)==24);
    int nx=0,ny=0,nz=0,row=0,plane=0,base=0,filled=0;
    V size{},h{},start{};
    Bytes solid, punctured, scratch;
    std::vector<int32_t> layers,flood;
    std::vector<Box> spans;
    struct Range {I a,b;};
    std::vector<Range> cells;
    bool slab=false;
    std::array<int,8> large{};
    I lo{},hi{};
    int straight=0, top=0;

    int address(int x,int y,int z)const{return base+x+z*row+y*plane;}
    static float volume(Box b){return b.size.x*b.size.y*b.size.z;}
    void offer(I p,I end){
        Box b{start+V{h.x*p[0],h.y*p[1],h.z*p[2]},
              V{h.x*(end[0]-p[0]),h.y*(end[1]-p[1]),h.z*(end[2]-p[2])}};
        int rank=0;
        while(rank<top&&volume(spans[large[rank]])>=volume(b)) ++rank;
        if(rank<8){
            top=min(8,top+1);
            for(int i=top-1;i>rank;--i)large[i]=large[i-1];
            large[rank]=int(spans.size());
        }
        spans.push_back(b);
        if(slab) cells.push_back({p,end});
    }
    bool fits(int i,int width,int depth)const{
        for(int k=0;k<depth;++k)
            if(std::memchr(scratch.data()+i+k*row,0,width))return false;
        return true;
    }
    // Same maximal cuboids as Volume.boxes(), including the tie order.
    // The full disjoint cover is kept for picking and load connectivity.
    void boxes(){
        I low{},limit{nx,ny,nz};
        for(int i:{1,2,0}){
            if(low[i]<lo[i]){
                I end=limit; end[i]=lo[i];offer(low,end);low[i]=lo[i];
            }
            if(limit[i]>hi[i]+1){
                I first=low;first[i]=hi[i]+1;offer(first,limit);limit[i]=first[i];
            }
        }
        scratch=solid;
        for(int y=low[1];y<limit[1];++y)
        for(int z=low[2];z<limit[2];++z)
        for(int x=low[0];x<limit[0];){
            int i=address(x,y,z);
            if(!scratch[i]){++x;continue;}
            int w=1,d=1,l=1;
            while(x+w<limit[0]&&scratch[i+w])++w;
            while(z+d<limit[2]&&fits(i+d*row,w,1))++d;
            while(y+l<limit[1]&&fits(i+l*plane,w,d))++l;
            for(int j=0;j<l;++j)
            for(int k=0;k<d;++k)std::memset(scratch.data()+i+j*plane+k*row,0,w);
            offer({x,y,z},{x+w,y+l,z+d});
            x+=w;
        }
    }
    void visit(int i){
        scratch[i]=0;
        flood.clear(); flood.push_back(i);
        for(size_t k=0;k<flood.size();++k){
            int p=flood[k];
            for(int j:{p+1,p-1,p+row,p-row,p+plane,p-plane})
                if(scratch[j]){scratch[j]=0;flood.push_back(j);}
        }
    }
    void unbond(){
        scratch=solid;
        for(int p=plane;p<(ny+1)*plane;++p){
            if(!scratch[p])continue;
            visit(p);
            bool supported=false;
            if(flood.size()>3)for(int i:flood){
                int lateral=size.x>size.z?i%row:i%plane/row;
                if(i<2*plane||i>=ny*plane||lateral==1||lateral==(size.x>size.z?nx:nz)){
                    supported=true;
                    break;
                }
            }
            if(!supported){
                for(int i:flood)solid[i]=0;
                filled-=int(flood.size());
            }
        }
    }
    bool connected(){
        scratch=solid;
        for(int i=plane;i<2*plane;++i){
            if(!scratch[i])continue;
            visit(i);
            if(*std::max_element(flood.begin(),flood.end())>=ny*plane)return true;
        }
        return false;
    }
    void summary(){
        straight=nx*nz;
        lo={nx,ny,nz};
        layers.assign(ny,0);
        punctured.assign(plane,0);
        for(int y=0;y<ny;++y)
        for(int z=0;z<nz;++z){
            int p=address(0,y,z);
            for(int x=0;x<nx;++x){
                if(solid[p+x]){++layers[y];continue;}
                int u=z*row+x;
                if(!punctured[u]){punctured[u]=1;--straight;}
                lo[0]=min(x,lo[0]);lo[1]=min(y,lo[1]);lo[2]=min(z,lo[2]);
                hi[0]=max(x,hi[0]);hi[1]=max(y,hi[1]);hi[2]=max(z,hi[2]);
            }
        }
    }
    // The local sphere and procedural edge noise have the same evaluation
    // order as Volume.carve. Preserve float grid coordinates, double noise.
    int stamp(V centre,double radius,const uint8_t *prior){
        double edge=min(radius*.22,.23),outer=(radius+edge)*(radius+edge);
        double inner=(radius-edge)*(radius-edge);
        V first=start+h*.5f-centre;
        int removed=0;
        for(int y=0;y<ny;++y){
            double dy=double(first.y)+y*double(h.y);
            for(int z=0;z<nz;++z){
                double dz=double(first.z)+z*double(h.z),yz=dy*dy+dz*dz;
                int p=address(0,y,z);
                for(int x=0;x<nx;++x){
                    if(prior&&!prior[p+x])continue;
                    double dx=double(first.x)+x*double(h.x);
                    double d2=yz+dx*dx;
                    bool erased=d2<inner;
                    if(!erased&&d2<outer){
                        double noise=.42*std::sin(9*dx+5*dy-4*dz)*std::cos(8*dy+5*dz);
                        noise+=.32*std::sin(21*dy+13*dz-6*dx)+.26*std::sin(32*dx+16*dy+17*dz);
                        double limit=radius+edge*noise;
                        erased=d2<limit*limit;
                    }
                    if(erased){++removed;continue;}
                    solid[p+x]=1;
                    ++filled;
                }
            }
        }
        return removed;
    }
    // Recover the intact web's material centroid in the original span
    // traversal order. If a cut made multiple islands, the ordinary
    // partitioner must still split, re-fit and support each one separately.
    bool single_web(int32_t *edge,V &centre){
        int count=int(cells.size());
        if(count<1||count>4096)return false;
        std::vector<int> pending(count);
        for(int j=0;j<count;++j)pending[j]=j;
        flood.clear();flood.push_back(pending[--count]);
        auto samples=[](int begin,int end,int n){
            int a=int(std::ceil(16.*begin/n-.5)),b=int(std::ceil(16.*end/n-.5));
            return (1<<b)-(1<<a);
        };
        V sum{};
        while(!flood.empty()){
            int i=flood.back();flood.pop_back();
            auto [a,b]=cells[i];
            int w=(b[0]-a[0])*(b[1]-a[1])*(b[2]-a[2]);
            sum+=(spans[i].origin+spans[i].size*.5f)*float(w);
            if(a[0]==0)edge[0]|=samples(a[2],b[2],nz);
            if(b[0]==nx)edge[1]|=samples(a[2],b[2],nz);
            if(a[2]==0)edge[2]|=samples(a[0],b[0],nx);
            if(b[2]==nz)edge[3]|=samples(a[0],b[0],nx);
            for(int k=count-1;k>=0;--k){
                int j=pending[k];auto [lo2,hi2]=cells[j];
                int dx=min(b[0],hi2[0])-max(a[0],lo2[0]);
                int dy=min(b[1],hi2[1])-max(a[1],lo2[1]);
                int dz=min(b[2],hi2[2])-max(a[2],lo2[2]);
                if(dx<0||dy<0||dz<0||(dx==0)+(dy==0)+(dz==0)!=1)continue;
                flood.push_back(j);
                pending[k]=pending[--count];
            }
        }
        centre={sum.x/filled,sum.y/filled,sum.z/filled};
        return count==0;
    }
    Bytes run(const V *meta,const uint8_t *src,int bytes){
        auto dims=meta[1];size=meta[2];
        slab=meta[0].z>0;
        for(int d=0;d<3;++d){
            float count=at(dims,d),s=at(size,d);
            if(!(count>=1&&count<=4096&&count==std::floor(count)&&s>0&&
                 std::isfinite(s)&&std::isfinite(at(meta[3],d))))return {};
        }
        double radius;
        std::memcpy(&radius,src+48,sizeof(radius));
        if(!(radius>0&&std::isfinite(radius)))return {};
        nx=int(dims.x);ny=int(dims.y);nz=int(dims.z);
        row=nx+2;plane=row*(nz+2);base=plane+row+1;
        int64_t n=int64_t(plane)*(ny+2);
        if(n>2000000 || (bytes!=60&&bytes!=60+n))return {};
        start=size*(-.5f);
        h={size.x/nx,size.y/ny,size.z/nz};
        solid.assign(size_t(n),0);
        int removed=stamp(meta[3],radius,bytes>60?src+60:nullptr);
        int before=filled+removed;
        if(removed&&filled&&meta[0].y>0)unbond();
        int bearing=0;
        if(removed&&filled){
            summary();
            bearing=*std::min_element(layers.begin(),layers.end());
            if(bearing>0&&!straight&&!connected())bearing=0;
            boxes();
        }
        int32_t info[12]={-131,before-filled,filled,straight,bearing,lo[0],lo[1],lo[2],
            hi[0],hi[1],hi[2],int(spans.size())};
        // Store the 8 largest span indices after the fixed header.
        Bytes out(80);
        std::memcpy(out.data(),info,12*4);
        std::memcpy(out.data()+12*4,large.data(),8*4);
        if(!removed||!filled)return out;
        V centre{};
        int32_t edges[4]={};
        bool web=slab&&single_web(edges,centre);
        out.reserve((web?108:80)+solid.size()+punctured.size()+layers.size()*4+spans.size()*24);
        if(web){
            out.resize(108);
            std::memcpy(out.data()+80,edges,16);
            std::memcpy(out.data()+96,&centre,12);
        }
        append(out,solid);append(out,punctured);append(out,layers);append(out,spans);
        return out;
    }
};
} // namespace voxel
