#pragma once
// Ordered command stream for the supported and released office carriers.
// Node velocity changes must precede that carrier's slot updates, including
// when a correction to the last accepted pose precedes both. Each ObjectID
// is resolved immediately before use. No RID or object escapes the call.
stream::Bind fit_rid;
void sync_fits(Kernel &kernel,V *p,int n) {
    if(!physics_server)physics_server=GlobalGetSingleton(&server);
    // On failure return the first uncommitted command to the script. A
    // stale post epoch is detected by expand_boxes before refit changes
    // the dirty history, so the previous commands never need replaying.
    *p={0,0,1};
    if(!physics_server || !set_transform || !stream::set_spin.fn ||
       !stream::set_velocity.fn || !stream::set_local.fn || !fit_rid.fn)return;
    int j=1;
    while(j<n){
        if(j+2>n)return;
        const V *cmd=p+j;
        uint64_t id=stream::key(cmd[1]);
        if(cmd->x==-1){
            if(j+4>n)return;
            void *b=stream::set_velocity.find(id);
            if(!b)return;
            const void *v[]={cmd+2},*w[]={cmd+3};
            ObjectMethodBindPtrcall(stream::set_velocity.fn,b,v,nullptr);
            ObjectMethodBindPtrcall(stream::set_spin.fn,b,w,nullptr);
            j+=4;
        }else if(cmd->x==-2){
            if(j+6>n)return;
            void *b=stream::set_local.find(id);
            if(!b)return;
            const V pose[4]={{cmd[2].x,cmd[3].x,cmd[4].x},{cmd[2].y,cmd[3].y,cmd[4].y},
                             {cmd[2].z,cmd[3].z,cmd[4].z},cmd[5]};
            const void *args[]={pose};
            ObjectMethodBindPtrcall(stream::set_local.fn,b,args,nullptr);
            j+=6;
        }else{
            if(!(cmd->x>=4 && cmd->x<=n-j-3 && cmd->x==int(cmd->x)))return;
            const V *packet=cmd+3;
            if(!(packet->x==-17 && packet->y>=0 && packet->y<kernel.bodies))return;
            void *body=fit_rid.find(id);
            if(!body)return;
            uint64_t rid=0;
            ObjectMethodBindPtrcall(fit_rid.fn,body,nullptr,&rid);
            if(!rid)return;
            int requested=kernel.expand_boxes(packet,int(cmd->x));
            if(requested<0)return;
            auto &rows=kernel.proxy_rows;
            kernel.refit(rows.data(),int(rows.size()));
            if(!batch_rows(&rid,cmd[2],rows.data()))submit_rows(&rid,cmd[2],rows.data());
            p->x+=rows[0].x;
            p->y+=float(requested)-rows[0].x;
            j+=3+int(cmd->x);
        }
        p->z=float(j);
    }
}
