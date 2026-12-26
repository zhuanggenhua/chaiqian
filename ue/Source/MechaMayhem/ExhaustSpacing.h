#pragma once
namespace CantonExhaust
{
    // Both the distance integrator and optical extinction use centimetres.
    constexpr float Spacing(bool Planned){return Planned?145.f:110.f;}
}
