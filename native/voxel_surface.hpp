#pragma once
#include <cstring>

// Stateless worker-side geometry. Input is an immutable padded occupancy
// snapshot. Output is two complete Godot surfaces; no RenderingServer
// access or references to the tower are allowed on this path.
namespace voxel {
using I=std::array<int,3>;
using UV=std::array<float,2>;
inline float at(V a,int d){return d==0?a.x:d==1?a.y:a.z;}
inline V along(int d,float a){return d==0?V{a,0,0}:d==1?V{0,a,0}:V{0,0,a};}
using Bytes=std::vector<uint8_t>;
template<class T> void append(Bytes &b,const std::vector<T> &a) {
    if(a.empty())return;
    size_t old=b.size();
    b.resize(old+a.size()*sizeof(T));
    std::memcpy(b.data()+old,a.data(),a.size()*sizeof(T));
}
}
// The sphere protocol shares the byte-array binding with surfaces. Its
// negative first field cannot be confused with positive grid dimensions.
#include "voxel_cut.hpp"
namespace voxel {
struct Surface {
    std::vector<V> pos,normals;
    std::vector<UV> uv,detail;
    std::vector<int32_t> index;
    void quad(V a,V b,V c,V d,int axis,int side,V size,bool skin){
        V n=(c-a).cross(d-b).unit()*float(side);
        int base=int(pos.size()),u=axis==0?2:0,v=axis==1?2:1;
        double du=(axis==0&&side>0)||(axis==2&&side<0)?-1:1;
        double dv=axis==1&&side>0?1:-1;
        if(skin){du/=at(size,u);dv/=at(size,v);}
        for(V p:{a,b,c,d}){
            pos.push_back(p);normals.push_back(n);
            uv.push_back({float(.5+at(p,u)*du),float(.5+at(p,v)*dv)});
        }
        if(side>0)index.insert(index.end(),{base,base+2,base+1,base,base+3,base+2});
        else index.insert(index.end(),{base,base+1,base+2,base,base+2,base+3});
    }
    void reserve_quads(size_t quads,bool detailed) {
        pos.reserve(quads*4);normals.reserve(quads*4);uv.reserve(quads*4);
        if(detailed)detail.reserve(quads*4);
        index.reserve(quads*6);
    }
    template<class F> void fields(const F &write) const {
        write(pos);write(normals);write(uv);write(detail);write(index);
    }
};
struct Builder {
    I n{},stride{},lo{},hi{};
    V size{},h{};
    int base=0,finish=0;
    const uint8_t *data=nullptr;
    struct Rim { V delta;int count=0; };
    struct Face { I cell;int d,side; };
    std::vector<Rim> rim;
    std::vector<Face> faces;
    Surface skin,cut;
    int address(I c)const{return base+c[0]+stride[1]*c[1]+stride[2]*c[2];}
    V position(I c)const{return V{h.x*c[0],h.y*c[1],h.z*c[2]}-size*.5f;}
    void face(Surface &out,I c,int d,int side,int w,int height,bool outer){
        int u=(d+1)%3,v=(d+2)%3;
        int p=address(c),s=stride[u]*w,t=stride[v]*height;
        V a=position(c),du=along(u,w*at(h,u)),dv=along(v,height*at(h,v));
        out.quad(a+rim[p].delta,a+du+rim[p+s].delta,a+du+dv+rim[p+s+t].delta,
                 a+dv+rim[p+t].delta,d,side,size,outer);
        if(finish)for(int k:{p,p+s,p+s+t,p+t})
            out.detail.push_back({float(rim[k].count!=0),float(finish==1)});
    }
    void edges(bool reserve_cut){
        for(int d=0;d<3;d++){
            int u=(d+1)%3,v=(d+2)%3;
            int s=stride[u],t=stride[v];
            V du=along(u,at(h,u)*.42f),dv=along(v,at(h,v)*.42f);
            I c{};
            for(c[d]=max(1,lo[d]);c[d]<min(n[d],hi[d]+2);++c[d])
            for(c[v]=lo[v];c[v]<=hi[v];++c[v])
            for(c[u]=lo[u];c[u]<=hi[u];++c[u]){
                int p=address(c),side=data[p-stride[d]]-data[p];
                if(!side)continue;
                faces.push_back({c,d,side});
                rim[p].delta+=du+dv;rim[p+s].delta+=dv-du;
                rim[p+t].delta+=du-dv;rim[p+s+t].delta+=-(du+dv);
                for(int k:{p,p+s,p+t,p+s+t})rim[k].count++;
            }
        }
        for(int i=0;i<int(rim.size());++i){
            auto &r=rim[i];
            if(!r.count)continue;
            V a=r.delta*(1.f/r.count);
            if(finish==1)a=a*.33f;
            int x=i%stride[2],z=(i%stride[1])/stride[2],y=i/stride[1];
            if(x==1||x==n[0]+1)a.x=0;
            if(y==1||y==n[1]+1)a.y=0;
            if(z==1||z==n[2]+1)a.z=0;
            // The two sides of a split use identical material-space keys.
            // Keep the whole corner shared, including the skin and cutting
            // plane. Exterior chips can only retreat into the member.
            if(finish>=2){
                uint32_t grain=(uint32_t(i)*2654435761u)&0x3fffffffu;
                grain^=grain>>13;
                auto chip=[&](int coord,int axis){
                    float q=(float((grain>>(10*axis))&1023u)-511.5f)*(.185f/511.5f);
                    return at(h,axis)*(coord==1?std::abs(q):coord==n[axis]+1?-std::abs(q):q);
                };
                a=a*.56f+V{chip(x,0),chip(y,1),chip(z,2)};
            }
            r.delta=a;
        }
        if(reserve_cut)cut.reserve_quads(faces.size(),finish!=0);
        for(auto &f:faces)face(cut,f.cell,f.d,f.side,1,1,false);
    }
    void plane(int d,int side){
        int u=(d+1)%3,v=(d+2)%3,w=n[u],height=n[v];
        int s=stride[u],t=stride[v],offset=side>0?stride[d]:0;
        I p{};p[d]=side>0?n[d]:0;
        if(side<0?lo[d]>0:hi[d]<n[d]-1){
            face(skin,p,d,side,w,height,true);return;
        }
        Bytes mask(w*height);
        for(p[v]=0;p[v]<height;p[v]++)
        for(p[u]=0;p[u]<w;p[u]++){
            int i=address(p);
            if(!data[i-offset])continue;
            if(rim[i].count||rim[i+s].count||rim[i+t].count||rim[i+s+t].count)
                face(skin,p,d,side,1,1,true);
            else mask[p[v]*w+p[u]]=1;
        }
        for(int j=0;j<height;++j)for(int i=0;i<w;){
            int k=j*w+i;
            if(!mask[k]){++i;continue;}
            int width=1,rows=1;
            while(i+width<w&&mask[k+width])width++;
            while(j+rows<height&&std::memchr(mask.data()+k+rows*w,0,width)==nullptr)rows++;
            for(int row=0;row<rows;row++)std::fill_n(mask.begin()+k+row*w,width,0);
            p[u]=i;p[v]=j;
            face(skin,p,d,side,width,rows,true);i+=width;
        }
    }
    void bars(){
        bool post=finish==2;
        std::vector<V> roots;
        for(auto &f:faces){
            int d=f.d;
            auto c=f.cell;
            int layer=n[1]>2?(c[0]+c[2])%2*(n[1]-1):n[1]/2;
            if(post!=(d==1)||(!post&&c[1]!=layer))continue;
            V dir=along(d,float(f.side));
            V root=position(c)+h*.5f-along(d,at(h,d)*.5f);
            if(post&&(std::abs(root.x)<size.x*.19||std::abs(root.z)<size.z*.19))continue;
            bool busy=false;
            for(V a:roots)if((a-root).dot(a-root)<(post?.054:.155)){busy=true;break;}
            if(busy)continue;
            roots.push_back(root);
            int salt=c[0]*37+c[1]*19+c[2]*13;
            V axes[3];office::rotation(dir,float(salt*.97),axes);
            V up=axes[post?0:1],side=dir.cross(up);
            float width=post?.023f:.018f,reach=float((.25+.091*(salt%8))*(post?1.:.84));
            V bend=up*float(.07+.047*(salt%6))+side*float(std::sin(salt)*.13);
            V points[]={root-dir*(at(h,d)*.49f),root+dir*reach*.37f,
                        root+dir*reach*.79f+bend*.38f,root+dir*reach+bend};
            V ring[]={up*width,side*width,-up*width,-side*width};
            for(int i=0;i<3;++i)for(int j=0;j<4;++j){
                V a=points[i],b=points[i+1],s=ring[j],t=ring[(j+1)%4];
                cut.quad(a+s,a+t,b+t,b+s,d,1,size,false);
            }
            V end=points[3];
            cut.quad(end+ring[0],end+ring[1],end+ring[2],end+ring[3],d,1,size,false);
            cut.detail.resize(cut.pos.size(),UV{0,2});
            if(roots.size()>=14)break;
        }
    }
    // The sink owns its buffer for the duration of this synchronous call.
    // Only surfaces use it. The -131 stamp still returns its original packet.
    using Allocate=uint8_t *(*)(void *,size_t);
    Bytes build(const uint8_t *src,int bytes,Allocate allocate=nullptr,void *target=nullptr) {
        V meta[5];
        if(bytes<int(sizeof(meta)))return {};
        std::memcpy(meta,src,sizeof(meta));
        if(meta[0].x==-131.f)return CutGrid{}.run(meta,src,bytes);
        for(int i=0;i<3;i++){
            float count=at(meta[0],i),a=at(meta[1],i),b=at(meta[2],i);
            if(!(count>=1&&count<=4096&&a>=0&&a<=b&&b<count&&at(meta[3],i)>0))return {};
            n[i]=int(count);lo[i]=int(a);hi[i]=int(b);
            if(hi[i]>=n[i])return {};
        }
        if(!(meta[4].x>=0&&meta[4].x<=3))return {};
        finish=int(meta[4].x);size=meta[3];
        h={size.x/n[0],size.y/n[1],size.z/n[2]};
        stride={1,(n[0]+2)*(n[2]+2),n[0]+2};
        base=1+stride[1]+stride[2];
        int length=bytes-int(sizeof(meta));
        if(int64_t(stride[1])*(n[1]+2)!=length||length>2000000)return {};
        data=src+sizeof(meta);rim.resize(length);
        edges(allocate!=nullptr);
        if(finish==2||finish==3)bars();
        for(int d=0;d<3;d++){plane(d,-1);plane(d,1);}
        int32_t info[]={int32_t(skin.pos.size()),int32_t(cut.pos.size())};
        // Both paths walk exactly the same arrays, including optional UV2.
        // A single resize of the final packed result replaces growing a
        // temporary byte vector and copying its entire payload back out.
        auto fields=[&](const auto &write){skin.fields(write);cut.fields(write);};
        if(allocate){
            size_t length=sizeof(info);
            fields([&](const auto &a){length+=a.size()*sizeof(a[0]);});
            auto *dest=allocate(target,length);
            if(!dest)return {};
            std::memcpy(dest,info,sizeof(info));
            dest+=sizeof(info);
            fields([&](const auto &a){
                if(a.empty())return;
                const size_t n=a.size()*sizeof(a[0]);
                std::memcpy(dest,a.data(),n);
                dest+=n;
            });
            return {};
        }
        Bytes output(sizeof(info));
        std::memcpy(output.data(),info,sizeof(info));
        fields([&](const auto &a){append(output,a);});
        return output;
    }
};
}

