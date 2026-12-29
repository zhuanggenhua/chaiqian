#pragma once
// Two rigid floor diaphragms translating relative to one another have a
// double-curvature column mode. Parallel posts add their OWN I, not A*d²:
// if the floors do not rotate there is no chord tension/compression pair.
// Effective shear stiffness follows the fixed-end Timoshenko flexibility
// L/(G Av) + L³/(12 E I). See OpenSees ElasticTimoshenkoBeam2d::setUp.
// Here EA/L and shear stiffness are the game's existing post and socket
// tangents. Geometric dimensions come from office/panels.json (metres).
struct MemberSway {
    static constexpr float width=.69f,length=3.26f;
    struct Tangent {
        float k,ratio;
    };
    // The rest section is independent of the changing bearing area.
    struct Section {
        float side=width, span=length;
    };
    static Tangent series(float shear,float axial,Section shape={width,length}){
        float flexural=axial*(shape.side*shape.side/(shape.span*shape.span));
        float fraction=flexural/max(1.e-9f,shear+flexural);
        return {shear*fraction,fraction};
    }
    // Elastic core in parallel with a yielding outer zone. A small
    // unload/reload inside the current elastic domain costs no work.
    // The diameter and clear span map post end strain to displacement:
    // kappa_end=6*drift/L², tensile opening=kappa_end*width/2 * L.
    V slip{};
    static constexpr float cover=.75f; // same remaining chord as face_loss
    static constexpr float first=.036f*(3.6f/6.5f);
    V return_map(V drift,V seat_slip,float shear_fraction,float stiffness,float &work){
        // A sliding seat changes the origin of BOTH branches.
        slip+=-seat_slip;
        float onset=first*length/(3*width*max(.000001f,1-shear_fraction));
        V trial=drift-slip;
        if(trial.dot(trial)>onset*onset){
            V move=trial-trial.cap(onset);
            slip+=move;
            work+=stiffness*cover*onset*move.len();
        }
        return slip*cover;
    }
};
