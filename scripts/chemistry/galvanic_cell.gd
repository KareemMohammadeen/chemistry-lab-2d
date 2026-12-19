class_name GalvanicCell
extends RefCounted
## Physics and ledger bookkeeping for a galvanic cell: two half-cells (each an ordinary vessel holding a
## metal electrode and a solution of its own ions), a salt bridge (a vessel holding a spectator electrolyte)
## and a meter. Data: data/electrochemistry/galvanic_couples.json. Decision D-036.
##
## The cell potential is Ecell = Ecathode - Eanode, with each half-cell potential from the Nernst equation,
## E = E0 + (R T / z F) ln [M^z+]  (molarity stands in for activity, so the value is approximate at high
## concentration). Discharge follows Faraday's law, n_e = I dt / F, and moves exactly n_e mol of charge:
##   anode    M(s) -> M^z+ + z e-       the metal dissolves; its ions are joined by the bridge's anions
##   cathode  M'^z+ + z e- -> M'(s)     the metal plates out; its own anions are joined by the bridge's cations
##   bridge   gives n_e mol of cations to the cathode and n_e mol of charge in anions to the anode
## so every ion, every electron and every charge is accounted for. Pure functions of vessel state: nothing is
## stored here, which is why undo/redo and save/load need no extra work.

const EPSILON := 1.0e-9
const WATER_ID := "water"

var _db: ContentDatabase
var _couples: Dictionary = {}              # couple id -> entry
var _couple_by_metal: Dictionary = {}      # metal chemical id -> couple id
var _couples_by_cation: Dictionary = {}   # cation species -> couple entry
var _spectator_charge: Dictionary = {}
var _salts: Array = []
var _salt_by_pair: Dictionary = {}         # "cation|anion" -> salt entry
var _spectators: Array = []
var _insoluble: Array = []
var _gas_constant: float = 8.314462618
var _standard_temperature_k: float = 298.15


func _init(database: ContentDatabase, data: Dictionary) -> void:
	_db = database
	var constants: Dictionary = data.get("constants", {})
	_gas_constant = DataValue.number(constants, "gas_constant_j_per_mol_k", _gas_constant)
	_standard_temperature_k = DataValue.number(constants, "standard_temperature_k", _standard_temperature_k)
	for entry_value in data.get("couples", []):
		var entry: Dictionary = entry_value
		_couples[str(entry.get("id", ""))] = entry
		_couple_by_metal[str(entry.get("metal_chemical", ""))] = str(entry.get("id", ""))
		_couples_by_cation[str(entry.get("cation_species", ""))] = entry
	for salt_value in data.get("salts", []):
		var salt: Dictionary = salt_value
		_salts.append(salt)
		_salt_by_pair["%s|%s" % [salt.get("cation_species", ""), salt.get("anion_species", "")]] = salt
	for spectator in data.get("spectator_cations", []):
		_spectators.append(str((spectator as Dictionary).get("species", "")))
		_spectator_charge[str((spectator as Dictionary).get("species", ""))] = int((spectator as Dictionary).get("charge", 0))
	var pairs: Dictionary = data.get("insoluble_pairs", {})
	_insoluble = pairs.get("pairs", [])


## Problems with the data itself (unknown chemicals, bad numbers), for ContentDatabase.errors.
func validate() -> PackedStringArray:
	var problems := PackedStringArray()
	for couple_id in _couples.keys():
		var couple: Dictionary = _couples[couple_id]
		for key in ["metal_chemical", "cation_species", "charge", "electrons"]:
			if not couple.has(key):
				problems.append("Galvanic couple '%s' lacks '%s'." % [couple_id, key])
		if int(couple.get("charge", 0)) != int(couple.get("electrons", -1)):
			problems.append("Galvanic couple '%s': charge and electrons differ (the model assumes M -> M^z+ + z e-)." % couple_id)
		if _db.get_chemical(str(couple.get("metal_chemical", ""))) == null:
			problems.append("Galvanic couple '%s' uses unknown metal '%s'." % [couple_id, couple.get("metal_chemical", "")])
		if float(couple.get("electrons", 0)) <= 0.0:
			problems.append("Galvanic couple '%s' needs a positive electron count." % couple_id)
		if is_nan(DataValue.number(couple, "standard_potential_v", NAN)):
			problems.append("Galvanic couple '%s' has no standard potential." % couple_id)
	for salt in _salts:
		var solid_id := str(salt.get("solid", ""))
		if _db.get_chemical(solid_id) == null:
			problems.append("Galvanic salt '%s' is not a chemical." % solid_id)
		var solution_id := _solution_id(salt)
		if solution_id != "" and _db.get_chemical(solution_id) == null:
			problems.append("Galvanic salt '%s' names unknown solution '%s'." % [solid_id, solution_id])
		if int(salt.get("cation_count", 0)) <= 0 or int(salt.get("anion_count", 0)) <= 0 or int(salt.get("anion_charge", 0)) <= 0:
			problems.append("Galvanic salt '%s' needs positive ion counts." % solid_id)
			continue
		var cation_species := str(salt.get("cation_species", ""))
		var cation_charge := 0
		if _couples_by_cation.has(cation_species):
			cation_charge = int((_couples_by_cation[cation_species] as Dictionary).get("charge", 0))
		elif _spectators.has(cation_species):
			cation_charge = int(_spectator_charge.get(cation_species, 0))
		if cation_charge <= 0:
			problems.append("Galvanic salt '%s' has a cation '%s' that is neither a couple nor a spectator." % [solid_id, cation_species])
		elif cation_charge * int(salt["cation_count"]) != int(salt["anion_charge"]) * int(salt["anion_count"]):
			problems.append("Galvanic salt '%s' is not electrically neutral." % solid_id)
	return problems


## A salt's solution chemical id, or "" when it has none (the data holds null).
func _solution_id(salt: Dictionary) -> String:
	var value: Variant = salt.get("solution")
	return "" if value == null else str(value)


func has_couple_for_metal(chemical_id: String) -> bool:
	return _couple_by_metal.has(chemical_id)


# ---------------------------------------------------------------- inventory

## Every salt of `cation_species` (or, when empty, of any species) in the vessel, with its amount in mol.
## Each entry: {"salt", "source" ("liquid"/"dissolved"), "id", "amount", "salt_mol"}.
func salt_inventory(vessel: VesselState, cation_species: String) -> Array:
	var found: Array = []
	for salt in _salts:
		if cation_species != "" and str(salt["cation_species"]) != cation_species:
			continue
		var solution_id := _solution_id(salt)
		if solution_id != "" and vessel.liquids.has(solution_id):
			var chemical := _db.get_chemical(solution_id)
			var millilitres := float(vessel.liquids[solution_id])
			if chemical != null and chemical.concentration_mol_per_l > 0.0 and millilitres > 0.0:
				found.append({"salt": salt, "source": "liquid", "id": solution_id, "amount": millilitres,
					"salt_mol": millilitres / 1000.0 * chemical.concentration_mol_per_l})
		var solid_id := str(salt["solid"])
		if vessel.dissolved.has(solid_id):
			var molar_mass := _db.molar_mass_g_mol(solid_id)
			var grams := float(vessel.dissolved[solid_id])
			if is_finite(molar_mass) and molar_mass > 0.0 and grams > 0.0:
				found.append({"salt": salt, "source": "dissolved", "id": solid_id, "amount": grams, "salt_mol": grams / molar_mass})
	return found


## Total moles of a species (cation or anion) across the vessel's salts.
func species_moles(vessel: VesselState, species: String) -> float:
	var total := 0.0
	for entry_value in salt_inventory(vessel, ""):
		var entry: Dictionary = entry_value
		var salt: Dictionary = entry["salt"]
		if str(salt["cation_species"]) == species:
			total += float(entry["salt_mol"]) * int(salt["cation_count"])
		if str(salt["anion_species"]) == species:
			total += float(entry["salt_mol"]) * int(salt["anion_count"])
	return total


func metal_moles(vessel: VesselState, couple: Dictionary) -> float:
	var metal_id := str(couple["metal_chemical"])
	var molar_mass := _db.molar_mass_g_mol(metal_id)
	if not is_finite(molar_mass) or molar_mass <= 0.0:
		return 0.0
	return float(vessel.solids.get(metal_id, 0.0)) / molar_mass


# ---------------------------------------------------------------- half-cells

## Describes the vessel as a half-cell: {"ok", "reason", "couple", "metal_mol", "ion_mol", "concentration_mol_l",
## "potential_v"}. A half-cell needs exactly one metal electrode that has a standard potential in the data,
## plus a solution holding that metal's own ions.
func half_cell(vessel: VesselState) -> Dictionary:
	var result := {"ok": false, "reason": "", "couple": {}, "metal_mol": 0.0, "ion_mol": 0.0,
		"concentration_mol_l": 0.0, "potential_v": NAN}
	if vessel == null:
		result["reason"] = "There is no vessel."
		return result
	var with_metal: Array = []
	for metal_id in vessel.solids.keys():
		if _couple_by_metal.has(str(metal_id)) and float(vessel.solids[metal_id]) > VesselState.EPSILON:
			with_metal.append(_couples[_couple_by_metal[str(metal_id)]])
	if with_metal.is_empty():
		result["reason"] = "No metal electrode with a known standard potential is in this beaker."
		return result
	if with_metal.size() > 1:
		result["reason"] = "Two different metals are in this beaker, so it is not a single half-cell."
		return result
	var couple: Dictionary = with_metal[0]
	var species := str(couple["cation_species"])
	var ions := species_moles(vessel, species)
	var metal_name := _metal_name(couple)
	result["couple"] = couple
	result["metal_mol"] = metal_moles(vessel, couple)
	result["ion_mol"] = ions
	var volume_l := AcidBase.aqueous_volume_ml(vessel, _db) / 1000.0
	if volume_l <= EPSILON:
		result["reason"] = "The %s electrode has no solution around it." % metal_name
		return result
	if ions <= EPSILON:
		result["reason"] = "The %s electrode needs a solution of its own ions (for example a %s salt)." % [metal_name, metal_name.to_lower()]
		return result
	for entry_value in salt_inventory(vessel, ""):
		var other_species := str(((entry_value as Dictionary)["salt"] as Dictionary)["cation_species"])
		if other_species != species and _couples_by_cation.has(other_species):
			result["reason"] = "The %s electrode also sits in %s ions, so its potential would be a mixed one. Use one metal and its own ions in each beaker." % [metal_name, other_species.replace("_", " ")]
			return result
	var concentration := ions / volume_l
	result["concentration_mol_l"] = concentration
	result["potential_v"] = electrode_potential_v(couple, concentration, vessel.temperature_c)
	result["ok"] = true
	return result


## Nernst equation for a reduction half-reaction: E = E0 + (R T / z F) ln c. Concentration c in mol/L.
func electrode_potential_v(couple: Dictionary, concentration_mol_l: float, temperature_c: float) -> float:
	var standard := DataValue.number(couple, "standard_potential_v", NAN)
	var electrons := float(couple["electrons"])
	var faraday := _db.constant("faraday_c_per_mol", 96485.33212)
	var temperature_k := clampf(temperature_c if is_finite(temperature_c) else 25.0, -50.0, 150.0) + 273.15   # liquid-water range, with margin
	return standard + _gas_constant * temperature_k / (electrons * faraday) * log(maxf(concentration_mol_l, 1.0e-12))


func _metal_name(couple: Dictionary) -> String:
	var chemical := _db.get_chemical(str(couple["metal_chemical"]))
	return chemical.display_name if chemical != null else str(couple["metal_chemical"])


# ---------------------------------------------------------------- the circuit

## The bridge's electrolyte: the spectator-cation salt with the most moles, or {}.
func bridge_electrolyte(bridge: VesselState) -> Dictionary:
	if bridge == null or AcidBase.aqueous_volume_ml(bridge, _db) <= 0.0:
		return {}
	var best: Dictionary = {}
	var best_mol := 0.0
	for entry_value in salt_inventory(bridge, ""):
		var entry: Dictionary = entry_value
		var salt: Dictionary = entry["salt"]
		if not _spectators.has(str(salt["cation_species"])):
			continue
		var total := 0.0
		for other_value in salt_inventory(bridge, str(salt["cation_species"])):
			var other: Dictionary = other_value
			if (other["salt"] as Dictionary) == salt:
				total += float(other["salt_mol"])
		if total > best_mol:
			best_mol = total
			best = {"salt": salt, "salt_mol": total}
	return best


## Works out whether the two half-cells, joined by the bridge, form a working cell, and what it would read.
## Returns {"complete", "reason", "anode" (0 or 1), "cathode", "e_cell_v", "cells": [half, half],
## "bridge": electrolyte or {}}. The cell with the higher (more positive) potential is the cathode.
func analyse(vessel_a: VesselState, vessel_b: VesselState, bridge: VesselState) -> Dictionary:
	var result := {"complete": false, "reason": "", "anode": -1, "cathode": -1, "e_cell_v": NAN, "cells": [], "bridge": {}}
	var cell_a := half_cell(vessel_a)
	var cell_b := half_cell(vessel_b)
	result["cells"] = [cell_a, cell_b]
	if not bool(cell_a["ok"]):
		result["reason"] = "First beaker: %s" % cell_a["reason"]
		return result
	if not bool(cell_b["ok"]):
		result["reason"] = "Second beaker: %s" % cell_b["reason"]
		return result
	var potential_a := float(cell_a["potential_v"])
	var potential_b := float(cell_b["potential_v"])
	var cathode := 0 if potential_a >= potential_b else 1
	var anode := 1 - cathode
	result["cathode"] = cathode
	result["anode"] = anode
	result["e_cell_v"] = absf(potential_a - potential_b)
	if bridge == null:
		result["reason"] = "No salt bridge joins the two beakers, so the circuit is open and no current can flow."
		return result
	var electrolyte := bridge_electrolyte(bridge)
	if electrolyte.is_empty():
		result["reason"] = "The salt bridge holds no electrolyte (fill it with a potassium salt solution such as potassium nitrate)."
		return result
	result["bridge"] = electrolyte
	var problem := _refuse_unsupported(result["cells"][anode], result["cells"][cathode], vessel_a if anode == 0 else vessel_b,
		vessel_a if cathode == 0 else vessel_b, electrolyte)
	if problem != "":
		result["reason"] = problem
		return result
	result["complete"] = true
	return result


## The model's discharge bookkeeping forms no precipitates and needs a salt for every ion pairing, so combinations
## outside that are refused with a reason.
func _refuse_unsupported(anode_cell: Dictionary, cathode_cell: Dictionary, anode_vessel: VesselState,
		cathode_vessel: VesselState, electrolyte: Dictionary) -> String:
	var bridge_salt: Dictionary = electrolyte["salt"]
	var bridge_anion := str(bridge_salt["anion_species"])
	var anode_species := str((anode_cell["couple"] as Dictionary)["cation_species"])
	if _is_insoluble(anode_species, bridge_anion):
		return "The bridge's %s ions would form a precipitate with the %s ions that the anode releases, which this model does not simulate. Use a different bridge salt (potassium nitrate)." % [bridge_anion, anode_species.replace("_", " ")]
	if not _salt_by_pair.has("%s|%s" % [anode_species, bridge_anion]):
		return "The data has no salt of %s with %s, so the anode's products cannot be tracked." % [anode_species.replace("_", " "), bridge_anion]
	var cathode_species := str((cathode_cell["couple"] as Dictionary)["cation_species"])
	if _is_insoluble(cathode_species, bridge_anion):
		return "The bridge's %s ions would precipitate with the %s ions in the cathode beaker (a real bridge dips into both beakers), which this model does not simulate. Use potassium nitrate." % [bridge_anion, cathode_species.replace("_", " ")]
	for entry_value in salt_inventory(cathode_vessel, cathode_species):
		var entry: Dictionary = entry_value
		var anion := str((entry["salt"] as Dictionary)["anion_species"])
		var spectator := str(bridge_salt["cation_species"])
		if _is_insoluble(spectator, anion) or not _salt_by_pair.has("%s|%s" % [spectator, anion]):
			return "The cathode's %s ions have no tracked potassium salt, so the cell cannot be discharged." % anion
	return ""


func _is_insoluble(cation: String, anion: String) -> bool:
	for pair_value in _insoluble:
		var pair: Array = pair_value
		if str(pair[0]) == cation and str(pair[1]) == anion:
			return true
	return false


# ---------------------------------------------------------------- discharge

## Moves charge through the cell for `dt` seconds at `current_a`. Returns {"electrons_mol", "limited_by"}.
## `limited_by` is "" normally, or what ran out: "anode metal", "cathode ions" or "bridge electrolyte".
func discharge(anode_vessel: VesselState, cathode_vessel: VesselState, bridge: VesselState, analysis: Dictionary,
		current_a: float, dt: float) -> Dictionary:
	var outcome := {"electrons_mol": 0.0, "limited_by": ""}
	if not bool(analysis.get("complete", false)) or current_a <= 0.0 or dt <= 0.0:
		return outcome
	var cells: Array = analysis["cells"]
	var anode_cell: Dictionary = cells[int(analysis["anode"])]
	var cathode_cell: Dictionary = cells[int(analysis["cathode"])]
	var anode_couple: Dictionary = anode_cell["couple"]
	var cathode_couple: Dictionary = cathode_cell["couple"]
	var electrolyte: Dictionary = analysis["bridge"]
	var bridge_salt: Dictionary = electrolyte["salt"]
	var anode_z := float(anode_couple["electrons"])
	var cathode_z := float(cathode_couple["electrons"])
	var faraday := _db.constant("faraday_c_per_mol", 96485.33212)
	var wanted := current_a * dt / faraday
	var available_anode := metal_moles(anode_vessel, anode_couple) * anode_z
	var available_cathode := species_moles(cathode_vessel, str(cathode_couple["cation_species"])) * cathode_z
	var available_bridge := float(electrolyte["salt_mol"]) * int(bridge_salt["cation_count"])
	var moved := minf(wanted, minf(available_anode, minf(available_cathode, available_bridge)))
	if moved < wanted:
		if moved == available_anode:
			outcome["limited_by"] = "anode metal"
		elif moved == available_cathode:
			outcome["limited_by"] = "cathode ions"
		else:
			outcome["limited_by"] = "bridge electrolyte"
	if moved <= 0.0:
		return outcome
	outcome["electrons_mol"] = moved

	# Anode: the metal dissolves; the bridge's anions join the new ions.
	var anode_metal_id := str(anode_couple["metal_chemical"])
	var anode_metal_mol := moved / anode_z
	_remove_solid(anode_vessel, anode_metal_id, anode_metal_mol * _db.molar_mass_g_mol(anode_metal_id))
	var anode_species := str(anode_couple["cation_species"])
	var bridge_anion := str(bridge_salt["anion_species"])
	var anode_salt: Dictionary = _salt_by_pair["%s|%s" % [anode_species, bridge_anion]]
	_add_dissolved(anode_vessel, anode_salt, anode_metal_mol / int(anode_salt["cation_count"]))

	# Cathode: the metal's ions are removed (pro rata over the salts present) and plate out; the ions' own
	# anions are left behind and are joined by the bridge's cations.
	var cathode_metal_id := str(cathode_couple["metal_chemical"])
	var cathode_metal_mol := moved / cathode_z
	var removed := _draw_salts(cathode_vessel, str(cathode_couple["cation_species"]), cathode_metal_mol)
	cathode_vessel.add_solid(cathode_metal_id, cathode_metal_mol * _db.molar_mass_g_mol(cathode_metal_id))
	var freed_anions: Dictionary = {}
	for removed_value in removed:
		var removed_entry: Dictionary = removed_value
		var salt: Dictionary = removed_entry["salt"]
		var anion := str(salt["anion_species"])
		freed_anions[anion] = float(freed_anions.get(anion, 0.0)) + float(removed_entry["units"]) * int(salt["anion_count"])
	var spectator := str(bridge_salt["cation_species"])
	for anion in freed_anions.keys():
		var spectator_salt: Dictionary = _salt_by_pair["%s|%s" % [spectator, anion]]
		_add_dissolved(cathode_vessel, spectator_salt, float(freed_anions[anion]) / int(spectator_salt["anion_count"]))

	# Bridge: pays for the ions it supplied (one cation per electron).
	_draw_bridge(bridge, bridge_salt, moved / int(bridge_salt["cation_count"]))
	return outcome


func _remove_solid(vessel: VesselState, chemical_id: String, grams: float) -> void:
	var remaining := float(vessel.solids.get(chemical_id, 0.0)) - grams
	if remaining <= VesselState.EPSILON:
		vessel.solids.erase(chemical_id)
	else:
		vessel.solids[chemical_id] = remaining


func _add_dissolved(vessel: VesselState, salt: Dictionary, units: float) -> void:
	var solid_id := str(salt["solid"])
	vessel.dissolved[solid_id] = float(vessel.dissolved.get(solid_id, 0.0)) + units * _db.molar_mass_g_mol(solid_id)


## Takes `cation_mol` of a species out of the vessel's salts, pro rata. A solution's volume comes back as water
## (the solvent stays, only the solute leaves). Returns [{"salt", "units"}] for what was removed.
func _draw_salts(vessel: VesselState, species: String, cation_mol: float) -> Array:
	var inventory := salt_inventory(vessel, species)
	var total := 0.0
	for entry_value in inventory:
		var entry: Dictionary = entry_value
		total += float(entry["salt_mol"]) * int((entry["salt"] as Dictionary)["cation_count"])
	var removed: Array = []
	if total <= 0.0:
		return removed
	var fraction := minf(cation_mol / total, 1.0)
	for entry_value in inventory:
		var entry: Dictionary = entry_value
		_take_fraction(vessel, entry, fraction)
		removed.append({"salt": entry["salt"], "units": float(entry["salt_mol"]) * fraction})
	return removed


func _draw_bridge(bridge: VesselState, salt: Dictionary, units: float) -> void:
	var inventory := salt_inventory(bridge, str(salt["cation_species"]))
	var total := 0.0
	for entry_value in inventory:
		var entry: Dictionary = entry_value
		if (entry["salt"] as Dictionary) == salt:
			total += float(entry["salt_mol"])
	if total <= 0.0:
		return
	var fraction := minf(units / total, 1.0)
	for entry_value in inventory:
		var entry: Dictionary = entry_value
		if (entry["salt"] as Dictionary) == salt:
			_take_fraction(bridge, entry, fraction)


func _take_fraction(vessel: VesselState, entry: Dictionary, fraction: float) -> void:
	var source := str(entry["source"])
	var chemical_id := str(entry["id"])
	var taken := float(entry["amount"]) * fraction
	if source == "liquid":
		var remaining := float(vessel.liquids.get(chemical_id, 0.0)) - taken
		if remaining <= VesselState.EPSILON:
			vessel.liquids.erase(chemical_id)
		else:
			vessel.liquids[chemical_id] = remaining
		vessel.add_liquid(WATER_ID, taken)
	else:
		var left := float(vessel.dissolved.get(chemical_id, 0.0)) - taken
		if left <= VesselState.EPSILON:
			vessel.dissolved.erase(chemical_id)
		else:
			vessel.dissolved[chemical_id] = left
