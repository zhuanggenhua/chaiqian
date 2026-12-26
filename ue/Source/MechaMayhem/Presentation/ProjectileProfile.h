#pragma once

namespace CantonProjectile
{
    // Distances behind the swept nose, in cm. Smoke starts inside the
    // thinning flame instead of running through the rocket and its target.
    constexpr double Nozzle=536.;
    constexpr double PlumeStart=Nozzle+100.;
    constexpr double FlameTip=Nozzle+124.;
    static_assert(Nozzle<PlumeStart&&PlumeStart<FlameTip);
}
