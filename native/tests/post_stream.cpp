// Compare resident and moving collision packets with the explicit column fit.
#include "../kernel.hpp"
#include <cstdio>
#include <memory>

int main(){
    auto k=std::make_unique<Kernel>();
    k->net.live=true;
    int errors=0;
    auto check=[&](bool good,const char *what){
        if(!good){std::printf("FAIL %s\n",what);++errors;}
    };
    constexpr V a{-2,12,3},b{4,16,-3},dims{3.26f,.69f,.69f};
    // One post shares its fit between two physical slots.
    const V left=b+V{-.15f,-.8f,.09f},right=b+V{.12f,1.1f,-.11f};
    V fit[]={{-18,0,0},{1,0,0},{0,1,0},{0,0,1},{.38f,.47f,-.19f},
             a,{},{},{},dims,{0,0,1},b,{},{},{},dims,{0,0,256}};
    k->run(fit,17);
    float epoch=fit[0].z;
    check(epoch>0 && fit[9].y>0 && fit[15].y>0,"real shortened and tilted fit");
    V moving[]={{-48,3,epoch},{0,1,dims.x},a,{a.y,dims.x,0},
                {255,4,1.2f},left,{b.y,dims.x,0},{255,5,.011f},right,{b.y,dims.x,0}};
    if(k->moving_posts(moving,10)!=3)return 1;
    check(k->proxy_rows[0].x==3,"moving count");
    for(int i=0;i<3;i++){
        const V *q=moving+1+3*i,*r=k->proxy_rows.data()+1+5*i,*f=fit+(i?11:5);
        // Part.deformed_point uses double scalars before the Vector3 write.
        double loss=f[4].y,scale=1.-loss/dims.x;
        V point=q[1];
        double y=i?b.y:a.y;
        point.y=float(y+.5*loss+(double(point.y)-y)*scale);
        check((r[0]-(M(f)*point+f[3])).len()<1.e-6f,"moving centre");
        check((r[1]-f[0]).len()<1.e-6f && (r[3]-f[2]).len()<1.e-6f,"moving orientation");
        check((r[2]-f[1]*float(max(.01/q[0].z,scale))).len()<1.e-6f,"moving stretch");
        check(r[4].x==q[0].y,"physical slot, not packet order");
    }
    V boxes[]={{-17,3,-1},{3,0,epoch},
               {1,0,0},{a.y,dims.x,-2},{},{},{},{},a,{.69f,dims.x,.69f},
               {2,0,0},{b.y,dims.x,-257},{},{},{},{},left,{.31f,1.2f,.2f},right,{.2f,.011f,.25f}};
    if(k->expand_boxes(boxes,20)!=3)return 1;
    auto cached=k->proxy_rows;
    // Only the second ID is re-fitted. Never accept the valid prefix alone.
    V next[]={{-18,0,0},{1,0,0},{0,1,0},{0,0,1},{},b,{},{},{},dims,{0,0,256}};
    k->run(next,11);
    check(next[0].z!=epoch && k->moving_posts(moving,10)==-1,"moving stale epoch");
    check(k->expand_boxes(boxes,20)==-2,"resident requests explicit fallback");
    boxes[1].z=0;
    for(int i=0;i<2;i++){
        V *q=boxes+(i?10:2),*f=fit+(i?11:5);
        q[0].y=1;q[0].z=f[4].y;
        std::copy_n(f,4,q+2);
    }
    check(k->expand_boxes(boxes,20)==3,"explicit fallback");
    for(size_t i=0;i<cached.size();i++)
        check((cached[i]-k->proxy_rows[i]).len()==0,"resident matches legacy expansion");
    moving[0].z=next[0].z;
    moving[1].x=255;moving[2]=b;
    check(k->moving_posts(moving,4)==1 && (k->proxy_rows[1]-b).len()<1.e-6f,"new uncut fit");
    k->posts[255].valid=false;
    check(k->moving_posts(moving,4)==-1,"revoked fit");
    std::printf("post_stream errors=%d\n",errors);
    return errors!=0;
}
