#!/usr/bin/env python3
"""Feasibility of dissolving a precipitate in a complexing reagent, from sourced constants only.

AgX(s) + 2 NH3 <=> Ag(NH3)2+ + X-          K = Ksp * Kf,   s = sqrt(K) * [NH3]
Cu(OH)2(s) + 4 NH3 <=> Cu(NH3)4 2+ + 2 OH-  K = Ksp * Kf,   K = s (2s)^2 / [NH3]^4   (free NH3 held constant)
Prints the molar solubility reached and what fraction of a typical 0.01 mol precipitate (in 100 mL) it could dissolve.
Free-ammonia concentration is taken as the stock concentration (an upper bound: some NH3 is used up). Run: python3 tools/complexation_feasibility.py
"""
import json, math, sys

T = json.load(open("data/generated/complexation_table.json"))
KF = {k: v["kf"] for k, v in T["formation_constants"].items()}
KSP = {k: v["ksp"] for k, v in T["solubility_products"].items() if v.get("ksp")}
PRECIPITATE_M = 0.1  # 0.01 mol of precipitate in 100 mL, an ordinary test-tube amount


def solubility(salt: str, nh3: float) -> float:
    if salt.startswith("Ag"):
        return math.sqrt(KSP[salt] * KF["Ag(NH3)2+"]) * nh3
    if salt == "Cu(OH)2":
        return (KSP[salt] * KF["Cu(NH3)4 2+"] * nh3 ** 4 / 4.0) ** (1.0 / 3.0)
    raise KeyError(salt)


def main() -> int:
    rows = []
    for salt in ("AgCl", "AgBr", "AgI", "Cu(OH)2"):
        for nh3 in (0.1, 1.0, 6.0):
            s = solubility(salt, nh3)
            rows.append((salt, nh3, s, min(1.0, s / PRECIPITATE_M)))
    print("%-8s %8s %12s %10s" % ("salt", "NH3 (M)", "s (mol/L)", "dissolved"))
    for r in rows:
        print("%-8s %8.1f %12.2e %9.1f%%" % (r[0], r[1], r[2], 100 * r[3]))
    # The Library ammonia is 0.1 M: nothing may be generated as complete dissolution there.
    library = [r for r in rows if r[1] == 0.1]
    if any(r[3] >= 0.99 for r in library):
        print("A salt dissolves completely at 0.1 M NH3: a complexation reaction could be generated")
    else:
        print("No sourced complexation dissolves more than 99%% of a 0.1 M precipitate in 0.1 M NH3 (max %.1f%%): none generated." % (100 * max(r[3] for r in library)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
