#pragma once
#include <algorithm>
#include <cmath>

// Reduced two-span RC backbone. NIST publication 914256, figs 8,11,12.
// The test reports the central displacement, NOT local bar elongation.
// Use d/span as a proxy for differential settlement of adjacent bays.
// Only the monotonic envelope is measured. Unload on the initial tangent
// until loss of tension, keeping a separate slack interval for each face.
struct RcSpan {
    static constexpr float span=6.096f, peak=.127f/span, valley=.406f/span,
                           rupture=1.090f/span, last=1.130f/span;
    static constexpr float concrete=27.6f, steel=414.f; // specified MPa
    static constexpr float first=296.f, trough=196.f, maximum=547.f; // kN, two beams
    static constexpr float bay_tonnes=6.48f*5.23f*.34f*2.4f;
    float reached=0,extreme[2]{};
    float remaining()const{return reached>=last?0.f:reached>=rupture?.5f:1.f;}

    static float force(float x,float fc=concrete,float fy=steel){
        // Scale the crushing branch by concrete strength and the gain
        // from catenary action by steel grade. No double-counted dowel.
        float c=fc/concrete, y=fy/steel;
        if(x<peak)return first*c*x/peak;
        if(x<valley)return c*(first+(trough-first)*(x-peak)/(valley-peak));
        float rise=(maximum-trough)*y;
        if(x<rupture)return trough*c+rise*(x-valley)/(rupture-valley);
        // Staggered release of two tension paths. Residual share after
        // the first rupture is modelled, not an extra measured point.
        if(x<last)return .5f*(trough*c+rise);
        return 0;
    }
    float response(float deflection,float length,float section){
        float x=std::abs(deflection)/length;
        float &limit=extreme[deflection<0];
        limit=std::max(limit,x);
        reached=std::max(reached,limit);
        if(reached>=last || x==0)return 0;
        float pull=force(limit)-(limit-x)*(first/peak);
        if(reached>=rupture && limit<rupture)pull*=.5f;
        return std::copysign(std::max(0.f,pull)*section,deflection);
    }
};
