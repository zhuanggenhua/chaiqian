"""Python 3.12 + openseespywin 3.8.0.0. Run with path to rc_span.exe.
NIST publication 914256, figs 8 and 11. This is a backbone fit, not an
independent validation. Unloading is a separate out-of-fit comparison.
"""
import statistics
import subprocess
import sys
import openseespywin as ops

def compare(exe):
    report = subprocess.run([exe], capture_output=True, text=True)
    ops.wipe()
    ops.uniaxialMaterial("Hysteretic", 1, 296., .127, 196., .406, 547., 1.090,
                         -296., -.127, -196., -.406, -547., -1.090, 1., 1., 0., 0.)
    ops.testUniaxialMaterial(1)
    timings = [[], []]
    deviations = [[], []]
    print("d_m  OpenSees_kN  previous_kN  current_kN  tensile_share")
    for row in report.stdout.splitlines():
        if row.startswith("100k"):
            _, flag, timing, _ = row.split()
            timings[int(flag[-1])].append(float(timing[3:]))
            continue
        if not row.startswith("sample"):
            print(row)
            continue
        d, old, new, share = map(float,row.split()[1:])
        ops.setStrain(d)
        ref = ops.getStress()
        if share == 1. and d != .7:
            for bucket, value in zip(deviations,(old,new)):
                bucket.append(abs(value-ref))
        print(f"{d:.5f} {ref if share==1 else 'post rupture':>12} {old:10.2f} {new:10.2f} {share:5.2f}")
    for mode, errors, times in zip(["old","current"],deviations,timings):
        print(mode,"backbone MAE",round(statistics.mean(errors),3),
              "100k median/max ms",statistics.median(times),max(times))
    return report.returncode or int(max(deviations[1])>.03)

if __name__ == "__main__":
    raise SystemExit(compare(sys.argv[1]))
