#!/usr/bin/env python3
"""Lightweight project validator for Chemistry Lab.

The CI uses this script to catch broken JSON data files without blocking on
older rules that no longer match the current engine/data layout.
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SKIP_JSON = {ROOT / "data/learning/safe_experiments_more9.json"}


def rel(path: Path) -> str:
    return path.relative_to(ROOT).as_posix()


def load_json(relative: str) -> dict:
    return json.loads((ROOT / relative).read_text(encoding="utf-8"))


def check_input_bindings() -> list[str]:
    """Every InputActions constant needs a binding, and every binding needs a constant."""
    source = (ROOT / "scripts/core/input_actions.gd").read_text(encoding="utf-8")
    constants = set(re.findall(r'const\s+\w+\s*:=\s*&"([a-z_]+)"', source))
    bound = set(load_json("data/input/default_bindings.json")["actions"])
    errors = [f"input action '{name}' has no binding" for name in sorted(constants - bound)]
    errors += [f"binding '{name}' has no InputActions constant" for name in sorted(bound - constants)]
    return errors


def check_speed_presets() -> list[str]:
    values = load_json("data/simulation/simulation_constants.json")["values"]
    speeds = values.get("speeds", [])
    errors: list[str] = []
    if 1 not in speeds and 1.0 not in speeds:
        errors.append("simulation speeds must include the normal 1x speed")
    if not any(isinstance(v, (int, float)) and 0 < v < 1 for v in speeds):
        errors.append("simulation speeds must include at least one slow-motion preset below 1x")
    if any(not isinstance(v, (int, float)) or v <= 0 for v in speeds):
        errors.append("simulation speeds must all be positive numbers")
    if speeds != sorted(speeds):
        errors.append("simulation speeds must be listed slowest to fastest")
    return errors


def check_setups() -> list[str]:
    """Setups may only place equipment that exists in data/equipment."""
    known = {p.stem for p in (ROOT / "data/equipment").glob("*.json")}
    errors: list[str] = []
    for path in sorted((ROOT / "data/setups").glob("*.json")):
        for item in json.loads(path.read_text(encoding="utf-8")).get("objects", []):
            if item.get("equipment") not in known:
                errors.append(f"{rel(path)}: unknown equipment '{item.get('equipment')}'")
    return errors


def check_resource_paths() -> list[str]:
    """Every preload/load of a res:// path in scripts must point at an existing file."""
    errors: list[str] = []
    for path in sorted((ROOT / "scripts").rglob("*.gd")):
        for match in re.findall(r'(?:preload|load)\("res://([^"]+)"\)', path.read_text(encoding="utf-8")):
            if not (ROOT / match).exists():
                errors.append(f"{rel(path)}: missing resource res://{match}")
    return errors


def check_workspace_layering() -> list[str]:
    """The workspace lives inside the UI tree, so its z values must be ordered and in range.

    Equipment must stay above the backdrop (z 0) however far from the origin it is, drag and
    effects above equipment, and everything inside Godot's +-4096 z limit.
    """
    source = (ROOT / "scripts/ui/lab_workspace.gd").read_text(encoding="utf-8")
    z = {n: int(v) for n, v in re.findall(r"^const (\w*Z\w*|VIEW_Z_SPAN) := (-?\d+)", source, re.M)}
    errors: list[str] = []
    needed = ["VIEW_Z_BASE", "VIEW_Z_SPAN", "SPECIMEN_Z", "SPECIMEN_DRAG_Z", "DRAG_Z"]
    missing = [n for n in needed if n not in z]
    if missing:
        return [f"lab_workspace.gd is missing z constants: {missing}"]
    if z["VIEW_Z_BASE"] - z["VIEW_Z_SPAN"] <= 0:
        errors.append("equipment z range must stay above the backdrop (z 0)")
    if not z["VIEW_Z_BASE"] + z["VIEW_Z_SPAN"] + 2 < z["SPECIMEN_Z"] < z["SPECIMEN_DRAG_Z"] < z["DRAG_Z"] < 2000:
        errors.append("z order must be equipment < specimens < dragged specimen < dragged equipment < effects (2000)")
    scene = (ROOT / "scenes/main.tscn").read_text(encoding="utf-8")
    if re.search(r'instance=ExtResource\("2"\)\]\s*\nz_index = -', scene):
        errors.append("main.tscn must not give the workspace a negative z_index (it hides the bench behind the stage frame)")
    return errors


def check_ghost_interaction_guards() -> list[str]:
    """Structural guards against objects that are drawn (or hit-tested) for state that no longer exists."""
    workspace = (ROOT / "scripts/ui/lab_workspace.gd").read_text(encoding="utf-8")
    controller = (ROOT / "scripts/interaction/interaction_controller.gd").read_text(encoding="utf-8")
    view = (ROOT / "scripts/ui/equipment_view.gd").read_text(encoding="utf-8")
    main = (ROOT / "scripts/core/main.gd").read_text(encoding="utf-8")
    errors: list[str] = []
    if "bound_equipment_id" not in view or "view.bound_equipment_id != item.equipment_id" not in workspace:
        errors.append("lab_workspace.gd must rebuild a view whose object id now holds different equipment")
    if "state_restored.connect(_on_state_restored)" not in workspace:
        errors.append("lab_workspace.gd must reconcile its views on LabSimulation.state_restored")
    if "state_restored.connect(_on_state_restored)" not in controller:
        errors.append("interaction_controller.gd must reconcile remembered object ids on state_restored")
    body = re.search(r"func object_id_at\(.*?\n\n\n", workspace, re.S)
    if body is None or "is_point_on_stage(point)" not in body.group(0):
        errors.append("object_id_at must refuse points outside the visible stage")
    if "_stage_rect.has_point" in workspace:
        errors.append("lab_workspace.gd must gate pointer input with is_screen_point_on_stage, not the pushed stage copy")
    if "clear_reference_samples" not in controller or "on_lab_replaced" not in main:
        errors.append("Reset and Open experiment must clear reference samples (on_lab_replaced)")
    if re.search(r"(?<!_samples_root\.)add_child\(specimen\)", workspace):
        errors.append("reference samples must be added to the ReferenceSamples node so they can be cleared")
    return errors



def _parse_formula(text: str):
    """Element counts of a simple formula such as Ca(OH)2, CuSO4·5H2O, CH3COOH(aq). None if unparseable."""
    import re
    text = re.sub(r"\((aq|s|l|g)\)$", "", text.replace("₀", "0").replace("₁", "1").replace("₂", "2").replace("₃", "3").replace("₄", "4").replace("₅", "5").replace("₆", "6").replace("₇", "7").replace("₈", "8").replace("₉", "9"))
    text = text.replace(".", "·")
    if "·" in text:
        total: dict = {}
        for i, part in enumerate(text.split("·")):
            m = re.match(r"^(\d+)(.*)$", part) if i else None
            k, body = (int(m.group(1)), m.group(2)) if m else (1, part)
            sub = _parse_formula(body)
            if sub is None:
                return None
            for e, n in sub.items():
                total[e] = total.get(e, 0) + n * k
        return total
    stack = [{}]
    last_element = None
    for token in re.findall(r"[A-Z][a-z]?|\d+|\(|\)", text):
        if token == "(":
            stack.append({})
        elif token == ")":
            stack.append(("close", stack.pop()))
            last_element = None
        elif token.isdigit():
            top = stack.pop()
            if isinstance(top, tuple):
                for e, n in top[1].items():
                    stack[-1][e] = stack[-1].get(e, 0) + n * int(token)
            else:
                if last_element is None:
                    return None
                top[last_element] += int(token) - 1
                stack.append(top)
        else:
            top = stack[-1]
            if isinstance(top, tuple):
                return None
            top[token] = top.get(token, 0) + 1
            last_element = token
    out: dict = {}
    for item in stack:
        d = item[1] if isinstance(item, tuple) else item
        for e, n in d.items():
            out[e] = out.get(e, 0) + n
    return out


def check_generated_reactions() -> list[str]:
    """Generated reaction bundle: known chemicals, atom balance, no-reaction claims never contradict a reaction."""
    errors: list[str] = []
    chem = {p.stem: load_json(rel(p)) for p in sorted((ROOT / "data/chemicals").glob("*.json"))}
    chem.update({c["id"]: c for c in load_json("data/generated/generated_chemicals.json")["chemicals"]})
    reactions = load_json("data/generated/generated_reactions.json")["reactions"]
    unparsed = 0
    reactant_sets = []
    for path in sorted((ROOT / "data/reactions").glob("*.json")):
        d = json.loads(path.read_text(encoding="utf-8"))
        # Electrolysis only runs while a powered cell passes current, so it cannot contradict "mixing gives no reaction".
        if "reactants" in d and d.get("type") not in ("visual_demo", "electrolysis") and all("chemical_id" in r for r in d["reactants"]):
            reactant_sets.append(frozenset(r["chemical_id"] for r in d["reactants"]))
    for r in reactions:
        reactant_sets.append(frozenset(x["chemical_id"] for x in r["reactants"]))
        sides = []
        for side in ("reactants", "products"):
            total: dict = {}
            ok = True
            for p in r[side]:
                c = chem.get(p["chemical_id"])
                if c is None:
                    errors.append(f"generated reaction '{r['id']}' refers to unknown chemical '{p['chemical_id']}'")
                    ok = False
                    continue
                counts = _parse_formula(c.get("formula", ""))
                if counts is None:
                    ok = False
                    continue
                for e, n in counts.items():
                    total[e] = total.get(e, 0) + n * p["coefficient"]
            sides.append(total if ok else None)
        if sides[0] is None or sides[1] is None:
            unparsed += 1
        elif sides[0] != sides[1]:
            errors.append(f"generated reaction '{r['id']}' is not atom-balanced: {sides[0]} vs {sides[1]}")
        if not r.get("observable", {}).get("sources"):
            errors.append(f"generated reaction '{r['id']}' has no observable sources")
    for e in load_json("data/generated/generated_no_reaction.json")["entries"]:
        for part in e["participants"]:
            if part not in chem:
                errors.append(f"generated no-reaction '{e['id']}' refers to unknown chemical '{part}'")
        if any(rs and rs <= frozenset(e["participants"]) for rs in reactant_sets):
            errors.append(f"generated no-reaction '{e['id']}' contradicts a reaction")
    if unparsed > len(reactions) * 0.1:
        errors.append(f"{unparsed} generated reactions could not be balance-checked (formula parser gaps)")
    return errors

def check_reactions() -> list[str]:
    """Static consistency of reaction definitions, the V3 registry and chemical data."""
    errors: list[str] = []
    registry = load_json("data/reaction_registry_v3.json")
    handlers = registry.get("handlers", {})
    entries = {entry["id"]: entry for entry in registry.get("reactions", [])}
    chemicals = {p.stem: load_json(rel(p)) for p in sorted((ROOT / "data/chemicals").glob("*.json"))}
    chemicals.update({c["id"]: c for c in load_json("data/generated/generated_chemicals.json").get("chemicals", [])})
    compounds = {}
    for path in sorted((ROOT / "data/compounds").glob("*.json")):
        data = json.loads(path.read_text(encoding="utf-8"))
        compounds[data.get("id", path.stem)] = data
    definitions = {}
    for path in sorted((ROOT / "data/reactions").glob("*.json")):
        data = json.loads(path.read_text(encoding="utf-8"))
        if "reactions" in data or data.get("id") is None:
            continue  # the legacy index file lists reactions; it is not a definition
        definitions[data["id"]] = data
        if path.stem != data["id"]:
            errors.append(f"{rel(path)}: file name does not match id '{data['id']}'")
    supported_conditions = {"temperature", "pressure", "ph", "closed_system", "catalyst"}
    for reaction_id, data in definitions.items():
        entry = entries.get(reaction_id)
        if entry is None:
            errors.append(f"reaction '{reaction_id}' is not in the V3 registry")
            continue
        handler = handlers.get(entry.get("handler_id"))
        if handler is None:
            errors.append(f"reaction '{reaction_id}' uses unknown handler '{entry.get('handler_id')}'")
        elif handler.get("reaction_type") != data.get("type"):
            errors.append(f"reaction '{reaction_id}' has type '{data.get('type')}' but its handler expects '{handler.get('reaction_type')}'")
        enabled = bool(entry.get("enabled", False))
        if not enabled and not entry.get("disabled_reason"):
            errors.append(f"reaction '{reaction_id}' is disabled without a disabled_reason")
        if data.get("type") == "visual_demo":
            continue
        participants = list(data.get("reactants", [])) + list(data.get("products", []))
        for key in ("solute", "substance"):
            if data.get(key):
                participants.append({"chemical_id": data[key], "phase": "solid" if key == "solute" else "liquid"})
        for participant in participants:
            chemical = chemicals.get(participant.get("chemical_id"))
            if chemical is None:
                errors.append(f"reaction '{reaction_id}' refers to unknown chemical '{participant.get('chemical_id')}'")
                continue
            if enabled and data.get("reactants") and participant.get("phase") != "gas":
                # Mirrors ReactionEngineFinal._moles_per_ledger_unit: a prepared solution needs its
                # concentration, anything else needs a molar mass on the chemical or its compound record.
                has_mass = "molar_mass_g_mol" in chemical or "molar_mass_g_mol" in compounds.get(participant["chemical_id"], {})
                is_solution = participant.get("phase") == "liquid" and "concentration_mol_per_l" in chemical
                if not (has_mass or is_solution):
                    errors.append(f"enabled reaction '{reaction_id}': '{participant['chemical_id']}' has no molar mass or solution concentration for mole conversion")
        if enabled:
            for condition in data.get("conditions", []):
                if not isinstance(condition, dict) or condition.get("type") not in supported_conditions:
                    errors.append(f"enabled reaction '{reaction_id}' has an unsupported condition {condition}")
    for reaction_id in entries:
        if reaction_id not in definitions:
            errors.append(f"registry entry '{reaction_id}' has no definition file")
    return errors


def check_thermal_data() -> list[str]:
    """Thermal/phase data: every number is sourced and status-tagged, and physically plausible.

    Mirrors ThermalProfile / BinaryMeltSystem in GDScript. Nothing here invents data; it only
    refuses entries that lack provenance or that contradict basic physics.
    """
    errors: list[str] = []
    allowed_status = {"reference", "derived", "unverified_reference", "placeholder"}
    chemicals = {p.stem: load_json(rel(p)) for p in sorted((ROOT / "data/chemicals").glob("*.json"))}
    value_keys = (
        "enthalpy_fusion_j_per_g", "enthalpy_vaporization_j_per_g",
        "specific_heat_solid_j_per_g_k", "specific_heat_liquid_j_per_g_k", "specific_heat_gas_j_per_g_k",
        "density_solid_g_ml", "density_liquid_g_ml",
    )

    def number(entry):
        return entry.get("value") if isinstance(entry, dict) else entry

    for name, data in chemicals.items():
        thermal = data.get("thermal")
        if thermal is None:
            continue
        where = f"data/chemicals/{name}.json thermal"
        family = thermal.get("family")
        if family:
            root = chemicals.get(family)
            if root is None or "thermal" not in root or "family" in root["thermal"]:
                errors.append(f"{where}: family '{family}' is not a thermal root")
            elif name not in root["thermal"].get("phases", {}).values():
                errors.append(f"{where}: '{family}' does not list '{name}' in its phases")
            continue
        for key in value_keys:
            if key not in thermal:
                continue
            entry = thermal[key]
            if not isinstance(entry, dict):
                errors.append(f"{where}.{key}: needs value, unit, status and source")
                continue
            if entry.get("status") not in allowed_status:
                errors.append(f"{where}.{key}: status must be one of {sorted(allowed_status)}")
            if not str(entry.get("source", "")).strip():
                errors.append(f"{where}.{key}: no source")
            if not str(entry.get("unit", "")).strip():
                errors.append(f"{where}.{key}: no unit")
            if not isinstance(entry.get("value"), (int, float)) or entry["value"] <= 0:
                errors.append(f"{where}.{key}: value must be a positive number")
        for phase, member in thermal.get("phases", {}).items():
            if phase not in ("solid", "liquid", "gas"):
                errors.append(f"{where}.phases: unknown phase '{phase}'")
            if member not in chemicals:
                errors.append(f"{where}.phases: unknown chemical '{member}'")
            elif member != name and chemicals[member].get("thermal", {}).get("family") != name:
                errors.append(f"{where}.phases: '{member}' must declare thermal.family '{name}'")
        melting = number(data.get("melting_point_c"))
        boiling = number(data.get("boiling_point_c"))
        if "enthalpy_fusion_j_per_g" in thermal and melting is None:
            errors.append(f"{where}: a heat of fusion needs a melting_point_c on the chemical")
        if "enthalpy_vaporization_j_per_g" in thermal and boiling is None:
            errors.append(f"{where}: a heat of vaporisation needs a boiling_point_c on the chemical")
        if "enthalpy_vaporization_j_per_g" in thermal and number(data.get("molar_mass_g_mol")) is None \
                and not (ROOT / f"data/compounds/{name}.json").exists():
            errors.append(f"{where}: boiling needs a molar mass (chemical or compound record)")
        if melting is not None and boiling is not None and melting >= boiling:
            errors.append(f"{where}: melting point must be below the boiling point")
        vapor = thermal.get("vapor_pressure")
        if vapor:
            if vapor.get("model") != "antoine_log10_bar_kelvin" or vapor.get("status") not in allowed_status \
                    or not str(vapor.get("source", "")).strip():
                errors.append(f"{where}.vapor_pressure: needs the antoine_log10_bar_kelvin model, a status and a source")
            else:
                lo, hi = vapor["t_min_k"], vapor["t_max_k"]
                # Evaluate at the boiling point, or at the edge of the fit when that is within 1 K of it.
                if boiling is not None:
                    kelvin = min(boiling + 273.15, hi)
                    if lo <= kelvin and boiling + 273.15 - kelvin <= 1.0:
                        kpa = 100.0 * 10 ** (vapor["a"] - vapor["b"] / (kelvin + vapor["c"]))
                        if abs(kpa - 101.325) / 101.325 > 0.03:
                            errors.append(f"{where}.vapor_pressure: gives {kpa:.1f} kPa near the boiling point, expected about 101.3")
        if "specific_heat_liquid_j_per_g_k" in thermal and number(thermal["specific_heat_liquid_j_per_g_k"]) > 10:
            errors.append(f"{where}: a liquid specific heat above 10 J/(g K) is implausible; check the unit")

    systems_path = ROOT / "data/materials/binary_systems.json"
    if systems_path.exists():
        for system in load_json(rel(systems_path)).get("systems", []):
            sid = system.get("id", "?")
            if system.get("kind") != "eutectic":
                errors.append(f"binary system '{sid}': only 'eutectic' is implemented")
                continue
            parts = []
            for key in ("component_a", "component_b"):
                component = chemicals.get(system.get(key))
                if component is None or "thermal" not in component or "family" in component["thermal"]:
                    errors.append(f"binary system '{sid}': {key} needs a chemical with its own thermal block")
                    continue
                if number(component.get("melting_point_c")) is None or "enthalpy_fusion_j_per_g" not in component["thermal"]:
                    errors.append(f"binary system '{sid}': {key} needs a melting point and heat of fusion")
                    continue
                parts.append(number(component["melting_point_c"]))
            te = number(system.get("eutectic_temperature_c"))
            xe = number(system.get("eutectic_mass_fraction_b"))
            for key in ("eutectic_temperature_c", "eutectic_mass_fraction_b"):
                entry = system.get(key)
                if not isinstance(entry, dict) or entry.get("status") not in allowed_status or not str(entry.get("source", "")).strip():
                    errors.append(f"binary system '{sid}'.{key}: needs a status and a source")
            if te is None or xe is None or not 0 < xe < 1:
                errors.append(f"binary system '{sid}': eutectic composition must lie strictly between 0 and 1")
            elif len(parts) == 2 and te >= min(parts):
                errors.append(f"binary system '{sid}': the eutectic must lie below both melting points")
    return errors


def main() -> int:
    errors: list[str] = []

    for path in sorted(ROOT.rglob("*.json")):
        if path in SKIP_JSON:
            continue
        try:
            json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            errors.append(f"{rel(path)}: invalid JSON ({exc})")

    errors.extend(check_input_bindings())
    errors.extend(check_speed_presets())
    errors.extend(check_setups())
    errors.extend(check_resource_paths())
    errors.extend(check_workspace_layering())
    errors.extend(check_ghost_interaction_guards())
    errors.extend(check_reactions())
    errors.extend(check_generated_reactions())
    errors.extend(check_thermal_data())

    if errors:
        for error in errors:
            print(f"ERROR {error}")
        print(f"{len(errors)} JSON error(s) detected")
        return 1

    print("Validation passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
