#!/usr/bin/env python3
"""Independent atom-balance audit of every generated redox reaction.

Does not reuse the generator's nullspace solver: it parses each participant's formula
from the chemical data and compares atom totals on both sides. Run: python3 tests/check_redox_balance.py
"""
import glob, json, re, sys
from collections import Counter

ROOT = __file__.rsplit("/tests/", 1)[0]


def load_chemicals():
    chem = {}
    for f in glob.glob(ROOT + "/data/chemicals/**/*.json", recursive=True) + [ROOT + "/data/generated/generated_chemicals.json"]:
        j = json.load(open(f))
        items = j if isinstance(j, list) else j.get("chemicals", [j])
        if isinstance(items, dict):
            items = [dict(v, id=k) for k, v in items.items() if isinstance(v, dict)]
        for c in items:
            if isinstance(c, dict) and "id" in c:
                chem[c["id"]] = c
    return chem


def parse(s):
    s = s.replace("(aq)", "").replace("(s)", "").replace("(l)", "").replace("(g)", "")
    def rec(i):
        cnt = Counter()
        while i < len(s):
            if s[i] == "(":
                sub, i = rec(i + 1)
                m = re.match(r"\d+", s[i:]); n = int(m.group()) if m else 1
                i += len(m.group()) if m else 0
                for a, b in sub.items():
                    cnt[a] += b * n
            elif s[i] == ")":
                return cnt, i + 1
            else:
                m = re.match(r"([A-Z][a-z]?)(\d*)", s[i:])
                cnt[m.group(1)] += int(m.group(2) or 1); i += len(m.group())
        return cnt, i
    return rec(0)[0]


def main():
    chem = load_chemicals()
    d = json.load(open(ROOT + "/data/generated/generated_reactions.json"))
    rs = [x for x in (d if isinstance(d, list) else d["reactions"]) if x["type"] == "redox"]
    bad = 0
    for r in rs:
        sides = []
        for side in (r["reactants"], r["products"]):
            c = Counter()
            for p in side:
                for a, b in parse(chem[p["chemical_id"]]["formula"]).items():
                    c[a] += b * p["coefficient"]
            sides.append(c)
        if sides[0] != sides[1]:
            bad += 1
            print("IMBALANCE", r["id"], dict(sides[0]), dict(sides[1]))
    print("%d redox reaction(s) checked, %d unbalanced" % (len(rs), bad))
    return 1 if bad or not rs else 0


if __name__ == "__main__":
    sys.exit(main())
