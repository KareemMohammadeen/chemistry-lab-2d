#!/usr/bin/env python3
"""Deterministic rule-based generator for classroom reactions (Phase 2).

Reads data/generated/species_table.json (curated, sourced inputs) and the element table, and writes
  data/generated/generated_chemicals.json   solution / solid / metal / oxide materials the rules need
  data/generated/generated_reactions.json   real reactions (same schema as data/reactions/*.json)
  data/generated/generated_no_reaction.json explicit "no reaction" pairs
  docs/REACTION_COVERAGE.md                 per-material coverage report
Run:  python3 tools/generate_reactions.py     (output is reproducible; commit the result)
The rules never invent chemistry: a combination the rules cannot classify is reported as 'unmodelled'
and gets neither a reaction nor a no-reaction claim.
"""
import json, math, itertools, glob, os, sys
from fractions import Fraction
from collections import defaultdict
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)
T = json.load(open("data/generated/species_table.json"))
EL = {e["symbol"]: e["atomic_mass_u"]["value"] for e in json.load(open("data/elements/elements.json"))["elements"]}
EL_DENS = {e["symbol"]: (e.get("density_g_cm3") or {}).get("value") for e in json.load(open("data/elements/elements.json"))["elements"]}
SUB = str.maketrans("0123456789", "₀₁₂₃₄₅₆₇₈₉")
TODAY = "2026-12-02"
SRC_SOL = T["sources"]["solubility_rules"]; SRC_H = T["sources"]["formation_enthalpies"]; SRC_T = T["sources"]["cation_and_halide_tests"]
CAT = {c["id"]: c for c in T["cations"]}; AN = {a["id"]: a for a in T["anions"]}
UNMOD = {tuple(p) for p in T["unmodelled_pairs"]["pairs"]}
PCOL = {(e[0], e[1]): e for e in T["precipitate_colours"]["entries"]}

# ------------------------------------------------------------------ existing content (never duplicated)
existing_chem = {os.path.basename(f)[:-5] for f in glob.glob("data/chemicals/*.json")}
existing_chem_data = {i: json.load(open(f"data/chemicals/{i}.json")) for i in existing_chem}
existing_reactions = []
for f in glob.glob("data/reactions/*.json"):
    d = json.load(open(f))
    if "id" in d:
        existing_reactions.append(d)
existing_sets = {frozenset(r["chemical_id"] for r in d.get("reactants", []) if "chemical_id" in r) for d in existing_reactions if d.get("reactants") and d.get("type") != "visual_demo"}

# ------------------------------------------------------------------ chemistry helpers
def sub(s): return s.translate(SUB)
def mass(comp): return sum(EL[e] * n for e, n in comp.items())
def add_comp(a, b, k=1):
    out = dict(a)
    for e, n in b.items(): out[e] = out.get(e, 0) + n * k
    return out
def salt(c_id, a_id):
    c, a = CAT[c_id], AN[a_id]
    g = math.gcd(c["charge"], a["charge"]); nc, na = a["charge"] // g, c["charge"] // g
    def part(sp, n):
        if n == 1: return sp["symbol"], sub(sp["symbol"])
        txt = f"({sp['symbol']}){n}" if sp.get("polyatomic") else f"{sp['symbol']}{n}"
        return txt, sub(txt)
    cf, cd = part(c, nc); af, ad = part(a, na)
    comp = add_comp({e: n * nc for e, n in c["composition"].items()}, {e: n * na for e, n in a["composition"].items()})
    return {"id": f"{c_id}_{a_id}", "formula": cf + af, "display": cd + ad, "comp": comp, "nc": nc, "na": na,
            "name": f"{c['name']} {a['name']}" if c_id != "ammonium" else f"Ammonium {a['name']}"}

def is_soluble(c_id, a_id):
    """LibreTexts solubility rules (SRC_SOL). Ba(OH)2 (about 0.2 mol/L at 20 C) is treated as soluble (baryta).
    Ca(OH)2 (about 0.02 mol/L) and silver acetate (about 0.06 mol/L) cannot form a 0.1 mol/L solution, so they are
    NOT offered as 0.1 M reagents and are generated as precipitates when 0.1 M ions are mixed (Q > Ksp)."""
    c, a = CAT[c_id], AN[a_id]
    if c["group"] in ("alkali", "ammonium"): return True
    if a_id == "acetate": return c_id != "silver"
    if a_id == "nitrate": return True
    if a_id in ("chloride", "bromide", "iodide"): return c_id not in ("silver", "lead_ii")
    if a_id == "sulfate": return c_id not in ("calcium", "barium", "lead_ii", "silver")
    if a_id == "hydroxide": return c_id == "barium"
    # Only meaningful for pairs that pass stable(): Ca, Mg, Ba, Al and Fe(III) sulfides/sulfites are in UNMOD.
    if a_id in ("sulfite", "sulfide"): return c["group"] in ("alkali", "ammonium")
    return False
WEAK_OR_BASIC = ("carbonate", "hydroxide", "phosphate", "chromate", "sulfite", "sulfide")   # salts of weak acids: acid exchange is not modelled here
SRC_SX = T["sources"]["sulfide_and_sulfite_tests"]
def stable(c_id, a_id):
    if (c_id, a_id) in UNMOD: return False
    return True

SALTS = {}
for c in CAT:
    for a in AN:
        if stable(c, a): SALTS[(c, a)] = salt(c, a)
def sid(c, a): return SALTS[(c, a)]["id"]

def nullspace_1d(species):
    """species: list of (composition, side) side=+1 reactant / -1 product. Returns smallest positive integer coefficients."""
    elements = sorted({e for comp, _ in species for e in comp})
    rows = [[Fraction(comp.get(e, 0) * side) for comp, side in species] for e in elements]
    n = len(species); piv = []; r = 0
    for col in range(n):
        p = next((i for i in range(r, len(rows)) if rows[i][col] != 0), None)
        if p is None: continue
        rows[r], rows[p] = rows[p], rows[r]
        rows[r] = [x / rows[r][col] for x in rows[r]]
        for i in range(len(rows)):
            if i != r and rows[i][col] != 0:
                rows[i] = [a - rows[i][col] * b for a, b in zip(rows[i], rows[r])]
        piv.append(col); r += 1
    free = [c for c in range(n) if c not in piv]
    if len(free) != 1: return None
    f = free[0]; sol = [Fraction(0)] * n; sol[f] = Fraction(1)
    for i, col in enumerate(piv): sol[col] = -rows[i][f]
    den = 1
    for x in sol: den = den * x.denominator // math.gcd(den, x.denominator)
    ints = [int(x * den) for x in sol]
    g = 0
    for x in ints: g = math.gcd(g, abs(x))
    ints = [x // g for x in ints]
    if all(x < 0 for x in ints): ints = [-x for x in ints]
    return ints if all(x > 0 for x in ints) else None

# ------------------------------------------------------------------ chemicals needed
chemicals = {}
reaction_ids = set()
def sci(v, status, src, unit): return {"value": v, "status": status, "unit": unit, "source": src}
SAFETY = {"status": "unverified_reference", "summary": "Virtual-only classroom reagent. Real laboratory use needs the supplier's safety data sheet and teacher supervision.",
          "storage": "Closed, labelled container.", "source": "General safety guidance written for this project"}
HAZ = {"lead_ii": "Toxic: virtual use only.", "barium": "Toxic if swallowed: virtual use only.", "silver": "Stains skin and clothing."}
def add_chem(cid, payload):
    if cid in existing_chem or cid in chemicals: return
    payload["id"] = cid; payload["version"] = 1
    chemicals[cid] = payload
def solid_salt(c_id, a_id):
    s = SALTS[(c_id, a_id)]
    if s["id"] in existing_chem: return s["id"]
    col = PCOL.get((c_id, a_id))
    rgb = [0.96, 0.96, 0.94, 1.0]
    if col: h = col[3].lstrip("#"); rgb = [int(h[i:i+2], 16) / 255 for i in (0, 2, 4)] + [1.0]
    elif CAT[c_id].get("aq_colour"): rgb = CAT[c_id]["aq_colour"][:3] + [1.0]
    sol = {"version": 1, "name": s["name"], "short_name": s["name"], "formula": s["formula"], "formula_display": s["display"], "state": "solid",
           "category": "salt", "color": rgb, "color_status": "display",
           "molar_mass_g_mol": sci(round(mass(s["comp"]), 3), "reference", "Sum of IUPAC standard atomic weights (data/elements/elements.json)", "g/mol"),
           "label_lines": [s["name"], s["display"]], "safety": dict(SAFETY, summary="Product material in virtual reactions. " + HAZ.get(c_id, "")),
           "display": {"summary": f"{s['name']} (anhydrous), formed in virtual reactions."},
           "simulation": {"enabled": True, "role": "classroom_product", "scope": "generated by tools/generate_reactions.py", "library": False}}
    if CAT[c_id].get("aq_colour"): sol["solution_color"] = CAT[c_id]["aq_colour"]
    elif AN[a_id].get("aq_colour"): sol["solution_color"] = AN[a_id]["aq_colour"]
    add_chem(s["id"], sol)
    return s["id"]

def solution(c_id, a_id):
    """0.1 mol/L solution reagent of a soluble salt. Existing hand-written solutions are reused."""
    s = SALTS[(c_id, a_id)]; cid = s["id"] + "_0_1m"
    if cid in existing_chem: return cid
    solid_salt(c_id, a_id)
    colour = CAT[c_id].get("aq_colour") or AN[a_id].get("aq_colour") or [0.96, 0.98, 1.0, 0.35]
    basic = a_id == "hydroxide"
    payload = {"name": f"{s['name']}, 0.1 mol/L", "short_name": s["name"], "formula": s["formula"] + "(aq)", "formula_display": s["display"] + "(aq)",
               "state": "liquid", "category": "alkali solution" if basic else "salt solution", "color": colour, "color_status": "display",
               "density_g_ml": sci(1.0, "derived", "Dilute solution treated as water-like for the simulation", "g/mL"),
               "is_aqueous_solvent": True,
               "concentration_mol_per_l": sci(0.1, "reference", "Nominal concentration given by the solution's name", "mol/L"),
               "label_lines": [s["name"], "0.1 mol/L"], "safety": dict(SAFETY, summary="Dilute salt solution. " + HAZ.get(c_id, "")),
               "display": {"summary": f"0.1 mol/L {s['name'].lower()} solution for virtual precipitation, displacement and no-reaction tests."},
               "simulation": {"enabled": True, "role": "classroom_reagent", "scope": "generated by tools/generate_reactions.py", "library": True, "library_tier": "extended"}}
    if basic:
        payload["acid_base"] = {"h_plus_mol_per_l": 0, "oh_minus_mol_per_l": 0.1 * s["na"], "status": "idealised", "note": "Treated as fully dissociated; Ca(OH)2 and Ba(OH)2 are only slightly soluble in reality."}
    add_chem(cid, payload)
    return cid

for m in T["metals"]:
    if m["id"] in existing_chem: continue
    add_chem(m["id"], {"name": m["name"], "short_name": m["name"], "formula": m["symbol"], "formula_display": m["symbol"], "state": "solid", "category": "metal",
        "color": m["colour"], "color_status": "display",
        "density_g_ml": sci(EL_DENS.get(m["symbol"]), "unverified_reference", "Engineering ToolBox element table via data/elements/elements.json", "g/mL"),
        "molar_mass_g_mol": sci(EL[m["symbol"]], "reference", "IUPAC standard atomic weight (data/elements/elements.json)", "g/mol"),
        "label_lines": [m["name"], m["symbol"]], "safety": dict(SAFETY, summary="Metal sample for virtual displacement and acid reactions."),
        "display": {"summary": f"{m['name']} metal for virtual displacement and acid reactions."},
        "simulation": {"enabled": True, "role": "classroom_reagent", "scope": "generated by tools/generate_reactions.py", "library": True}})
for o in T["oxides"]:
    c = CAT[o["cation"]]; g = math.gcd(c["charge"], 2); nc, no = 2 // g, c["charge"] // g
    comp = {c["symbol"]: nc, "O": no}
    fm = (c["symbol"] + (str(nc) if nc > 1 else "")) + "O" + (str(no) if no > 1 else "")
    add_chem(o["id"], {"name": o["name"], "short_name": o["name"], "formula": fm, "formula_display": sub(fm), "state": "solid", "category": "metal oxide",
        "color": o["colour"], "color_status": "display", "molar_mass_g_mol": sci(round(mass(comp), 3), "reference", "Sum of IUPAC standard atomic weights", "g/mol"),
        "label_lines": [o["name"], sub(fm)], "safety": dict(SAFETY, summary="Insoluble oxide powder for virtual reactions with dilute acids."),
        "display": {"summary": f"{o['name']} ({o['colour_name']} powder) for virtual reactions with dilute acids."},
        "simulation": {"enabled": True, "role": "classroom_reagent", "scope": "generated by tools/generate_reactions.py", "library": True}})
    o["_comp"] = comp; o["_formula"] = fm
# special products
add_chem("silver_oxide", {"name": "Silver oxide", "short_name": "Silver oxide", "formula": "Ag2O", "formula_display": "Ag₂O", "state": "solid", "category": "metal oxide",
    "color": [0.35, 0.25, 0.18, 1.0], "color_status": "display", "molar_mass_g_mol": sci(round(mass({"Ag": 2, "O": 1}), 3), "reference", "Sum of IUPAC standard atomic weights", "g/mol"),
    "label_lines": ["Silver oxide", "Ag₂O"], "safety": SAFETY, "display": {"summary": "Brown solid formed when silver ions meet hydroxide ions."},
    "simulation": {"enabled": True, "role": "classroom_product", "scope": "generated by tools/generate_reactions.py", "library": False}})

# ------------------------------------------------------------------ reaction builders
reactions = []; no_reaction = []
CLASS_COUNT = defaultdict(int)
def part(cid, coef, phase, unit, **extra):
    d = {"chemical_id": cid, "coefficient": coef, "phase": phase}
    if unit: d["minimum_amount"] = 1e-06; d["minimum_amount_unit"] = unit
    d.update(extra); return d
def enth(v, note):
    if v is None: return {"value": 0.0, "status": "unknown", "unit": "kJ/mol", "source": note}
    return {"value": round(v, 2), "status": "reference", "unit": "kJ/mol", "condition": "25 °C, per mole of reaction as written", "source": note}
def eq_text(rs, ps):
    def t(x):
        c, f, ph = x; return (str(c) + " " if c != 1 else "") + f + ph
    return " + ".join(t(x) for x in rs) + " → " + " + ".join(t(x) for x in ps)
def emit(rid, rtype, name, level, equation, reactants, products, conditions, tau, observable, observations, explanation, dH=None, dnote="", counts_as="", sources=None):
    if rid in reaction_ids: return
    key = frozenset(r["chemical_id"] for r in reactants)
    if key in existing_sets: return
    reaction_ids.add(rid)
    obs = dict(observable); obs["sources"] = sources or [SRC_SOL]
    if dH is not None and abs(dH) >= 10 and "heat" not in obs: obs["heat"] = "exothermic" if dH < 0 else "endothermic"
    if dH is not None and dH < 0 and obs.get("heat") == "endothermic": del obs["heat"]
    r = {"version": 1, "id": rid, "type": rtype, "name": name, "tier": "stoichiometric_with_timescale", "equation": equation,
         "enthalpy_kj_per_mol": enth(dH, dnote or "No sourced value: heat of this reaction is not modelled"),
         "observations": observations, "explanation": explanation, "level": level,
         "time_constant_s": tau, "reactants": reactants, "products": products, "conditions": conditions,
         "kinetics": {"time_constant_s": tau, "rate_multiplier": 1.0, "status": "placeholder: teaching-pace timescale, not a measured rate"}, "equilibrium": {},
         "observable": obs, "generated_by": "tools/generate_reactions.py", "generator_class": counts_as}
    reactions.append(r); CLASS_COUNT[counts_as] += 1

def dhf_aq(sp): return sp.get("dHf_aq")

LEVEL = "secondary"
# ---- 1. metathesis of two soluble salt solutions (+ acids as H+ salts handled separately)
SOLUBLE = [(c, a) for (c, a) in SALTS if is_soluble(c, a)]
def fate(c_id, a_id):
    """What the swapped ion pair becomes: ('solid', id) | ('dissolved', id) | ('ammonia',) | ('silver_oxide',)"""
    if c_id == "ammonium" and a_id == "hydroxide": return ("ammonia",)
    if c_id == "silver" and a_id == "hydroxide": return ("silver_oxide",)
    if (c_id, a_id) not in SALTS: return ("unmodelled",)
    return ("dissolved" if is_soluble(c_id, a_id) else "solid", (c_id, a_id))

def comp_of(sp): return SALTS[sp]["comp"]
def build_metathesis(p1, p2):
    (c1, a1), (c2, a2) = p1, p2
    f1, f2 = fate(c1, a2), fate(c2, a1)
    if "unmodelled" in (f1[0], f2[0]): return "unmodelled"
    kinds = {f1[0], f2[0]}
    if not (kinds & {"solid", "ammonia", "silver_oxide"}): return None   # nothing leaves solution -> no reaction
    rs = [(comp_of(p1), 1, "S1"), (comp_of(p2), 1, "S2")]
    prods = []
    for f in (f1, f2):
        if f[0] in ("solid", "dissolved"): prods.append((comp_of(f[1]), f))
        elif f[0] == "ammonia": prods += [({"N": 1, "H": 3}, ("gas", "ammonia")), ({"H": 2, "O": 1}, ("liquid", "water"))]
        elif f[0] == "silver_oxide": prods += [({"Ag": 2, "O": 1}, ("solid", "silver_oxide")), ({"H": 2, "O": 1}, ("liquid", "water"))]
    species = [(comp_of(p1), 1), (comp_of(p2), 1)] + [(c, -1) for c, _ in prods]
    co = nullspace_1d(species)
    if co is None: return "unmodelled"
    return rs, prods, co

def describe_product(f, coef):
    if f[0] in ("solid", "dissolved"):
        s = SALTS[f[1]]; return (coef, s["display"], "(s)" if f[0] == "solid" else "(aq)")
    return None

meta_pairs = 0; unmodelled_pairs_meta = []
reagent_solutions = {}
for (c, a) in SOLUBLE: reagent_solutions[(c, a)] = solution(c, a)
for p1, p2 in itertools.combinations(sorted(SOLUBLE), 2):
    if p1[0] == p2[0] or p1[1] == p2[1]: continue
    out = build_metathesis(p1, p2)
    id1, id2 = reagent_solutions[p1], reagent_solutions[p2]
    pair_key = (id1, id2)
    if out == "unmodelled":
        unmodelled_pairs_meta.append(pair_key); continue
    if out is None:
        no_reaction.append({"participants": [id1, id2], "class": "no_exchange",
            "text": f"No reaction: mixing {SALTS[p1]['name'].lower()} and {SALTS[p2]['name'].lower()} solutions gives no visible change.",
            "explanation": f"Swapping partners would give {SALTS[(p1[0],p2[1])]['display']} and {SALTS[(p2[0],p1[1])]['display']}, and both stay dissolved: all the ions remain in solution (spectator ions), so nothing forms or leaves the liquid.",
            "conditions": "room temperature, 0.1 mol/L solutions", "source": SRC_SOL, "status": "reference"})
        continue
    rs, prods, co = out
    # build participants
    reactants = [part(id1, co[0], "liquid", "mL"), part(id2, co[1], "liquid", "mL")]
    products = []; txt_p = []; idx = 2; prec = None; gas = None
    for comp, f in prods:
        cf = co[idx]; idx += 1
        if f[0] == "solid" and isinstance(f[1], tuple): cid = solid_salt(*f[1]); products.append(part(cid, cf, "solid", None)); prec = (f[1], cid); txt_p.append((cf, SALTS[f[1]]["display"], "(s)"))
        elif f[0] == "dissolved": cid = solid_salt(*f[1]); products.append(part(cid, cf, "dissolved", None)); txt_p.append((cf, SALTS[f[1]]["display"], "(aq)"))
        elif f == ("gas", "ammonia"): products.append(part("ammonia", cf, "gas", None, vents_when_open=True)); gas = "ammonia"; txt_p.append((cf, "NH₃", "(g)"))
        elif f == ("liquid", "water"): products.append(part("water", cf, "liquid", None)); txt_p.append((cf, "H₂O", "(l)"))
        elif f == ("solid", "silver_oxide"): products.append(part("silver_oxide", cf, "solid", None)); prec = ((None, None), "silver_oxide"); txt_p.append((cf, "Ag₂O", "(s)"))
    equation = eq_text([(co[0], SALTS[p1]["display"], "(aq)"), (co[1], SALTS[p2]["display"], "(aq)")], txt_p)
    observable = {}; observations = {}
    if prec:
        (pc, pa), pid = prec
        if pid == "silver_oxide": colour, hexc, form = "brown", "#8B5A2B", "fine"
        else:
            e = PCOL.get((pc, pa)); colour, hexc, form = (e[2], e[3], e[4]) if e else ("white", "#F4F4EC", "fine")
        nm = chemicals.get(pid, existing_chem_data.get(pid, {})).get("name", pid)
        observable["precipitate"] = {"chemical_id": pid, "colour": colour, "kind": "precipitate", "form": form,
            "explanation": (f"{nm} is only sparingly soluble in water (about 0.3 g per 100 mL or less), so its ions join into a solid when the solutions are mixed." if pa == "sulfite" else f"{nm} is insoluble in water (solubility rules), so its ions join into a solid when the solutions are mixed.")}
        observations = {"summary": f"A {colour} precipitate forms as the solutions are mixed.", "completed": f"A {colour} solid ({nm.lower()}) has settled out of the mixture.", "precipitate": f"{nm} has formed."}
    if gas:
        observable["gas"] = {"chemical_id": "ammonia", "name": "Ammonia", "formula": "NH₃", "colour": "colourless", "odour": "sharp, pungent", "rate": "slow",
            "test": "damp red litmus paper held in the gas turns blue"}
        observable["odour"] = {"description": "sharp and pungent (ammonia)", "hazard_note": "Ammonia irritates the nose and lungs: never sniff directly."}
        observations.setdefault("summary", "Gentle warming drives off ammonia gas."); observations.setdefault("completed", "Ammonia is released as the mixture is warmed.")
    # colour change of solution when a coloured ion is removed
    for (cc, aa) in (p1, p2):
        if CAT[cc].get("aq_colour") and prec and prec[0][0] == cc:
            nmcol = {"copper_ii": "blue", "iron_ii": "pale green", "iron_iii": "yellow-brown"}.get(cc)
            if nmcol: observable["colour_change"] = {"from_name": nmcol, "to_name": "paler", "to_colour": "#EEF4F8", "explanation": f"The coloured {CAT[cc]['name']} ions leave the solution as the solid forms."}
    conds = [{"type": "temperature", "min": 40.0}] if gas else []
    rid = f"precipitation_{id1[:-5]}__{id2[:-5]}" if not gas else f"gas_evolution_{id1[:-5]}__{id2[:-5]}"
    rtype = "gas_evolution" if gas else "precipitation"
    emit(rid, rtype, f"{SALTS[p1]['name']} with {SALTS[p2]['name'].lower()}", LEVEL, equation, reactants, products, conds, 1.5 if not gas else 20.0,
         observable, observations, "The ions swap partners; the product that is insoluble (or a gas) leaves the solution, the rest stay dissolved as spectator ions." ,
         counts_as="precipitation_by_solubility_rules" if not gas else "ammonium_hydroxide_gas", sources=[SRC_SOL, SRC_T] + ([SRC_SX] if prec and prec[0][1] in ("sulfide", "sulfite") else []))
    meta_pairs += 1

# ---- 2. acids (HCl, HNO3, H2SO4 reuse existing hand-written 0.1 M solutions; acetic is weak)
ACIDS = [("hydrochloric_acid_0_1m", "chloride", 1, True), ("nitric_acid_0_1m", "nitrate", 1, True), ("sulfuric_acid_0_1m", "sulfate", 2, True), ("acetic_acid_0_1m", "acetate", 1, False)]
ACID_NAME = {"chloride": "hydrochloric acid", "nitrate": "nitric acid", "sulfate": "sulfuric acid", "acetate": "acetic acid"}
ACID_F = {"chloride": ("HCl", "HCl"), "nitrate": ("HNO3", "HNO₃"), "sulfate": ("H2SO4", "H₂SO₄"), "acetate": ("CH3COOH", "CH₃COOH")}
for cid, _, _, _ in ACIDS: assert cid in existing_chem, cid
H2 = {"H": 2}

# metal + acid (hydrogen)
for m in ("magnesium", "aluminium", "zinc", "iron_ii"):
    for acid_id, an, nh, strong in ACIDS:
        if an == "acetate" and m not in ("magnesium", "zinc"): continue
        if an == "nitrate": continue                      # dilute nitric acid is an oxidising acid: products depend on conditions, not modelled
        metal_id = CAT[m].get("metal_id", m)
        sp = SALTS[(m, an)]; ac = {"H": nh, **{k: v for k, v in AN[an]["composition"].items()}}
        if an == "acetate": ac = {"C": 2, "H": 4, "O": 2}
        elif an == "chloride": ac = {"H": 1, "Cl": 1}
        elif an == "sulfate": ac = {"H": 2, "S": 1, "O": 4}
        co = nullspace_1d([({CAT[m]["symbol"]: 1}, 1), (ac, 1), (sp["comp"], -1), (H2, -1)])
        if co is None: continue
        sid_ = solid_salt(m, an)
        dH = None; note = ""
        a_h = AN[an].get("dHf_aq")
        if strong or an == "acetate":
            if CAT[m].get("dHf_aq") is not None:
                dH = co[2] * (SALTS[(m, an)]["nc"] and 0)  # placeholder, replaced below
        # Hess with aqueous ions: M + zH+ -> M^z+ + z/2 H2 ; spectator anions cancel. Per mole of reaction as written.
        n_metal_ions = co[2] * SALTS[(m, an)]["nc"]
        if strong:
            dH = n_metal_ions * CAT[m]["dHf_aq"]
            note = f"Hess (aqueous ions; anions are spectators): {n_metal_ions} × ΔfH°({CAT[m]['symbol']}{'' if CAT[m]['charge']==1 else str(CAT[m]['charge'])+'+'},aq) = {dH:.1f} kJ; formation values from OpenStax App. G (fetched {TODAY})"
        else:
            dH = None; note = "weak acid: no sourced value, heat not modelled"
        tau = {"magnesium": 6.0, "zinc": 25.0, "aluminium": 40.0, "iron_ii": 90.0}[m]
        reactants = [part(metal_id, co[0], "solid", "g"), part(acid_id, co[1], "liquid", "mL")]
        products = [part(sid_, co[2], "dissolved", None), part("hydrogen_gas", co[3], "gas", None, vents_when_open=True)]
        eq = eq_text([(co[0], CAT[m]["symbol"], "(s)"), (co[1], ACID_F[an][1], "(aq)")], [(co[2], sp["display"], "(aq)"), (co[3], "H₂", "(g)")])
        obs = {"gas": {"chemical_id": "hydrogen_gas", "name": "Hydrogen", "formula": "H₂", "colour": "colourless", "odour": "odourless",
                       "rate": {"magnesium": "vigorous", "zinc": "steadily", "aluminium": "slow", "iron_ii": "slow"}[m] if an != "acetate" else "slow",
                       "test": "hold a lit splint at the mouth of an upturned tube of the gas: it burns with a squeaky pop"}}
        if m == "iron_ii": obs["colour_change"] = {"from_name": "colourless", "to_name": "pale green", "to_colour": "#DCEBD6", "explanation": "Iron(II) ions form and colour the solution pale green."}
        extra = {"aluminium": " Real aluminium reacts slowly at first because of its protective oxide layer.", "iron_ii": " Iron forms iron(II), not iron(III), with dilute acids."}.get(m, "")
        emit(f"single_displacement_{metal_id}_{acid_id[:-5]}", "single_displacement", f"{CAT[m]['name'].split('(')[0]} metal with {ACID_NAME[an]}", LEVEL, eq, reactants, products, [], tau, obs,
             {"summary": "Bubbles of hydrogen gas form on the metal.", "completed": f"The metal has dissolved, leaving {sp['name'].lower()} in solution.", "gas": "Hydrogen bubbles rise through the liquid."},
             "The metal is more reactive than hydrogen, so it displaces hydrogen from the acid." + extra, dH, note, "metal_acid", [SRC_H, "activity series: " + T["activity_series"]["source"], SRC_T])

# metals that do NOT react with dilute non-oxidising acids
for metal in ("copper", "silver"):
    for acid_id, an, _, _ in ACIDS:
        if an == "nitrate": continue
        no_reaction.append({"participants": [metal, acid_id], "class": "metal_below_hydrogen",
            "text": f"No reaction: {metal} does not react with dilute {ACID_NAME[an]}.",
            "explanation": f"{metal.capitalize()} is below hydrogen in the activity series, so it cannot displace hydrogen from a dilute non-oxidising acid: no bubbles appear.",
            "conditions": "room temperature, dilute acid", "source": T["activity_series"]["source"], "status": "reference"})

# metal displacement from salt solutions
ORDER = T["activity_series"]["order"]; RANK = {c: i for i, c in enumerate(ORDER)}
METAL_OF = {"magnesium": "magnesium", "aluminium": "aluminium", "zinc": "zinc", "iron_ii": "iron", "copper_ii": "copper", "silver": "silver"}
DEPOSIT = {"copper_ii": ("reddish-brown", "copper metal"), "silver": ("grey, feathery crystals", "silver metal"), "lead_ii": ("grey-black, shiny crystals", "lead metal"), "iron_ii": ("grey", "iron metal")}
for (c, a), sol_id in sorted(reagent_solutions.items()):
    if c not in RANK: continue
    if a in WEAK_OR_BASIC: continue   # these solutions come from group 1: skip (cation not displaceable anyway)
    for mc in METAL_OF:
        if mc == c: continue
        if (mc, a) not in SALTS or not is_soluble(mc, a): continue
        metal_id = METAL_OF[mc]
        if RANK[mc] < RANK[c]:
            if c == "lead_ii": deposit_id = None
            deposit_id = {"copper_ii": "copper", "silver": "silver", "iron_ii": "iron"}.get(c)
            if deposit_id is None: continue     # lead metal is not offered as a material: the reaction is not generated
            co = nullspace_1d([({CAT[mc]["symbol"]: 1}, 1), (SALTS[(c, a)]["comp"], 1), (SALTS[(mc, a)]["comp"], -1), ({CAT[c]["symbol"]: 1}, -1)])
            if co is None: continue
            zM, zN = CAT[mc]["charge"], CAT[c]["charge"]
            dH = None; note = ""
            if CAT[mc].get("dHf_aq") is not None and CAT[c].get("dHf_aq") is not None:
                dH = co[2] * SALTS[(mc, a)]["nc"] * CAT[mc]["dHf_aq"] - co[1] * SALTS[(c, a)]["nc"] * CAT[c]["dHf_aq"]
                note = f"Hess (aqueous ions, anions spectator): products {co[2]*SALTS[(mc,a)]['nc']}×ΔfH°({CAT[mc]['symbol']}{zM}+) minus reactants {co[1]*SALTS[(c,a)]['nc']}×ΔfH°({CAT[c]['symbol']}{zN}+); OpenStax App. G (fetched {TODAY})"
            sd = solid_salt(mc, a)
            col, dep_name = DEPOSIT[c]
            obs = {"precipitate": {"chemical_id": deposit_id, "colour": col, "kind": "metal deposit", "form": "coating on the metal",
                                   "explanation": f"The more reactive metal gives electrons to the {CAT[c]['name']} ions, which come out of solution as {dep_name}."}}
            if CAT[c].get("aq_colour"): obs["colour_change"] = {"from_name": {"copper_ii": "blue", "iron_ii": "pale green"}.get(c, "coloured"), "to_name": "colourless" if not CAT[mc].get("aq_colour") else "pale green", "to_colour": "#EEF4F8" if not CAT[mc].get("aq_colour") else "#DCEBD6",
                                                  "explanation": f"The coloured {CAT[c]['name']} ions are used up."}
            tau = {"magnesium": 8.0, "aluminium": 60.0, "zinc": 40.0, "iron_ii": 60.0, "copper_ii": 90.0}[mc]
            extra = " Real aluminium can be slow to start because of its oxide layer." if mc == "aluminium" else ""
            emit(f"single_displacement_{metal_id}_{sol_id[:-5]}", "single_displacement", f"{CAT[mc]['name'].split('(')[0]} displacing {CAT[c]['name']} from {SALTS[(c,a)]['name'].lower()}", LEVEL,
                 eq_text([(co[0], CAT[mc]["symbol"], "(s)"), (co[1], SALTS[(c, a)]["display"], "(aq)")], [(co[2], SALTS[(mc, a)]["display"], "(aq)"), (co[3], CAT[c]["symbol"], "(s)")]),
                 [part(metal_id, co[0], "solid", "g"), part(sol_id, co[1], "liquid", "mL")],
                 [part(sd, co[2], "dissolved", None), part(deposit_id, co[3], "solid", None)], [], tau, obs,
                 {"summary": f"A {col} deposit of {dep_name} forms on the metal.", "completed": f"{dep_name.capitalize()} has been displaced from solution."},
                 "A more reactive metal displaces a less reactive metal from its salt solution." + extra, dH, note, "metal_displacement", [SRC_H, "activity series: " + T["activity_series"]["source"]])
        elif c not in ("sodium", "potassium", "calcium", "barium", "magnesium") and CAT[c].get("metal"):
            pass
        # explicit no-reaction: the metal is LESS reactive than the cation in solution
        if RANK[mc] > RANK[c] or (c in ("calcium", "barium")):
            if (mc in RANK) and c in RANK or c in ("calcium", "barium"):
                no_reaction.append({"participants": [metal_id, sol_id], "class": "metal_below_cation",
                    "text": f"No reaction: {metal_id} cannot displace {CAT[c]['name'].lower().split('(')[0]} ions from solution.",
                    "explanation": f"{metal_id.capitalize()} is less reactive than {CAT[c]['symbol']} in the activity series, so its atoms do not give electrons to the {CAT[c]['name']} ions.",
                    "conditions": "room temperature, 0.1 mol/L solution", "source": T["activity_series"]["source"], "status": "reference"})
for m in ("copper", "silver"):   # group 1 / 2 cations are never displaced by these metals
    for c in ("sodium", "potassium", "ammonium", "calcium", "barium"):
        pass

# acids with salt solutions that give a precipitate (acid as an "H+ salt") + no-reaction with other soluble salts
def acid_salt_exchange(acid_id, an, c, a, sol_id):
    """acid HX + salt MY -> MX + HY : returns precipitate/gas classification or None."""
    if a in WEAK_OR_BASIC: return "other"
    if (c, an) not in SALTS: return "unmodelled"
    # HY must be a strong acid or the exchange is only weak-acid formation (unmodelled here)
    if a == "acetate": return "other"
    return "solid" if not is_soluble(c, an) else "none"
for acid_id, an, nh, strong in ACIDS:
    for (c, a), sol_id in sorted(reagent_solutions.items()):
        kind = acid_salt_exchange(acid_id, an, c, a, sol_id)
        if kind == "solid":
            sp = SALTS[(c, an)]; src = SALTS[(c, a)]
            ah = {"chloride": {"H": 1, "Cl": 1}, "nitrate": {"H": 1, "N": 1, "O": 3}, "sulfate": {"H": 2, "S": 1, "O": 4}, "acetate": {"C": 2, "H": 4, "O": 2}}
            ha = {"chloride": {"H": 1, "Cl": 1}, "bromide": {"H": 1, "Br": 1}, "iodide": {"H": 1, "I": 1}, "nitrate": {"H": 1, "N": 1, "O": 3}, "sulfate": {"H": 2, "S": 1, "O": 4}}
            if a not in ha: continue
            co = nullspace_1d([(ah[an], 1), (src["comp"], 1), (sp["comp"], -1), (ha[a], -1)])
            if co is None: continue
            pid = solid_salt(c, an); e = PCOL.get((c, an)); colour, hexc, form = (e[2], e[3], e[4]) if e else ("white", "#F4F4EC", "fine")
            hname = {"chloride": "HCl", "bromide": "HBr", "iodide": "HI", "nitrate": "HNO₃", "sulfate": "H₂SO₄"}[a]
            if a in ("bromide", "iodide"): continue
            if a == "acetate": continue
            prod_acid = {"chloride": ("hydrochloric_acid_0_1m", "HCl"), "nitrate": ("nitric_acid_0_1m", "HNO₃"), "sulfate": ("sulfuric_acid_0_1m", "H₂SO₄")}[a]
            # the second product is the acid HY, returned to the vessel as its 0.1 mol/L solution (volume = moles / 0.1 mol/L)
            nm = SALTS[(c, an)]["name"]
            emit(f"precipitation_{acid_id[:-5]}__{sol_id[:-5]}", "precipitation", f"{ACID_NAME[an].capitalize()} with {SALTS[(c,a)]['name'].lower()}", LEVEL,
                 eq_text([(co[0], ACID_F[an][1], "(aq)"), (co[1], src["display"], "(aq)")], [(co[2], sp["display"], "(s)"), (co[3], hname, "(aq)")]),
                 [part(acid_id, co[0], "liquid", "mL"), part(sol_id, co[1], "liquid", "mL")], [part(pid, co[2], "solid", None), part(prod_acid[0], co[3], "liquid", None)], [], 1.5,
                 {"precipitate": {"chemical_id": pid, "colour": colour, "kind": "precipitate", "form": form, "explanation": f"{nm} is insoluble (solubility rules); the acid supplies the anion that makes it."}},
                 {"summary": f"A {colour} precipitate forms.", "completed": f"A {colour} solid ({nm.lower()}) has settled out.", "precipitate": f"{nm} has formed."},
                 "The anion from the acid joins the metal ion from the salt and forms an insoluble solid.", None, "", "acid_salt_precipitation", [SRC_SOL, SRC_T])
        elif kind == "none":
            no_reaction.append({"participants": [acid_id, sol_id], "class": "acid_no_exchange",
                "text": f"No reaction: {ACID_NAME[an]} and {SALTS[(c,a)]['name'].lower()} solution do not react.",
                "explanation": "No gas, water or insoluble solid can form when the ions are swapped, so they all stay dissolved.",
                "conditions": "room temperature, 0.1 mol/L solutions", "source": SRC_SOL, "status": "reference"})

# acid + soluble carbonate solutions (CO2)  /  acid + carbonate solids
CO2_OBS = {"chemical_id": "carbon_dioxide", "name": "Carbon dioxide", "formula": "CO₂", "colour": "colourless", "odour": "odourless", "rate": "vigorous", "test": "bubble the gas through limewater: it turns milky (cloudy white)"}
def acid_carbonate(source_id, source_phase, c, source_comp, source_display, source_name, unit, extra_cond):
    for acid_id, an, nh, strong in ACIDS:
        if (c, an) not in SALTS: continue
        sp = SALTS[(c, an)]
        ac = {"chloride": {"H": 1, "Cl": 1}, "nitrate": {"H": 1, "N": 1, "O": 3}, "sulfate": {"H": 2, "S": 1, "O": 4}, "acetate": {"C": 2, "H": 4, "O": 2}}[an]
        co = nullspace_1d([(source_comp, 1), (ac, 1), (sp["comp"], -1), ({"C": 1, "O": 2}, -1), ({"H": 2, "O": 1}, -1)])
        if co is None: continue
        soluble = is_soluble(c, an); sid_ = solid_salt(c, an)
        products = [part(sid_, co[2], "dissolved" if soluble else "solid", None), part("carbon_dioxide", co[3], "gas", None, vents_when_open=True), part("water", co[4], "liquid", None)]
        obs = {"gas": dict(CO2_OBS, rate="vigorous" if source_phase == "liquid" else "steadily")}
        if not soluble: obs["precipitate"] = {"chemical_id": sid_, "colour": "white", "kind": "coating", "form": "an insoluble coat on the carbonate", "explanation": f"{sp['name']} is insoluble, so it coats the carbonate and slows the reaction."}
        emit(f"acid_carbonate_{source_id}__{acid_id[:-5]}", "acid_carbonate", f"{source_name} with {ACID_NAME[an]}", LEVEL,
             eq_text([(co[0], source_display, "(aq)" if source_phase == "liquid" else "(s)"), (co[1], ACID_F[an][1], "(aq)")], [(co[2], sp["display"], "(aq)" if soluble else "(s)"), (co[3], "CO₂", "(g)"), (co[4], "H₂O", "(l)")]),
             [part(source_id, co[0], source_phase, unit), part(acid_id, co[1], "liquid", "mL")], products, [], 4.0 if source_phase == "solid" else 2.0, obs,
             {"summary": "The mixture fizzes as carbon dioxide gas is released.", "completed": "Carbon dioxide bubbles rise through the liquid.", "gas": "Carbon dioxide is bubbling out of the mixture."},
             "A carbonate and an acid make a salt, water and carbon dioxide gas." + ("" if soluble else " The insoluble sulfate coats the solid, so the fizzing soon slows."), None, "", "acid_carbonate", [SRC_SOL, "https://www.creative-chemistry.org.uk/gcse/inorganic/chemical-analysis/gas-tests (fetched 2026-12-02)"])
for c in ("sodium", "potassium", "ammonium"):
    s = SALTS[(c, "carbonate")]; acid_carbonate(reagent_solutions[(c, "carbonate")], "liquid", c, s["comp"], s["display"], s["name"], "mL", [])
for c in ("calcium", "magnesium", "barium", "zinc"):
    if (c, "carbonate") not in SALTS: continue
    s = SALTS[(c, "carbonate")]; sid_ = solid_salt(c, "carbonate")
    if sid_ not in existing_chem and sid_ in chemicals:
        chemicals[sid_]["simulation"]["role"] = "classroom_reagent"; chemicals[sid_]["simulation"]["library"] = True; chemicals[sid_]["category"] = "carbonate"
    acid_carbonate(sid_, "solid", c, s["comp"], s["display"], s["name"], "g", [])

# ---- acid + base (neutralisation)
BASES = [("sodium", "hydroxide"), ("potassium", "hydroxide"), ("barium", "hydroxide")]
for acid_id, an, nh, strong in ACIDS:
    for c, a in BASES:
        base_id = reagent_solutions[(c, a)]; bs = SALTS[(c, a)]; sp = SALTS[(c, an)]
        ac = {"chloride": {"H": 1, "Cl": 1}, "nitrate": {"H": 1, "N": 1, "O": 3}, "sulfate": {"H": 2, "S": 1, "O": 4}, "acetate": {"C": 2, "H": 4, "O": 2}}[an]
        co = nullspace_1d([(ac, 1), (bs["comp"], 1), (sp["comp"], -1), ({"H": 2, "O": 1}, -1)])
        if co is None: continue
        soluble = is_soluble(c, an); sid_ = solid_salt(c, an)
        n_water = co[3]
        dH = -57.62 * n_water if strong else -55.0 * n_water
        note = ("Strong acid + strong base: −57.62 kJ per mole of water formed (https://en.wikipedia.org/wiki/Enthalpy_of_neutralization, fetched 2026-11-08)" if strong
                else "Weak acid: ≈ −55 kJ per mole of water formed, the project's existing classroom approximation") + f"; × {n_water} mol water per mole of reaction"
        obs = {"heat": "exothermic"}
        if not soluble: obs["precipitate"] = {"chemical_id": sid_, "colour": "white", "kind": "precipitate", "form": "fine", "explanation": f"{sp['name']} is insoluble, so it appears as a white solid."}
        products = [part("water", co[3], "liquid", None), part(sid_, co[2], "dissolved" if soluble else "solid", None)]
        emit(f"neutralisation_{acid_id[:-5]}__{base_id[:-5]}", "neutralisation", f"Neutralisation of {ACID_NAME[an]} by {bs['name'].lower()}", LEVEL,
             eq_text([(co[0], ACID_F[an][1], "(aq)"), (co[1], bs["display"], "(aq)")], [(co[2], sp["display"], "(aq)" if soluble else "(s)"), (co[3], "H₂O", "(l)")]),
             [part(acid_id, co[0], "liquid", "mL"), part(base_id, co[1], "liquid", "mL")], products, [], 2.0, obs,
             {"summary": "The acid and the base neutralise each other.", "completed": "The solution has been neutralised.", "heat": "The mixture warms up because neutralisation releases heat."},
             "Hydrogen ions from the acid and hydroxide ions from the base combine to make water; the other ions form a salt.", dH, note, "neutralisation", [SRC_SOL, "https://en.wikipedia.org/wiki/Enthalpy_of_neutralization (fetched 2026-11-08)"])

# ---- acid + metal oxide
OXIDES = [(o["id"], o["cation"], o["_comp"], o["_formula"], o["name"], o["colour_name"], o["needs_warming"]) for o in T["oxides"]]
OXIDES += [("magnesium_oxide", "magnesium", {"Mg": 1, "O": 1}, "MgO", "Magnesium oxide", "white", False), ("calcium_oxide", "calcium", {"Ca": 1, "O": 1}, "CaO", "Calcium oxide", "white", False)]
SOLN_COLOUR = {"copper_ii": ("blue", "#6FB4E8"), "iron_iii": ("yellow-brown", "#E8C77A")}
for oid, c, ocomp, ofm, oname, ocol, warm in OXIDES:
    for acid_id, an, nh, strong in ACIDS:
        if an == "acetate": continue
        sp = SALTS[(c, an)]; ac = {"chloride": {"H": 1, "Cl": 1}, "nitrate": {"H": 1, "N": 1, "O": 3}, "sulfate": {"H": 2, "S": 1, "O": 4}}[an]
        co = nullspace_1d([(ocomp, 1), (ac, 1), (sp["comp"], -1), ({"H": 2, "O": 1}, -1)])
        if co is None: continue
        soluble = is_soluble(c, an); sid_ = solid_salt(c, an)
        obs = {}
        if c in SOLN_COLOUR: obs["colour_change"] = {"from_name": f"{ocol} powder in colourless acid", "to_name": f"{SOLN_COLOUR[c][0]} solution", "to_colour": SOLN_COLOUR[c][1], "explanation": f"{CAT[c]['name']} ions dissolve into the acid and colour the solution."}
        else: obs["colour_change"] = {"from_name": f"{ocol} powder", "to_name": "clear colourless solution" if soluble else "white coating", "to_colour": "#EEF4F8", "explanation": "The powder dissolves as soluble ions form."} if soluble else None
        if obs.get("colour_change") is None: obs.pop("colour_change", None)
        if not soluble: obs["precipitate"] = {"chemical_id": sid_, "colour": "white", "kind": "coating", "form": "an insoluble coat", "explanation": f"{sp['name']} is insoluble and coats the oxide."}
        emit(f"acid_oxide_{oid}__{acid_id[:-5]}", "neutralisation", f"{oname} with {ACID_NAME[an]}", LEVEL,
             eq_text([(co[0], sub(ofm), "(s)"), (co[1], ACID_F[an][1], "(aq)")], [(co[2], sp["display"], "(aq)" if soluble else "(s)"), (co[3], "H₂O", "(l)")]),
             [part(oid, co[0], "solid", "g"), part(acid_id, co[1], "liquid", "mL")], [part(sid_, co[2], "dissolved" if soluble else "solid", None), part("water", co[3], "liquid", None)],
             [{"type": "temperature", "min": 50.0}] if warm else [], 20.0 if warm else 8.0, obs,
             {"summary": "The oxide powder dissolves in the acid.", "completed": "The oxide has reacted with the acid to form a salt and water."},
             "A basic oxide reacts with an acid to make a salt and water." + (" It needs gentle warming to go at a useful speed." if warm else ""), None, "", "acid_oxide", [SRC_SOL])

# ---- dissolved copper sulfate crystals (the classroom path: dissolve CuSO4·5H2O, then react it)
PENTA = "copper_sulfate_pentahydrate"
if PENTA in existing_chem:
    cu_so4 = SALTS[("copper_ii", "sulfate")]
    penta_comp = add_comp(cu_so4["comp"], {"H": 2, "O": 1}, 5)
    for mc in ("magnesium", "aluminium", "zinc", "iron_ii"):
        a = "sulfate"; mid = METAL_OF[mc]
        co = nullspace_1d([({CAT[mc]["symbol"]: 1}, 1), (penta_comp, 1), (SALTS[(mc, a)]["comp"], -1), ({"Cu": 1}, -1), ({"H": 2, "O": 1}, -5)])
        if co is None: continue
        sd = solid_salt(mc, a)
        dH = co[2] * SALTS[(mc, a)]["nc"] * CAT[mc]["dHf_aq"] - co[1] * CAT["copper_ii"]["dHf_aq"]
        emit(f"single_displacement_{mid}_dissolved_copper_sulfate", "single_displacement", f"{CAT[mc]['name'].split('(')[0]} in dissolved blue copper sulfate", LEVEL,
             eq_text([(co[0], CAT[mc]["symbol"], "(s)"), (co[1], "CuSO₄·5H₂O", "(aq)")], [(co[2], SALTS[(mc, a)]["display"], "(aq)"), (co[3], "Cu", "(s)"), (co[4] * 5, "H₂O", "(l)")]),
             [part(mid, co[0], "solid", "g"), part(PENTA, co[1], "dissolved", "g")], [part(sd, co[2], "dissolved", None), part("copper", co[3], "solid", None), part("water", co[4] * 5, "liquid", None)], [], {"magnesium": 8.0, "aluminium": 60.0, "zinc": 40.0, "iron_ii": 60.0}[mc],
             {"precipitate": {"chemical_id": "copper", "colour": "reddish-brown", "kind": "metal deposit", "form": "coating on the metal", "explanation": "The metal displaces copper from the blue solution."},
              "colour_change": {"from_name": "blue", "to_name": "colourless" if mc != "iron_ii" else "pale green", "to_colour": "#EEF4F8" if mc != "iron_ii" else "#DCEBD6", "explanation": "The blue copper(II) ions are used up."}},
             {"summary": "A reddish-brown deposit of copper forms and the blue colour fades.", "completed": "Copper has been displaced from the solution."},
             "A more reactive metal displaces copper from copper sulfate solution made by dissolving the blue crystals.", dH,
             f"Hess (aqueous ions): OpenStax App. G (fetched {TODAY})", "metal_displacement_dissolved_crystals", [SRC_H, "activity series: " + T["activity_series"]["source"]])
    for base_c in ("sodium", "potassium"):
        bs = SALTS[(base_c, "hydroxide")]; bid = reagent_solutions[(base_c, "hydroxide")]
        co = nullspace_1d([(penta_comp, 1), (bs["comp"], 1), (comp_of((base_c, "sulfate")), -1), (comp_of(("copper_ii", "hydroxide")), -1), ({"H": 2, "O": 1}, -5)])
        if co is None: continue
        emit(f"precipitation_dissolved_copper_sulfate__{bid[:-5]}", "precipitation", f"Blue copper sulfate solution with {bs['name'].lower()}", LEVEL,
             eq_text([(co[0], "CuSO₄·5H₂O", "(aq)"), (co[1], bs["display"], "(aq)")], [(co[2], SALTS[(base_c, "sulfate")]["display"], "(aq)"), (co[3], "Cu(OH)₂", "(s)"), (co[4] * 5, "H₂O", "(l)")]),
             [part(PENTA, co[0], "dissolved", "g"), part(bid, co[1], "liquid", "mL")], [part(solid_salt(base_c, "sulfate"), co[2], "dissolved", None), part(solid_salt("copper_ii", "hydroxide"), co[3], "solid", None), part("water", co[4] * 5, "liquid", None)], [], 1.5,
             {"precipitate": {"chemical_id": solid_salt("copper_ii", "hydroxide"), "colour": "light blue", "kind": "precipitate", "form": "gelatinous", "explanation": "Copper(II) hydroxide is insoluble: this is the classic test for Cu²⁺ ions."},
              "colour_change": {"from_name": "blue", "to_name": "paler", "to_colour": "#EEF4F8", "explanation": "Copper ions leave the solution as the solid forms."}},
             {"summary": "A light blue gelatinous precipitate forms.", "completed": "Copper(II) hydroxide has precipitated.", "precipitate": "Copper(II) hydroxide has formed."},
             "Hydroxide ions combine with copper(II) ions to make insoluble copper(II) hydroxide.", None, "", "dissolved_crystal_tests", [SRC_T, SRC_SOL])

# ------------------------------------------------------------------ write
def clean_no_reaction():
    seen = set(); out = []
    for e in no_reaction:
        key = tuple(sorted(e["participants"]))
        if key in seen: continue
        if frozenset(e["participants"]) in existing_sets: continue
        seen.add(key)
        eid = "no_reaction_" + "__".join(p[:-5] if p.endswith("_0_1m") else p for p in sorted(e["participants"]))
        e = dict(e); e["id"] = eid; out.append(e)
    return out
# ------------------------------------------------------------------ redox between solutions (data/generated/redox_table.json)
RX = json.load(open("data/generated/redox_table.json"))
HALF = {h["id"]: h for h in RX["half_reactions"]}
SLOPE = RX["constants"]["nernst_slope_v_at_25c"]["value"]
SRC_RX = HALF["fe3_fe2"]["standard_potential_v"]["source"]
def log10k(ox_id, red_id):
    """log10 K at 25 C for 'oxidant couple takes electrons from reductant couple'; electrons balanced by the lcm."""
    o, r = HALF[ox_id], HALF[red_id]
    n = math.lcm(o["electrons"], r["electrons"]); e = o["standard_potential_v"]["value"] - r["standard_potential_v"]["value"]
    return n * e / SLOPE, e, n
def redox_gate(ox_id, red_id):
    lk, e, n = log10k(ox_id, red_id)
    if lk < RX["gate_log10_k"]: raise SystemExit(f"redox gate failed for {ox_id}/{red_id}: log10 K = {lk:.2f} (E_cell {e:.3f} V)")
    return lk, e
def rx_material(mid):
    m = RX["materials"][mid]
    if mid in chemicals: return mid
    solution_form = mid.startswith("potassium_")
    payload = {"name": m["formula"] if False else mid.replace("_", " ").capitalize(), "short_name": mid.replace("_", " ").capitalize(), "formula": m["formula"], "formula_display": sub(m["formula"]),
               "state": "solid" if solution_form else "solid", "category": "salt", "color": m["colour"], "color_status": "display",
               "molar_mass_g_mol": sci(round(mass(m["comp"]), 3), "reference", "Sum of IUPAC standard atomic weights (data/elements/elements.json)", "g/mol"),
               "label_lines": [mid.replace("_", " ").capitalize(), sub(m["formula"])], "safety": dict(SAFETY, summary="Strong oxidiser, virtual use only. " if solution_form else "Product material in virtual reactions."),
               "display": {"summary": f"{mid.replace('_', ' ').capitalize()} ({m['colour_name']} in solution); colour source: {m['colour_source']}"},
               "solution_color": m["colour"],
               "simulation": {"enabled": True, "role": "classroom_product", "scope": "generated by tools/generate_reactions.py", "library": False}}
    add_chem(mid, payload)
    return mid
def rx_solution(mid):
    cid = mid + "_0_1m"
    if cid in chemicals: return cid
    m = RX["materials"][mid]; rx_material(mid)
    nm = mid.replace("_", " ").capitalize()
    add_chem(cid, {"name": f"{nm}, 0.1 mol/L", "short_name": nm, "formula": m["formula"] + "(aq)", "formula_display": sub(m["formula"]) + "(aq)", "state": "liquid", "category": "oxidising solution",
        "color": m["colour"], "color_status": "display", "density_g_ml": sci(1.0, "derived", "Dilute solution treated as water-like for the simulation", "g/mL"), "is_aqueous_solvent": True,
        "concentration_mol_per_l": sci(0.1, "reference", f"Nominal concentration given by the solution's name; solubility check: {m['solubility']}", "mol/L"),
        "label_lines": [nm, "0.1 mol/L"], "safety": dict(SAFETY, summary="Strong oxidiser, virtual use only; never mix with concentrated acids or organic material."),
        "display": {"summary": f"0.1 mol/L {nm.lower()} ({m['colour_name']}) for virtual redox reactions. Colour source: {m['colour_source']}"},
        "simulation": {"enabled": True, "role": "classroom_reagent", "scope": "generated by tools/generate_reactions.py", "library": True, "library_tier": "extended"}})
    return cid
def rx_balance(react, prods):
    """react/prods: lists of composition dicts. Returns integer coefficients (reactants first) or None."""
    return nullspace_1d([(c, 1) for c in react] + [(c, -1) for c in prods])
RX_NOTE = "Balanced by an atom-conservation solver; E°cell and K from the OpenStax potentials above. Heat of reaction not modelled (no sourced enthalpy)."
def rx_emit(rid, name, eq, reactants, products, obs, observations, explanation, tau, sources, lk, e):
    obs = dict(obs)
    emit(rid, "redox", name, LEVEL, eq, reactants, products, [], tau, obs, observations,
         explanation + f" Standard cell potential E°cell = {e:+.3f} V (log10 K = {lk:.1f} at 25 °C), so the equilibrium lies far to the products (standard conditions; not a rate).", None, RX_NOTE, "redox_solution", [SRC_RX] + sources)

IRON_OXID = {"chloride": "iron_iii_chloride_0_1m", "bromide": "iron_iii_bromide_0_1m", "nitrate": "iron_iii_nitrate_0_1m", "sulfate": "iron_iii_sulfate_0_1m"}
# 1) iron(III) salt + iodide salt -> iron(II) salt + salt of the iodide's cation + iodine
lk1, e1 = redox_gate("fe3_fe2", "i2_i")
for an in ("chloride", "bromide", "nitrate", "sulfate"):
    if ("iron_iii", an) not in reagent_solutions or ("iron_ii", an) not in SALTS: continue
    for (c, a), iod_id in sorted(reagent_solutions.items()):
        if a != "iodide" or c in ("iron_ii", "iron_iii") or (c, an) not in SALTS or not is_soluble(c, an): continue
        fe3, fe2, ca = SALTS[("iron_iii", an)], SALTS[("iron_ii", an)], SALTS[(c, an)]
        co = rx_balance([fe3["comp"], SALTS[(c, "iodide")]["comp"]], [fe2["comp"], ca["comp"], {"I": 2}])
        if co is None: continue
        reactants = [part(reagent_solutions[("iron_iii", an)], co[0], "liquid", "mL"), part(iod_id, co[1], "liquid", "mL")]
        products = [part(solid_salt("iron_ii", an), co[2], "dissolved", None), part(solid_salt(c, an), co[3], "dissolved", None), part("iodine", co[4], "dissolved", None)]
        eq = eq_text([(co[0], fe3["display"], "(aq)"), (co[1], SALTS[(c, "iodide")]["display"], "(aq)")], [(co[2], fe2["display"], "(aq)"), (co[3], ca["display"], "(aq)"), (co[4], "I₂", "(aq)")])
        rx_emit(f"redox_{reagent_solutions[('iron_iii', an)][:-5]}__{iod_id[:-5]}", f"{fe3['name']} with {SALTS[(c, 'iodide')]['name'].lower()}", eq, reactants, products,
                {"colour_change": {"from_name": "pale yellow", "to_name": "brown (iodine)", "to_colour": "#9A5B22", "explanation": "Iron(III) ions oxidise iodide ions to iodine, which colours the solution brown."}},
                {"summary": "The solution turns brown as iodine forms.", "completed": "Iron(III) has been reduced to iron(II) and iodide oxidised to iodine."},
                "Iron(III) ions are strong enough oxidising agents to take electrons from iodide ions: 2 Fe³⁺ + 2 I⁻ → 2 Fe²⁺ + I₂. The other ions are spectators.", 5.0,
                ["Iodine colour: https://edu.rsc.org/download?ac=512084 (RSC halogen displacement worksheet, fetched 2026-12-06)"], lk1, e1)
# 2) copper metal + iron(III) salt -> copper(II) salt + iron(II) salt (copper cannot reduce Fe2+ further: E(Fe2+/Fe) = -0.447 V)
lk2, e2 = redox_gate("fe3_fe2", "cu2_cu")
for an in ("chloride", "bromide", "nitrate", "sulfate"):
    if ("iron_iii", an) not in reagent_solutions or ("copper_ii", an) not in SALTS or ("iron_ii", an) not in SALTS: continue
    fe3, fe2, cu = SALTS[("iron_iii", an)], SALTS[("iron_ii", an)], SALTS[("copper_ii", an)]
    co = rx_balance([{"Cu": 1}, fe3["comp"]], [cu["comp"], fe2["comp"]])
    if co is None: continue
    reactants = [part("copper", co[0], "solid", "g"), part(reagent_solutions[("iron_iii", an)], co[1], "liquid", "mL")]
    products = [part(solid_salt("copper_ii", an), co[2], "dissolved", None), part(solid_salt("iron_ii", an), co[3], "dissolved", None)]
    eq = eq_text([(co[0], "Cu", "(s)"), (co[1], fe3["display"], "(aq)")], [(co[2], cu["display"], "(aq)"), (co[3], fe2["display"], "(aq)")])
    rx_emit(f"redox_copper__{reagent_solutions[('iron_iii', an)][:-5]}", f"Copper metal with {fe3['name'].lower()}", eq, reactants, products,
            {"colour_change": {"from_name": "pale yellow", "to_name": "green-blue", "to_colour": "#7FBF9F", "explanation": "Copper(II) (blue) and iron(II) (pale green) ions replace the yellow iron(III) ions."}},
            {"summary": "The copper slowly dissolves and the solution turns green-blue.", "completed": "Copper has dissolved; iron(III) has been reduced to iron(II)."},
            "Iron(III) ions take electrons from copper metal, but copper cannot reduce iron(II) to iron metal, so the reaction stops at iron(II): Cu + 2 Fe³⁺ → Cu²⁺ + 2 Fe²⁺.", 120.0, [], lk2, e2)
# 3) permanganate / dichromate in acid (0.1 mol/L sulfuric acid) with iron(II) sulfate or potassium iodide
H2SO4 = "sulfuric_acid_0_1m"; WATER = {"H": 2, "O": 1}
fe2so4, fe3so4, k2so4 = SALTS[("iron_ii", "sulfate")], SALTS[("iron_iii", "sulfate")], SALTS[("potassium", "sulfate")]
KI = SALTS[("potassium", "iodide")]
mn, cr = rx_material("manganese_ii_sulfate"), rx_material("chromium_iii_sulfate")
MN = RX["materials"]["manganese_ii_sulfate"]["comp"]; CR = RX["materials"]["chromium_iii_sulfate"]["comp"]
kmno4, k2cr2o7 = rx_solution("potassium_permanganate"), rx_solution("potassium_dichromate")
KMN = RX["materials"]["potassium_permanganate"]["comp"]; KCR = RX["materials"]["potassium_dichromate"]["comp"]; H2SO4C = {"H": 2, "S": 1, "O": 4}
specs = [
  ("mno4_mn2", "fe3_fe2", kmno4, KMN, "KMnO₄", "permanganate", fe2so4, "iron_ii_sulfate_0_1m", [(fe3so4, "solid_salt_fe3")], "purple", "very pale pink", "#F4E4EA", 3.0,
   "Permanganate ions take electrons from iron(II) ions in acid: MnO₄⁻ + 5 Fe²⁺ + 8 H⁺ → Mn²⁺ + 5 Fe³⁺ + 4 H₂O. The purple colour disappears as long as iron(II) is left, which marks the end point of the titration."),
  ("cr2o7_cr3", "fe3_fe2", k2cr2o7, KCR, "K₂Cr₂O₇", "dichromate", fe2so4, "iron_ii_sulfate_0_1m", [], "orange", "green", "#4FA85F", 6.0,
   "Dichromate ions take electrons from iron(II) ions in acid: Cr₂O₇²⁻ + 6 Fe²⁺ + 14 H⁺ → 2 Cr³⁺ + 6 Fe³⁺ + 7 H₂O. The orange solution turns green as chromium(III) forms."),
  ("mno4_mn2", "i2_i", kmno4, KMN, "KMnO₄", "permanganate", KI, "potassium_iodide_0_1m", [], "purple", "brown (iodine)", "#9A5B22", 4.0,
   "Permanganate ions oxidise iodide ions to iodine in acid: 2 MnO₄⁻ + 10 I⁻ + 16 H⁺ → 2 Mn²⁺ + 5 I₂ + 8 H₂O. The purple colour is replaced by brown iodine."),
  ("cr2o7_cr3", "i2_i", k2cr2o7, KCR, "K₂Cr₂O₇", "dichromate", KI, "potassium_iodide_0_1m", [], "orange", "brown-green", "#6B7A2A", 6.0,
   "Dichromate ions oxidise iodide ions to iodine in acid: Cr₂O₇²⁻ + 6 I⁻ + 14 H⁺ → 2 Cr³⁺ + 3 I₂ + 7 H₂O. Brown iodine and green chromium(III) form."),
]
for ox_half, red_half, ox_id, ox_comp, ox_disp, ox_word, red_salt, red_id, _unused, from_name, to_name, to_hex, tau, expl in specs:
    lk, e = redox_gate(ox_half, red_half)
    red_comp = red_salt["comp"]; red_disp = red_salt["display"]
    if ox_half == "mno4_mn2": mn_or_cr, mn_comp = mn, MN
    else: mn_or_cr, mn_comp = cr, CR
    prod_comps = [mn_comp]
    if red_half == "fe3_fe2": prod_comps.append(fe3so4["comp"])
    else: prod_comps.append({"I": 2})
    prod_comps += [k2so4["comp"], WATER]
    co = rx_balance([ox_comp, red_comp, H2SO4C], prod_comps)
    if co is None: raise SystemExit(f"redox balance failed for {ox_id} + {red_id}")
    reactants = [part(ox_id, co[0], "liquid", "mL"), part(red_id, co[1], "liquid", "mL"), part(H2SO4, co[2], "liquid", "mL")]
    products = [part(mn_or_cr, co[3], "dissolved", None)]
    txt_p = [(co[3], sub(RX["materials"]["manganese_ii_sulfate" if ox_half == "mno4_mn2" else "chromium_iii_sulfate"]["formula"]), "(aq)")]
    if red_half == "fe3_fe2":
        products.append(part(solid_salt("iron_iii", "sulfate"), co[4], "dissolved", None)); txt_p.append((co[4], fe3so4["display"], "(aq)"))
    else:
        products.append(part("iodine", co[4], "dissolved", None)); txt_p.append((co[4], "I₂", "(aq)"))
    products += [part(solid_salt("potassium", "sulfate"), co[5], "dissolved", None), part("water", co[6], "liquid", None)]
    txt_p += [(co[5], k2so4["display"], "(aq)"), (co[6], "H₂O", "(l)")]
    eq = eq_text([(co[0], ox_disp, "(aq)"), (co[1], red_disp, "(aq)"), (co[2], "H₂SO₄", "(aq)")], txt_p)
    rid = f"redox_{ox_id[:-5]}__{red_id[:-5]}__sulfuric_acid"
    rx_emit(rid, f"Acidified {ox_word} with {red_disp.replace('(aq)', '')}", eq, reactants, products,
            {"colour_change": {"from_name": from_name, "to_name": to_name, "to_colour": to_hex, "explanation": expl.split(":")[0] + "."}},
            {"summary": f"The {from_name} colour changes to {to_name}.", "completed": f"The {ox_word} has been reduced."}, expl, tau,
            [f"Colours: {RX['materials']['potassium_permanganate' if ox_half == 'mno4_mn2' else 'potassium_dichromate']['colour_source']}", "Product colours: " + RX["materials"]["manganese_ii_sulfate" if ox_half == "mno4_mn2" else "chromium_iii_sulfate"]["colour_source"]], lk, e)

nr = clean_no_reaction()
# a no-reaction claim must never contradict a real reaction (generated or curated)
real_sets = [frozenset(x["chemical_id"] for x in r["reactants"]) for r in reactions] + list(existing_sets)
nr = [e for e in nr if not any(rs <= frozenset(e["participants"]) for rs in real_sets)]
json.dump({"version": 1, "description": "Generated by tools/generate_reactions.py. Do not edit by hand.", "chemicals": list(chemicals.values())},
          open("data/generated/generated_chemicals.json", "w"), ensure_ascii=False, separators=(",", ":"))
json.dump({"version": 1, "description": "Generated by tools/generate_reactions.py. Do not edit by hand.", "reactions": reactions},
          open("data/generated/generated_reactions.json", "w"), ensure_ascii=False, separators=(",", ":"))
json.dump({"version": 1, "status": "generated", "note": "Explicit no-reaction statements generated by solubility/activity-series rules. Do not edit by hand.", "entries": nr},
          open("data/generated/generated_no_reaction.json", "w"), ensure_ascii=False, separators=(",", ":"))

# ------------------------------------------------------------------ coverage report
all_chem = {**existing_chem_data, **chemicals}
react_by = defaultdict(set)
for r in reactions + existing_reactions:
    for p in r.get("reactants", []):
        if "chemical_id" in p: react_by[p["chemical_id"]].add(r["id"])
    if r.get("solute"): react_by[r["solute"]].add(r["id"])
nr_by = defaultdict(set)
for e in nr: [nr_by[p].add(e["id"]) for p in e["participants"]]
for f in ("data/no_reaction/no_reaction_pairs.json",):
    for e in json.load(open(f))["entries"]: [nr_by[p].add(e["id"]) for p in e["participants"]]
series = json.load(open("data/generated/chemical_series_1000.json"))
lines = ["# Reaction coverage report", "", "Generated by `tools/generate_reactions.py` (do not edit by hand).", "",
         f"* Curated reactions (data/reactions): **{len(existing_reactions)}**", f"* Generated real reactions: **{len(reactions)}**",
         f"* Explicit no-reaction pairs (generated + curated): **{len(nr) + len(json.load(open('data/no_reaction/no_reaction_pairs.json'))['entries'])}**",
         f"* Total classified interactions (real + no-reaction): **{len(reactions) + len(existing_reactions) + len(nr) + len(json.load(open('data/no_reaction/no_reaction_pairs.json'))['entries'])}**",
         f"* Generated materials: **{len(chemicals)}** (solutions, solids, metals, oxides)", f"* Unclassified solution pairs (redox/hydrolysis/weak-acid, deliberately not claimed): **{len(unmodelled_pairs_meta)}**", "",
         "## Real reactions by rule class", ""]
for k, v in sorted(CLASS_COUNT.items()): lines.append(f"* `{k}`: {v}")
lines += ["", "## Materials with neither a real reaction nor an explicit no-reaction entry", "",
          "These are *unknown*, not 'inert'. Library materials first.", ""]
missing = sorted(i for i, c in all_chem.items() if c.get("state") != "gas" and not react_by.get(i) and not nr_by.get(i) and c.get("simulation", {}).get("library", True) is not False and c.get("simulation", {}).get("role") == "classroom_reagent")
lines += [f"* {i}" for i in missing] or ["* (none)"]
lines += ["", f"Generated solution series (`chemical_series_1000.json`, {len(series['bases'])} bases × {len(series['concentrations'])} concentrations) are library-hidden concentration variants and are not reaction reagents."]
open("docs/REACTION_COVERAGE.md", "w").write("\n".join(lines) + "\n")
print(json.dumps({"generated_reactions": len(reactions), "no_reaction": len(nr), "chemicals": len(chemicals), "classes": dict(CLASS_COUNT), "unmodelled_pairs": len(unmodelled_pairs_meta), "missing_library_materials": len(missing)}, indent=1))
