class_name ReactionEngineFinal
extends RefCounted
## Complete reaction executor used by the simulation.
## Supports condition checks, stoichiometry, kinetics, equilibrium and pH-aware reporting.

const MIN_AMOUNT_G := 0.001
## How long (simulated seconds) an observable effect stays drawn after the last step that fed it.
const ACTIVE_EFFECT_S := 2.5
## A step smaller than this (moles of reaction) is too small to see: it does not keep the effect alive.
const VISIBLE_EXTENT_MOL := 2.0e-6
## Smallest reaction extent worth applying. VesselState.EPSILON (1e-6) is a ledger tolerance in
## mL/g and is far too coarse when the extent is measured in moles.
const MIN_EXTENT_MOL := 1.0e-9
const MIN_MOLES := 1.0e-9
const MIN_PROGRESS := 0.02
const DEFAULT_BOILING_POINT_C := 100.0

const PHASE_AMOUNT_UNITS := {
	"liquid": "mL",
	"solid": "g",
	"dissolved": "g",
	"gas": "mol",
}

var _db: ContentDatabase
var _handlers: Dictionary = {}
## Which reactions / no-reaction entries can apply depends only on WHICH chemicals are present, not on how much,
## so the lookups are cached by presence key. Measured before caching: about 0.7 ms (candidates) and 0.55 ms
## (no-reaction pairs) per step for a vessel with six solutions. Bounded and cleared when the content is rebuilt.
const _PRESENCE_CACHE_LIMIT := 512
var _candidate_cache: Dictionary = {}
var _no_reaction_cache: Dictionary = {}
var _cache_revision: int = -1


func _init(content: ContentDatabase) -> void:
	_db = content
	_handlers = {
		"dissolution": Callable(self, "_execute_dissolution_reaction"),
		"neutralisation": Callable(self, "_execute_neutralisation_reaction"),
		"boiling": Callable(self, "_execute_boiling_reaction"),
		"visual_demo": Callable(self, "_execute_visual_demo_reaction"),
		"gas_evolution": Callable(self, "_execute_generic_reaction"),
		"precipitation": Callable(self, "_execute_generic_reaction"),
		"single_displacement": Callable(self, "_execute_generic_reaction"),
		"double_displacement": Callable(self, "_execute_generic_reaction"),
		"acid_carbonate": Callable(self, "_execute_generic_reaction"),
		"combustion": Callable(self, "_execute_generic_reaction"),
		"phase_change": Callable(self, "_execute_generic_reaction"),
		"thermal_decomposition": Callable(self, "_execute_generic_reaction"),
		"electrolysis": Callable(self, "_execute_generic_reaction"),
		"synthesis": Callable(self, "_execute_generic_reaction"),
		"redox": Callable(self, "_execute_generic_reaction"),
	}


func step_vessel(vessel: VesselState, dt: float, extra_heat_capacity_j_per_k: float) -> Array:
	var events: Array = []
	for result in execute_step_reactions(vessel, dt, extra_heat_capacity_j_per_k):
		events.append_array(result.observations)
	events.append_array(no_reaction_observations(vessel))
	events.append_array(indicator_observations(vessel))
	for reaction_id in vessel.active_effects.keys():
		var active: Dictionary = vessel.active_effects[reaction_id]
		active["remaining_s"] = float(active.get("remaining_s", 0.0)) - dt
		if float(active["remaining_s"]) <= 0.0:
			vessel.active_effects.erase(reaction_id)
	vessel.stir_time_left_s = maxf(vessel.stir_time_left_s - dt, 0.0)
	return events


func execute_step_reactions(vessel: VesselState, dt: float = 1.0, extra_heat_capacity_j_per_k: float = 0.0) -> Array:
	var results: Array = []
	if _db == null or vessel == null:
		return results
	for reaction_id in _candidate_reaction_ids(vessel):
		var reaction := _db.reactions.get(reaction_id) as ReactionDefinition
		if reaction == null or reaction.virtual_only or reaction.type == "visual_demo":
			continue
		# Phase changes of substances with a thermal profile are done by PhaseChangeSystem, which
		# conserves energy through the latent heats. These definitions stay valid for explicit
		# execution through execute_registered_reaction() but never run in the ambient step.
		if reaction.type == "phase_change":
			continue
		# Electrolysis only runs while a powered cell passes current: see execute_electrolysis().
		if reaction.type == "electrolysis":
			continue
		var result := _execute_reaction(reaction, vessel, dt, extra_heat_capacity_j_per_k, true)
		if result.status == ReactionResult.Status.EXECUTED or result.status == ReactionResult.Status.MATCHED:
			results.append(result)
	return results


## Passes `current_a` through the vessel's electrolyte for `dt` seconds. The first enabled electrolysis
## reaction whose electrolyte (condition) or reactants are present runs, and its extent follows Faraday's law:
## extent (mol of reaction as written) = I * t / (n * F), limited by any reactant. Returns the observation events.
func execute_electrolysis(vessel: VesselState, current_a: float, dt: float, extra_heat_capacity_j_per_k: float = 0.0) -> Array:
	var events: Array = []
	if _db == null or vessel == null or current_a <= 0.0 or dt <= 0.0:
		return events
	var faraday := _db.constant("faraday_c_per_mol", 96485.33212)
	for reaction_id in _db.reaction_registry.get_enabled_reaction_ids_by_type("electrolysis"):
		var reaction := _db.reactions.get(reaction_id) as ReactionDefinition
		if reaction == null or reaction.electrons_transferred <= 0.0:
			continue
		if not _electrolysis_gate_open(reaction_id, reaction, vessel):
			continue
		var wanted := current_a * dt / (reaction.electrons_transferred * faraday)
		var result := _execute_generic_reaction(reaction, vessel, extra_heat_capacity_j_per_k, 0.0, wanted)
		if result.status == ReactionResult.Status.EXECUTED:
			_consume_solvent_water(vessel, reaction.solvent_water_consumed_mol * result.extent_mol)
			_apply_observable(reaction, vessel, result, true)
			events.append_array(result.observations)
			return events
		if result.status == ReactionResult.Status.INVALID:
			# e.g. a sealed cell reaching its pressure limit: say so once instead of going silently dead.
			var key := "electrolysis_stalled:%s" % reaction_id
			if not vessel.fired_observations.has(key):
				vessel.fired_observations[key] = true
				events.append({"key": key, "kind": "electrolysis_stalled",
					"text": "The electrolysis has stopped: the products cannot be kept safely in this vessel.",
					"explanation": "A sealed vessel can only hold gas up to a pressure limit. Open the vessel to let the gas escape, then switch the cell on again."})
			return events
	return events


## True when an enabled electrolysis reaction would run in this vessel: its electrolyte condition holds and its
## reactants are present. Used by the power switch so the message never claims a current the engine will not drive.
func can_electrolyse(vessel: VesselState) -> bool:
	if _db == null or vessel == null:
		return false
	for reaction_id in _db.reaction_registry.get_enabled_reaction_ids_by_type("electrolysis"):
		var reaction := _db.reactions.get(reaction_id) as ReactionDefinition
		if reaction != null and reaction.electrons_transferred > 0.0 and _electrolysis_gate_open(reaction_id, reaction, vessel):
			return true
	return false


func _electrolysis_gate_open(reaction_id: String, reaction: ReactionDefinition, vessel: VesselState) -> bool:
	if not _conditions_allow_reaction(reaction, vessel, ReactionResult.new()):
		return false
	if not reaction.reactants.is_empty() and not _all_reactants_present(reaction_id, vessel):
		return false
	return not (reaction.reactants.is_empty() and reaction.conditions.is_empty())


## Removes `moles` of solvent water from the vessel's solutions (and plain water), pro rata to their volume.
## Electrolysis really consumes water; the model has no solution-concentration state, so the solute carried
## in that volume is removed with it (a fraction of a percent at 0.1 mol/L and lesson timescales).
func _consume_solvent_water(vessel: VesselState, moles: float) -> void:
	if moles <= 0.0:
		return
	var water_molar_mass := _molar_mass_g_mol("water")
	var water_density := _db.liquid_density_g_ml("water")
	if not is_finite(water_molar_mass) or not is_finite(water_density) or water_density <= 0.0:
		return
	var wanted_ml := moles * water_molar_mass / water_density
	var pool: Array = []
	var pool_ml := 0.0
	for chemical_id in vessel.liquids.keys():
		var chemical := _db.get_chemical(str(chemical_id))
		if str(chemical_id) == "water" or (chemical != null and chemical.concentration_mol_per_l > 0.0):
			pool.append(str(chemical_id))
			pool_ml += float(vessel.liquids[chemical_id])
	if pool_ml <= VesselState.EPSILON:
		return
	var fraction := minf(wanted_ml / pool_ml, 1.0)
	for chemical_id in pool:
		var remaining := float(vessel.liquids[chemical_id]) * (1.0 - fraction)
		if remaining <= VesselState.EPSILON:
			vessel.liquids.erase(chemical_id)
		else:
			vessel.liquids[chemical_id] = remaining


## Announces what an indicator in the vessel shows, the first time and whenever the pH moves it into another
## colour band (below / inside / above its transition range). Observation only: it reads the pH, never changes it.
func indicator_observations(vessel: VesselState) -> Array:
	var events: Array = []
	if _db == null:
		return events
	for chemical_id in vessel.liquids.keys():
		var chemical := _db.get_chemical(str(chemical_id))
		if chemical == null or not chemical.is_indicator() or float(vessel.liquids[chemical_id]) <= VesselState.EPSILON:
			continue
		var ph := AcidBase.compute_ph(vessel, _db)
		if is_nan(ph):
			continue
		var low := float(chemical.indicator["low"])
		var high := float(chemical.indicator["high"])
		var band := "below" if ph < low else ("above" if ph > high else "transition")
		var state_key := "indicator_band:%s" % chemical_id
		var previous := str(vessel.fired_observations.get(state_key, ""))
		if previous == band:
			continue
		vessel.fired_observations[state_key] = band
		var name := chemical.short_name
		var text := ""
		var explanation := ""
		match band:
			"below":
				text = "%s is %s: the solution is more acidic than pH %.1f." % [name, chemical.indicator["name_below"], low]
				explanation = "%s changes colour between pH %.1f and %.1f: %s below that range and %s above it." % [name, low, high, chemical.indicator["name_below"], chemical.indicator["name_above"]]
			"above":
				text = "%s is %s: the solution is more basic than pH %.1f." % [name, chemical.indicator["name_above"], high]
				explanation = "%s changes colour between pH %.1f and %.1f: %s below that range and %s above it." % [name, low, high, chemical.indicator["name_below"], chemical.indicator["name_above"]]
				if previous == "below" or previous == "transition":
					explanation += " In a titration, the point where one drop makes this colour change is the end-point."
			_:
				text = "%s is changing colour: the pH is inside its %.1f to %.1f range." % [name, low, high]
				explanation = "Inside its transition range an indicator shows a mixture of its two colours, so the change is gradual, not instant."
		events.append({"key": "indicator:%s:%s" % [chemical_id, band], "kind": "indicator", "text": text, "explanation": explanation, "effect_id": "indicator_shift"})
	return events


## Enabled reactions worth trying in this vessel, in registry order: those with no reactant list (always
## tried) plus those that list a chemical the vessel holds. A reaction can only run when all its reactants
## are present, so skipping the rest never changes behaviour; it keeps thousands of reactions cheap.
func _candidate_reaction_ids(vessel: VesselState) -> Array[String]:
	if _db.reactant_index.is_empty():
		return _enabled_reaction_ids()
	var presence := _presence_key(vessel)
	var cached: Variant = _candidate_cache.get(presence)
	if cached != null:
		return cached
	var computed := _compute_candidate_reaction_ids(vessel)
	if _candidate_cache.size() >= _PRESENCE_CACHE_LIMIT:
		_candidate_cache.clear()
	_candidate_cache[presence] = computed
	return computed


## Sorted ids of the chemicals present in the vessel (amount above the same threshold the reactions use),
## joined into one string. Exact (no hashing), so a cache hit is always a true match.
func _presence_key(vessel: VesselState) -> String:
	if _cache_revision != _db.content_revision:
		_candidate_cache.clear()
		_no_reaction_cache.clear()
		_cache_revision = _db.content_revision
	var present: Array[String] = []
	for pool in [vessel.liquids, vessel.solids, vessel.dissolved, vessel.gases]:
		for chemical_id in (pool as Dictionary).keys():
			var id := str(chemical_id)
			if not present.has(id) and _vessel_holds(vessel, id):
				present.append(id)
	present.sort()
	return "|".join(present)


func _compute_candidate_reaction_ids(vessel: VesselState) -> Array[String]:
	var wanted := {}
	for chemical_id in _db.unindexed_reaction_ids:
		wanted[chemical_id] = true
	for pool in [vessel.liquids, vessel.solids, vessel.dissolved, vessel.gases]:
		for chemical_id in (pool as Dictionary).keys():
			for reaction_id in _db.reactant_index.get(str(chemical_id), []):
				wanted[reaction_id] = true
	var registry := _db.reaction_registry
	var result: Array[String] = []
	for reaction_id in wanted.keys():
		if registry != null and not registry.is_enabled(reaction_id):
			continue
		if _db.unindexed_reaction_ids.has(reaction_id) or _all_reactants_present(reaction_id, vessel):
			result.append(reaction_id)
	result.sort()  # same deterministic order as the registry's sorted list
	return result


## Cheap pre-check: every reactant (or the solute) is in the vessel. Atmospheric reactants come from the
## air, so they never block a reaction here; the executor still decides whether the oxygen is available.
func _all_reactants_present(reaction_id: String, vessel: VesselState) -> bool:
	var reaction := _db.reactions.get(reaction_id) as ReactionDefinition
	if reaction == null:
		return false
	if reaction.reactants.is_empty():
		return reaction.solute.is_empty() or _vessel_holds(vessel, reaction.solute)
	for reactant_value in reaction.reactants:
		var reactant: Dictionary = reactant_value
		if _is_atmospheric(reactant):
			continue
		if not _vessel_holds(vessel, str(reactant.get("chemical_id", ""))):
			return false
	return true


## Observations for curated "these do not react" pairs whose substances are all in the vessel. Each is
## reported once per vessel. Only listed pairs are ever reported: absence of an entry means unknown.
func no_reaction_observations(vessel: VesselState) -> Array:
	var observations: Array = []
	if _db == null or vessel == null:
		return observations
	for entry_index in _applicable_no_reaction_entries(vessel):
		var entry: Dictionary = _db.no_reaction_pairs[entry_index]
		var key := "no_reaction:%s" % str(entry.get("id", ""))
		if vessel.fired_observations.has(key):
			continue
		vessel.fired_observations[key] = true
		observations.append({"key": key, "kind": "no_reaction", "text": str(entry.get("text", "")),
			"explanation": str(entry.get("explanation", ""))})
	return observations


## Indexes (sorted) of the curated no-reaction entries whose substances are all present: cached by presence.
func _applicable_no_reaction_entries(vessel: VesselState) -> Array:
	var presence := _presence_key(vessel)
	var cached: Variant = _no_reaction_cache.get(presence)
	if cached != null:
		return cached
	var candidates := {}
	for pool in [vessel.liquids, vessel.solids, vessel.dissolved, vessel.gases]:
		for chemical_id in (pool as Dictionary).keys():
			for entry_index in _db.no_reaction_index.get(str(chemical_id), []):
				candidates[entry_index] = true
	var ordered: Array = candidates.keys()
	ordered.sort()
	var applicable: Array = []
	for entry_index in ordered:
		var entry: Dictionary = _db.no_reaction_pairs[entry_index]
		var all_present := true
		for participant in entry.get("participants", []):
			if not _vessel_holds(vessel, str(participant)):
				all_present = false
				break
		if all_present:
			applicable.append(entry_index)
	if _no_reaction_cache.size() >= _PRESENCE_CACHE_LIMIT:
		_no_reaction_cache.clear()
	_no_reaction_cache[presence] = applicable
	return applicable


func _vessel_holds(vessel: VesselState, chemical_id: String) -> bool:
	return float(vessel.liquids.get(chemical_id, 0.0)) > VesselState.EPSILON \
			or float(vessel.solids.get(chemical_id, 0.0)) > VesselState.EPSILON \
			or float(vessel.dissolved.get(chemical_id, 0.0)) > VesselState.EPSILON \
			or float(vessel.gases.get(chemical_id, 0.0)) > 0.0


func execute_registered_reaction(reaction_id: String, vessel: VesselState, extra_heat_capacity_j_per_k: float = 0.0) -> ReactionResult:
	var result := ReactionResult.new()
	result.reaction_id = reaction_id
	if _db == null or vessel == null:
		result.status = ReactionResult.Status.INVALID
		result.message = "The reaction executor is missing its database or vessel."
		result.errors.append(result.message)
		return result
	var reaction := _db.reactions.get(reaction_id) as ReactionDefinition
	if reaction == null:
		result.status = ReactionResult.Status.REJECTED
		result.message = "The requested reaction does not exist."
		result.errors.append(result.message)
		return result
	return _execute_reaction(reaction, vessel, 0.0, extra_heat_capacity_j_per_k, false)


func run_visual_demo(vessel: VesselState, reaction_id: String) -> Dictionary:
	if _db == null or vessel == null:
		return {}
	var reaction := _db.reactions.get(reaction_id) as ReactionDefinition
	if reaction == null or reaction.type != "visual_demo" or not reaction.virtual_only:
		return {}
	var result := _execute_visual_demo_reaction(reaction, vessel, 0.0, false)
	if result.status != ReactionResult.Status.EXECUTED:
		return {}
	return {
		"key": "visual_demo:%s" % reaction_id,
		"kind": "visual_demo",
		"text": reaction.observation("summary"),
		"explanation": reaction.explanation,
		"equation": reaction.equation,
		"effect_id": reaction.visual_effect,
		"virtual_only": true,
	}


func add_gas_product(vessel: VesselState, chemical_id: String, amount: float, ambient_pressure_kpa: float = VesselState.DEFAULT_AMBIENT_PRESSURE_KPA) -> bool:
	if vessel == null or amount <= 0.0:
		return false
	var chemical := _db.get_chemical(chemical_id) if _db != null else null
	if chemical == null or chemical.state != "gas" or not chemical.virtual_simulation_enabled:
		return false
	if vessel.free_volume_ml() <= VesselState.EPSILON:
		return false
	var projected_pressure := vessel.pressure_after_adding_gas(amount, ambient_pressure_kpa)
	var pressure_limit := _db.constant("max_virtual_pressure_kpa", 300.0) if _db != null else 300.0
	if not is_finite(projected_pressure) or projected_pressure > pressure_limit:
		return false
	vessel.add_gas(chemical_id, amount, ambient_pressure_kpa)
	return true


func _enabled_reaction_ids() -> Array[String]:
	var reaction_ids: Array[String] = []
	if _db == null:
		return reaction_ids
	if _db.reaction_registry != null:
		reaction_ids = _db.reaction_registry.enabled_reaction_ids()
	else:
		reaction_ids = _db.reactions.keys()
		reaction_ids.sort()
	return reaction_ids


func _reaction_is_allowed(reaction: ReactionDefinition) -> bool:
	if reaction == null:
		return false
	if _db == null or _db.reaction_registry == null:
		return true
	if not _db.reaction_registry.has_reaction(reaction.id):
		return false
	return _db.reaction_registry.is_enabled(reaction.id)


func _reaction_handler_for(type: String) -> Callable:
	return _handlers.get(type, Callable(self, "_execute_generic_reaction"))


func _execute_reaction(reaction: ReactionDefinition, vessel: VesselState, dt: float, extra_heat_capacity_j_per_k: float, step_mode: bool) -> ReactionResult:
	var result := ReactionResult.new()
	result.reaction_id = reaction.id
	result.reaction_name = reaction.display_name
	result.reaction_type = reaction.type

	if not _reaction_is_allowed(reaction):
		result.status = ReactionResult.Status.REJECTED
		result.message = "The reaction is registered but disabled."
		result.errors.append(result.message)
		return result

	if reaction.type == "visual_demo":
		result.status = ReactionResult.Status.REJECTED
		result.message = "Visual demos are user-triggered, not ambient simulation steps."
		result.errors.append(result.message)
		return result

	if not _conditions_allow_reaction(reaction, vessel, result):
		result.status = ReactionResult.Status.INVALID if not result.errors.is_empty() else ReactionResult.Status.NOT_MATCHED
		if result.message.is_empty():
			result.message = "The reaction conditions are not satisfied."
		return result

	var handler := _reaction_handler_for(reaction.type)
	if not handler.is_valid():
		result.status = ReactionResult.Status.REJECTED
		result.message = "No executor exists for reaction type '%s'." % reaction.type
		result.errors.append(result.message)
		return result

	var outcome: ReactionResult = handler.call(reaction, vessel, extra_heat_capacity_j_per_k, dt if step_mode else 0.0)
	if outcome.status == ReactionResult.Status.EXECUTED:
		_apply_observable(reaction, vessel, outcome)
	return outcome


## Keeps the reaction's observable effects alive on the vessel for a short while after each executed
## step (the view draws them) and emits each student-facing note once per vessel.
func _apply_observable(reaction: ReactionDefinition, vessel: VesselState, result: ReactionResult, always_visible: bool = false) -> void:
	if reaction.observable.is_empty():
		return
	if always_visible or result.extent_mol >= VISIBLE_EXTENT_MOL:
		vessel.active_effects[reaction.id] = {"remaining_s": ACTIVE_EFFECT_S,
			"intensity": clampf(0.3 + result.extent_mol * 200.0, 0.3, 1.0), "observable": reaction.observable}
	for note in reaction.observable_notes():
		# Neutralisation already reports its own warming message; do not repeat it.
		if str(note["aspect"]) == "heat" and reaction.observation("heat") != "":
			continue
		_append_result_observation(result, vessel, "observable:%s:%s" % [reaction.id, note["aspect"]],
			str(note["aspect"]), str(note["text"]), str(note["explanation"]), str(note["effect_id"]))


func _execute_dissolution_reaction(reaction: ReactionDefinition, vessel: VesselState, extra_heat_capacity_j_per_k: float = 0.0, dt: float = 0.0) -> ReactionResult:
	var result := ReactionResult.new()
	result.reaction_id = reaction.id
	result.reaction_name = reaction.display_name
	result.reaction_type = reaction.type
	# A solid cannot dissolve with nothing to dissolve in. Without this check dry sodium carbonate
	# "dissolved" into an empty hot dish (found while heating baking soda). It covers both the older
	# solute-only definitions and the "classroom" ones that list only the solid as a reactant.
	if AcidBase.aqueous_volume_ml(vessel, _db) <= VesselState.EPSILON:
		result.status = ReactionResult.Status.NOT_MATCHED
		result.message = "There is no water in the vessel to dissolve the solid in."
		return result
	if not reaction.reactants.is_empty() or not reaction.products.is_empty():
		return _execute_generic_reaction(reaction, vessel, extra_heat_capacity_j_per_k, dt)

	var solute_id := reaction.solute
	if solute_id.is_empty() and not reaction.substance.is_empty():
		solute_id = reaction.substance
	if solute_id.is_empty():
		result.status = ReactionResult.Status.REJECTED
		result.message = "The reaction definition does not name a solute."
		result.errors.append(result.message)
		return result
	var available_g := float(vessel.solids.get(solute_id, 0.0))
	if available_g <= VesselState.EPSILON:
		result.status = ReactionResult.Status.NOT_MATCHED
		result.message = "No solid solute is present to dissolve."
		return result
	var progress := _reaction_progress(reaction, vessel, dt)
	result.progress = progress
	var moved_g := minf(available_g, maxf(available_g * progress, MIN_AMOUNT_G))
	vessel.solids[solute_id] = maxf(available_g - moved_g, 0.0)
	if vessel.solids[solute_id] <= VesselState.EPSILON:
		vessel.solids.erase(solute_id)
	vessel.dissolved[solute_id] = float(vessel.dissolved.get(solute_id, 0.0)) + moved_g
	result.consumed = {"solid": {solute_id: moved_g}}
	result.produced = {"dissolved": {solute_id: moved_g}}
	# Heat of solution (kJ per mole of solute, positive = endothermic): the solution warms or cools.
	var solute_molar_mass := _molar_mass_g_mol(solute_id)
	if is_finite(solute_molar_mass) and solute_molar_mass > 0.0:
		result.extent_mol = moved_g / solute_molar_mass
	if absf(reaction.enthalpy_kj_per_mol) > 0.0 and is_finite(solute_molar_mass) and solute_molar_mass > 0.0:
		var solution_capacity := maxf(ThermalProperties.contents_capacity_j_per_k(vessel, _db) + extra_heat_capacity_j_per_k, 0.0)
		if solution_capacity > 0.0:
			var before_solution_c := vessel.temperature_c
			vessel.temperature_c -= reaction.enthalpy_kj_per_mol * 1000.0 * (moved_g / solute_molar_mass) / solution_capacity
			result.temperature_delta_c = vessel.temperature_c - before_solution_c
			result.energy_kj = reaction.enthalpy_kj_per_mol * (moved_g / solute_molar_mass)
	result.message = reaction.observation("summary")
	if result.message.is_empty():
		result.message = "The solid dissolves in the virtual solvent."
	_append_result_observation(result, vessel, "dissolution:%s" % reaction.id, "reaction", result.message, reaction.explanation, "dissolution_particles")
	result.status = ReactionResult.Status.EXECUTED
	return result


func _execute_neutralisation_reaction(reaction: ReactionDefinition, vessel: VesselState, extra_heat_capacity_j_per_k: float = 0.0, dt: float = 0.0) -> ReactionResult:
	var result := _execute_generic_reaction(reaction, vessel, extra_heat_capacity_j_per_k, dt)
	if result.status != ReactionResult.Status.EXECUTED:
		return result
	var ph := AcidBase.compute_ph(vessel, _db)
	var outcome := "neutral"
	if not is_nan(ph):
		if ph < 6.5:
			outcome = "acidic"
		elif ph > 7.5:
			outcome = "basic"
	var ph_key := outcome if reaction.observation(outcome) != "" else "neutral"
	if reaction.observation(ph_key) != "":
		_append_result_observation(result, vessel, "neutralisation:ph:%s" % reaction.id, "ph", reaction.observation(ph_key), reaction.explanation, "indicator_shift")
	if reaction.observation("heat") != "":
		_append_result_observation(result, vessel, "neutralisation:heat:%s" % reaction.id, "heat", reaction.observation("heat"), reaction.explanation, "heat_wave")
	return result


func _execute_boiling_reaction(reaction: ReactionDefinition, vessel: VesselState, extra_heat_capacity_j_per_k: float = 0.0, dt: float = 0.0) -> ReactionResult:
	var result := ReactionResult.new()
	result.reaction_id = reaction.id
	result.reaction_name = reaction.display_name
	result.reaction_type = reaction.type
	result.progress = _reaction_progress(reaction, vessel, dt)
	# Boiling of water needs water. Without this check an empty beaker, or one holding only metals,
	# "boiled" at 100 degC and could never be heated any further.
	if AcidBase.aqueous_volume_ml(vessel, _db) <= 0.0:
		result.status = ReactionResult.Status.NOT_MATCHED
		result.message = "There is no water in the vessel to boil."
		return result
	if vessel.temperature_c + 1.0e-6 < DEFAULT_BOILING_POINT_C:
		result.status = ReactionResult.Status.NOT_MATCHED
		result.message = "The liquid has not yet reached its boiling point."
		return result
	vessel.temperature_c = minf(vessel.temperature_c, DEFAULT_BOILING_POINT_C)
	result.message = reaction.observation("boiling")
	if result.message.is_empty():
		result.message = "The liquid is boiling."
	_append_result_observation(result, vessel, "boiling:%s" % reaction.id, "boiling", result.message, reaction.explanation, "vapour_stream")
	result.status = ReactionResult.Status.EXECUTED
	return result


func _execute_visual_demo_reaction(reaction: ReactionDefinition, vessel: VesselState, extra_heat_capacity_j_per_k: float = 0.0, dt: float = 0.0) -> ReactionResult:
	var result := ReactionResult.new()
	result.reaction_id = reaction.id
	result.reaction_name = reaction.display_name
	result.reaction_type = reaction.type
	var fired_key := "visual_demo:%s" % reaction.id
	if vessel.fired_observations.has(fired_key):
		result.status = ReactionResult.Status.NOT_MATCHED
		result.message = "The visual demo has already been shown."
		return result
	var product := _db.get_chemical(reaction.product_solid_id) if _db != null else null
	if product == null or product.state != "solid":
		result.status = ReactionResult.Status.REJECTED
		result.message = "The visual demo product is missing or invalid."
		result.errors.append(result.message)
		return result
	if reaction.illustrative_output_g <= 0.0 or reaction.illustrative_output_g > 5.0:
		result.status = ReactionResult.Status.REJECTED
		result.message = "The visual demo amount is outside the safe illustrative range."
		result.errors.append(result.message)
		return result
	vessel.add_solid(product.id, reaction.illustrative_output_g)
	vessel.fired_observations[fired_key] = true
	result.status = ReactionResult.Status.EXECUTED
	result.message = reaction.observation("summary")
	result.observations.append({"key": fired_key, "kind": "visual_demo", "text": reaction.observation("summary"), "explanation": reaction.explanation})
	if reaction.visual_effect != "":
		result.effects = [{"effect_id": reaction.visual_effect, "kind": "visual_demo", "intensity": 1.0, "reaction_id": reaction.id}]
	return result


## `forced_extent` >= 0 (electrolysis): the extent is set by the charge passed, not by reactant-limited progress;
## a reactant list, when present, still limits it.
func _execute_generic_reaction(reaction: ReactionDefinition, vessel: VesselState, extra_heat_capacity_j_per_k: float = 0.0, dt: float = 0.0, forced_extent: float = -1.0) -> ReactionResult:
	var result := ReactionResult.new()
	result.reaction_id = reaction.id
	result.reaction_name = reaction.display_name
	result.reaction_type = reaction.type

	var missing_data := _participants_missing_conversion_data(reaction)
	if not missing_data.is_empty():
		result.status = ReactionResult.Status.INVALID
		result.message = "Reaction '%s' cannot run: no molar mass or concentration data for %s." % [reaction.id, ", ".join(missing_data)]
		result.errors.append(result.message)
		return result

	var extent := 0.0
	if forced_extent >= 0.0:
		extent = forced_extent
		if not reaction.reactants.is_empty():
			extent = minf(extent, _reactant_extent(reaction, vessel))
		result.progress = 1.0
		if extent <= 0.0:
			result.status = ReactionResult.Status.NOT_MATCHED
			result.message = "The required reactants are not present in enough quantity."
			return result
	else:
		var reactant_extent := _reactant_extent(reaction, vessel)
		if reactant_extent <= MIN_EXTENT_MOL:
			result.status = ReactionResult.Status.NOT_MATCHED
			result.message = "The required reactants are not present in enough quantity."
			return result
		var progress := _reaction_progress(reaction, vessel, dt)
		result.progress = progress
		extent = reactant_extent * progress
	if forced_extent < 0.0 and extent <= MIN_EXTENT_MOL:
		result.status = ReactionResult.Status.NOT_MATCHED
		result.message = "The reaction would proceed only negligibly at this time step."
		return result

	if not _generic_products_fit(vessel, reaction, extent):
		result.status = ReactionResult.Status.REJECTED
		result.message = "The product set cannot be represented safely in the virtual vessel."
		result.errors.append(result.message)
		return result

	var before_temperature := vessel.temperature_c
	var capacity := maxf(ThermalProperties.contents_capacity_j_per_k(vessel, _db) + extra_heat_capacity_j_per_k, 0.0)
	if capacity > 0.0 and is_finite(reaction.enthalpy_kj_per_mol) and absf(reaction.enthalpy_kj_per_mol) > 0.0:
		vessel.temperature_c -= reaction.enthalpy_kj_per_mol * 1000.0 * extent / capacity
		var pressure_limit := _db.constant("max_virtual_pressure_kpa", VesselState.DEFAULT_AMBIENT_PRESSURE_KPA) if _db != null else VesselState.DEFAULT_AMBIENT_PRESSURE_KPA
		vessel.temperature_c = minf(vessel.temperature_c, vessel.max_temperature_c_for_pressure_limit(pressure_limit))
	result.temperature_delta_c = vessel.temperature_c - before_temperature
	result.energy_kj = reaction.enthalpy_kj_per_mol * extent

	result.consumed = _ledger_for(reaction.reactants, extent)
	result.produced = _ledger_for(reaction.products, extent)

	for participant_value in reaction.reactants:
		if typeof(participant_value) != TYPE_DICTIONARY:
			continue
		var participant: Dictionary = participant_value
		var chemical_id := str(participant.get("chemical_id", ""))
		var phase := str(participant.get("phase", ""))
		var amount := _ledger_amount(participant, extent)
		if amount <= 0.0:
			continue
		if _is_atmospheric(participant):
			# Air oxygen leaves the closed vessel's trapped air; an open vessel exchanges with the room.
			# The remaining air is still taken to hold the same oxygen fraction (documented simplification).
			if vessel.is_closed_system:
				vessel.trapped_air_moles = maxf(vessel.trapped_air_moles - amount, 0.0)
			continue
		if not _remove_from_phase_ledger(vessel, phase, chemical_id, amount):
			result.status = ReactionResult.Status.REJECTED
			result.message = "The generic executor could not remove all reactants from the vessel."
			result.errors.append(result.message)
			return result

	for participant_value in reaction.products:
		if typeof(participant_value) != TYPE_DICTIONARY:
			continue
		var participant: Dictionary = participant_value
		var chemical_id := str(participant.get("chemical_id", ""))
		var phase := str(participant.get("phase", ""))
		var amount := _ledger_amount(participant, extent)
		if amount <= 0.0:
			continue
		match phase:
			"liquid":
				vessel.add_liquid(chemical_id, amount)
			"solid":
				vessel.add_solid(chemical_id, amount)
			"dissolved":
				vessel.dissolved[chemical_id] = float(vessel.dissolved.get(chemical_id, 0.0)) + amount
			"gas":
				# A gas that "vents_when_open" leaves an open vessel (the vapour from a heated dish
				# escapes into the room); the ledger in result.produced still records it.
				if _vents(participant, vessel):
					continue
				var ambient_pressure := _db.constant("ambient_pressure_kpa", VesselState.DEFAULT_AMBIENT_PRESSURE_KPA) if _db != null else VesselState.DEFAULT_AMBIENT_PRESSURE_KPA
				vessel.add_gas(chemical_id, amount, ambient_pressure)

	# A consumed solution (e.g. 0.1 mol/L HCl) takes only its solute out of the vessel: its solvent water stays.
	var solvent_back_ml := _solution_solvent_ml(reaction.reactants, extent) - _solution_solvent_ml(reaction.products, extent)
	if solvent_back_ml > VesselState.EPSILON:
		vessel.add_liquid("water", solvent_back_ml)

	result.extent_mol = extent
	result.message = _reaction_message(reaction, extent)
	if result.message.is_empty():
		result.message = "The registered reaction completed in the virtual model."

	var gas_total := _product_moles_total(reaction, extent)
	if gas_total > 0.0:
		result.effects.append({"effect_id": "gas_bubbles", "kind": "gas", "intensity": clampf(gas_total, 0.2, 1.0), "reaction_id": reaction.id})
	for participant_value in reaction.products:
		if typeof(participant_value) != TYPE_DICTIONARY:
			continue
		var participant: Dictionary = participant_value
		if str(participant.get("phase", "")) == "solid":
			result.effects.append({"effect_id": "precipitate_cloud", "kind": "precipitate", "intensity": 0.8, "reaction_id": reaction.id})
	# Dissolution definitions rarely name an effect; without a fallback dissolving gave no visual cue.
	var effect_id := reaction.visual_effect
	if effect_id.is_empty() and reaction.type == "dissolution":
		effect_id = "dissolution_particles"
	if effect_id != "":
		result.effects.append({"effect_id": effect_id, "kind": "reaction", "intensity": 1.0, "reaction_id": reaction.id})

	_append_result_observation(result, vessel, "generic_reaction:%s" % reaction.id, "reaction", result.message, reaction.explanation, effect_id)
	result.status = ReactionResult.Status.EXECUTED
	return result


## Solvent water (mL) carried by the liquid solution participants (chemicals with a molar concentration) when
## `extent` moles of reaction occur. The ledger counts a solution in mL of solution, so without returning this
## water a neutralisation of 100 mL of dilute solutions would leave less than 1 mL of liquid. The solution's
## volume is taken as its solvent water: the data declare these solutions within about 1 % of the density of
## water, so the solute's own volume (a fraction of a percent at 0.1 mol/L) is neglected.
func _solution_solvent_ml(participants: Array, extent: float) -> float:
	var total_ml := 0.0
	for participant_value in participants:
		if typeof(participant_value) != TYPE_DICTIONARY:
			continue
		var participant: Dictionary = participant_value
		if str(participant.get("phase", "")) != "liquid":
			continue
		var chemical := _db.get_chemical(str(participant.get("chemical_id", ""))) if _db != null else null
		if chemical == null or chemical.concentration_mol_per_l <= 0.0:
			continue
		total_ml += _ledger_amount(participant, extent)
	return total_ml


## Names the participants whose amounts cannot be converted to moles (missing data).
func _participants_missing_conversion_data(reaction: ReactionDefinition) -> Array:
	var missing: Array = []
	for participant_value in reaction.reactants + reaction.products:
		if typeof(participant_value) != TYPE_DICTIONARY:
			continue
		var participant: Dictionary = participant_value
		var chemical_id := str(participant.get("chemical_id", ""))
		var chemical := _db.get_chemical(chemical_id) if _db != null else null
		if chemical != null and chemical.virtual_simulation_enabled and _moles_per_ledger_unit(participant) <= 0.0 \
				and not missing.has(chemical_id):
			missing.append(chemical_id)
	return missing


## Molar mass of a participant: the chemical's own value, else its compound record.
func _molar_mass_g_mol(chemical_id: String) -> float:
	var chemical := _db.get_chemical(chemical_id) if _db != null else null
	if chemical != null and is_finite(chemical.molar_mass_g_mol) and chemical.molar_mass_g_mol > 0.0:
		return chemical.molar_mass_g_mol
	var compound := _db.get_compound(chemical_id) if _db != null else null
	if compound != null and is_finite(compound.molar_mass_g_mol) and compound.molar_mass_g_mol > 0.0:
		return compound.molar_mass_g_mol
	return NAN


## Moles represented by one ledger unit of the participant (1 mL, 1 g or 1 mol, by phase).
## Returns 0 when the data needed for the conversion is missing, so the reaction fails closed.
func _moles_per_ledger_unit(participant: Dictionary) -> float:
	var chemical_id := str(participant.get("chemical_id", ""))
	var chemical := _db.get_chemical(chemical_id) if _db != null else null
	if chemical == null:
		return 0.0
	match str(participant.get("phase", "")):
		"gas":
			return 1.0
		"solid", "dissolved":
			var molar_mass := _molar_mass_g_mol(chemical_id)
			return 1.0 / molar_mass if is_finite(molar_mass) else 0.0
		"liquid":
			if chemical.concentration_mol_per_l > 0.0:
				return chemical.concentration_mol_per_l / 1000.0
			var liquid_molar_mass := _molar_mass_g_mol(chemical_id)
			# The ledger stores liquids as volume, so use the same liquid density the rest of the
			# simulation uses (a molten metal is less dense than the solid).
			var liquid_density := _db.liquid_density_g_ml(chemical_id)
			if not is_finite(liquid_molar_mass) or not is_finite(liquid_density) or liquid_density <= 0.0:
				return 0.0
			return liquid_density / liquid_molar_mass
	return 0.0


## Ledger amount (mL, g or mol) that corresponds to `extent` moles of reaction.
func _ledger_amount(participant: Dictionary, extent: float) -> float:
	var moles_per_unit := _moles_per_ledger_unit(participant)
	if moles_per_unit <= 0.0:
		return 0.0
	return float(participant.get("coefficient", 1.0)) * extent / moles_per_unit


func _product_moles_total(reaction: ReactionDefinition, extent: float) -> float:
	var total := 0.0
	for participant_value in reaction.products:
		if typeof(participant_value) != TYPE_DICTIONARY:
			continue
		var participant: Dictionary = participant_value
		if str(participant.get("phase", "")) == "gas":
			total += float(participant.get("coefficient", 1.0)) * extent
	return total


func _reaction_progress(reaction: ReactionDefinition, vessel: VesselState, dt: float) -> float:
	if dt <= 0.0:
		return 1.0
	var time_constant_s := maxf(_num(reaction.kinetics, "time_constant_s", reaction.time_constant_s), 0.0)
	var progress := 1.0
	if time_constant_s > 0.0:
		progress = 1.0 - exp(-dt / time_constant_s)
	progress *= clampf(_num(reaction.kinetics, "rate_multiplier", 1.0), 0.01, 50.0)
	if reaction.equilibrium.has("enabled") and bool(reaction.equilibrium.get("enabled", false)):
		var equilibrium_constant := _num(reaction.equilibrium, "equilibrium_constant", 0.0)
		if equilibrium_constant > 0.0:
			var quotient := _reaction_quotient(reaction, vessel)
			progress *= clampf(equilibrium_constant / (equilibrium_constant + quotient), 0.05, 1.0)
	return clampf(progress, MIN_PROGRESS, 1.0)


func _conditions_allow_reaction(reaction: ReactionDefinition, vessel: VesselState, result: ReactionResult) -> bool:
	if reaction.conditions.is_empty():
		return true
	var check := ReactionConditions.evaluate(reaction.conditions, vessel, _db)
	if bool(check["ok"]):
		return true
	result.message = str(check["message"])
	if not bool(check["unsatisfied"]):
		result.errors.append(result.message)
	return false


func _reaction_quotient(reaction: ReactionDefinition, vessel: VesselState) -> float:
	var products := 1.0
	var reactants := 1.0
	for participant_value in reaction.products:
		if typeof(participant_value) != TYPE_DICTIONARY:
			continue
		var participant: Dictionary = participant_value
		var amount := maxf(_participant_amount_on_vessel(participant, vessel), MIN_MOLES)
		var coefficient := maxf(float(participant.get("coefficient", 1.0)), 1.0)
		products *= pow(amount, 1.0 / coefficient)
	for participant_value in reaction.reactants:
		if typeof(participant_value) != TYPE_DICTIONARY:
			continue
		var participant: Dictionary = participant_value
		var amount := maxf(_participant_amount_on_vessel(participant, vessel), MIN_MOLES)
		var coefficient := maxf(float(participant.get("coefficient", 1.0)), 1.0)
		reactants *= pow(amount, 1.0 / coefficient)
	return products / maxf(reactants, MIN_MOLES)


func _reaction_message(reaction: ReactionDefinition, extent: float) -> String:
	if reaction.observation("summary") != "":
		return reaction.observation("summary")
	if reaction.observation("completed") != "":
		return reaction.observation("completed")
	if extent > 0.0:
		return "The registered reaction completed in the virtual model."
	return ""


func _ledger_for(participants: Array, extent: float) -> Dictionary:
	var ledger: Dictionary = {}
	for participant_value in participants:
		if typeof(participant_value) != TYPE_DICTIONARY:
			continue
		var participant: Dictionary = participant_value
		var phase := str(participant.get("phase", ""))
		var chemical_id := str(participant.get("chemical_id", ""))
		if phase.is_empty() or chemical_id.is_empty():
			continue
		var amount := _ledger_amount(participant, extent)
		if amount <= 0.0:
			continue
		if not ledger.has(phase):
			ledger[phase] = {}
		var phase_ledger: Dictionary = ledger[phase]
		phase_ledger[chemical_id] = float(phase_ledger.get(chemical_id, 0.0)) + amount
		ledger[phase] = phase_ledger
	return ledger


func _remove_from_phase_ledger(vessel: VesselState, phase: String, chemical_id: String, amount: float) -> bool:
	if amount <= 0.0:
		return true
	match phase:
		"liquid":
			var current_liquid := float(vessel.liquids.get(chemical_id, 0.0))
			if current_liquid + VesselState.EPSILON < amount:
				return false
			current_liquid -= amount
			if current_liquid <= VesselState.EPSILON:
				vessel.liquids.erase(chemical_id)
			else:
				vessel.liquids[chemical_id] = current_liquid
			return true
		"solid":
			var current_solid := float(vessel.solids.get(chemical_id, 0.0))
			if current_solid + VesselState.EPSILON < amount:
				return false
			current_solid -= amount
			if current_solid <= VesselState.EPSILON:
				vessel.solids.erase(chemical_id)
			else:
				vessel.solids[chemical_id] = current_solid
			return true
		"dissolved":
			var current_dissolved := float(vessel.dissolved.get(chemical_id, 0.0))
			if current_dissolved + VesselState.EPSILON < amount:
				return false
			current_dissolved -= amount
			if current_dissolved <= VesselState.EPSILON:
				vessel.dissolved.erase(chemical_id)
			else:
				vessel.dissolved[chemical_id] = current_dissolved
			return true
		"gas":
			var current_gas := float(vessel.gases.get(chemical_id, 0.0))
			if current_gas + VesselState.EPSILON < amount:
				return false
			current_gas -= amount
			if current_gas <= VesselState.EPSILON:
				vessel.gases.erase(chemical_id)
			else:
				vessel.gases[chemical_id] = current_gas
			return true
		_:
			return false


## A reactant flagged `"atmospheric": true` (gas phase) is taken from room air, not from the vessel's
## gas ledger.
## True when a gas product leaves the vessel instead of being kept: data flag `vents_when_open` and the
## vessel is open. A closed vessel keeps every gas it makes.
func _vents(participant: Dictionary, vessel: VesselState) -> bool:
	return bool(participant.get("vents_when_open", false)) and not vessel.is_closed_system


func _is_atmospheric(participant: Dictionary) -> bool:
	return bool(participant.get("atmospheric", false)) and str(participant.get("phase", "")) == "gas"


func _oxygen_fraction() -> float:
	return _db.constant("atmospheric_oxygen_fraction", 0.2095) if _db != null else 0.2095


func _participant_amount_on_vessel(participant: Dictionary, vessel: VesselState) -> float:
	var chemical_id := str(participant.get("chemical_id", ""))
	if chemical_id.is_empty():
		return -1.0
	var phase := str(participant.get("phase", ""))
	match phase:
		"liquid":
			return float(vessel.liquids.get(chemical_id, 0.0))
		"solid":
			return float(vessel.solids.get(chemical_id, 0.0))
		"dissolved":
			return float(vessel.dissolved.get(chemical_id, 0.0))
		"gas":
			return float(vessel.gases.get(chemical_id, 0.0))
		_:
			return -1.0


func _participant_chemical_is_supported(participant: Dictionary) -> bool:
	if not str(participant.get("reference_element_symbol", "")).is_empty():
		return false
	var chemical_id := str(participant.get("chemical_id", ""))
	if chemical_id.is_empty():
		return false
	var chemical := _db.get_chemical(chemical_id) if _db != null else null
	if chemical == null or not chemical.virtual_simulation_enabled:
		return false
	return _moles_per_ledger_unit(participant) > 0.0


func _reactant_extent(reaction: ReactionDefinition, vessel: VesselState) -> float:
	var reactants: Variant = reaction.reactants
	if typeof(reactants) != TYPE_ARRAY or reactants.is_empty():
		return 0.0
	var extent := INF
	for participant_value in reactants:
		if typeof(participant_value) != TYPE_DICTIONARY:
			return 0.0
		var participant: Dictionary = participant_value
		if not _participant_chemical_is_supported(participant):
			return 0.0
		var phase := str(participant.get("phase", ""))
		if not PHASE_AMOUNT_UNITS.has(phase):
			return 0.0
		var coefficient_value := float(participant.get("coefficient", 1.0))
		if coefficient_value <= 0.0:
			return 0.0
		if _is_atmospheric(participant):
			# Oxygen from the surrounding air. An open vessel is in contact with the whole room, so the
			# supply never limits the reaction; a closed vessel only has the air it trapped.
			if vessel.is_closed_system:
				var trapped_oxygen := vessel.trapped_air_moles * _oxygen_fraction()
				if trapped_oxygen + VesselState.EPSILON < float(participant.get("minimum_amount", VesselState.EPSILON)):
					return 0.0
				extent = minf(extent, trapped_oxygen * _moles_per_ledger_unit(participant) / coefficient_value)
			continue
		var available_amount := _participant_amount_on_vessel(participant, vessel)
		if available_amount < 0.0:
			return 0.0
		var coefficient := float(participant.get("coefficient", 1.0))
		if coefficient <= 0.0:
			return 0.0
		var required_amount := float(participant.get("minimum_amount", VesselState.EPSILON))
		if available_amount + VesselState.EPSILON < required_amount:
			return 0.0
		extent = minf(extent, available_amount * _moles_per_ledger_unit(participant) / coefficient)
	return 0.0 if extent == INF else extent


func _generic_products_fit(vessel: VesselState, reaction: ReactionDefinition, extent: float) -> bool:
	var total_gas := 0.0
	for participant_value in reaction.products:
		if typeof(participant_value) != TYPE_DICTIONARY:
			return false
		var participant: Dictionary = participant_value
		if not _participant_chemical_is_supported(participant):
			return false
		var phase := str(participant.get("phase", ""))
		if not PHASE_AMOUNT_UNITS.has(phase):
			return false
		var chemical_id := str(participant.get("chemical_id", ""))
		var chemical := _db.get_chemical(chemical_id) if _db != null else null
		if chemical == null:
			return false
		var amount := float(participant.get("coefficient", 1.0)) * extent
		if amount <= 0.0:
			return false
		match phase:
			"gas":
				if chemical.state != "gas":
					return false
				if not _vents(participant, vessel):
					total_gas += amount
			"liquid":
				if chemical.state != "liquid":
					return false
			"solid":
				if chemical.state != "solid":
					return false
			"dissolved":
				pass   # a solute is held by mass whatever its pure state (a solid salt, liquid bromine, a gas): D-035
			_:
				return false
	var net_liquid_ml := 0.0
	for participant_value in reaction.products:
		var product: Dictionary = participant_value
		if str(product.get("phase", "")) == "liquid":
			net_liquid_ml += _ledger_amount(product, extent)
	for participant_value in reaction.reactants:
		var reactant: Dictionary = participant_value
		if str(reactant.get("phase", "")) == "liquid":
			net_liquid_ml -= _ledger_amount(reactant, extent)
	# A consumed solution gives its solvent water back to the vessel (see the executor), so count it here too.
	var solvent_back_ml := _solution_solvent_ml(reaction.reactants, extent) - _solution_solvent_ml(reaction.products, extent)
	if solvent_back_ml > VesselState.EPSILON:
		net_liquid_ml += solvent_back_ml
	if vessel.liquid_volume_ml() + net_liquid_ml > vessel.capacity_ml + VesselState.EPSILON:
		return false
	if total_gas > 0.0 and vessel.free_volume_ml() <= VesselState.EPSILON:
		return false
	if total_gas > 0.0:
		var ambient_pressure := _db.constant("ambient_pressure_kpa", VesselState.DEFAULT_AMBIENT_PRESSURE_KPA) if _db != null else VesselState.DEFAULT_AMBIENT_PRESSURE_KPA
		var pressure_limit := _db.constant("max_virtual_pressure_kpa", 300.0) if _db != null else 300.0
		var projected_pressure := vessel.pressure_after_adding_gas(total_gas, ambient_pressure)
		if not is_finite(projected_pressure) or projected_pressure > pressure_limit:
			return false
	return true


func _append_result_observation(result: ReactionResult, vessel: VesselState, key: String, kind: String, text: String, explanation: String, effect_id: String = "") -> void:
	if text.is_empty() or vessel.fired_observations.has(key):
		return
	vessel.fired_observations[key] = true
	var entry := {"key": key, "kind": kind, "text": text, "explanation": explanation}
	if not effect_id.is_empty():
		entry["effect_id"] = effect_id
	result.observations.append(entry.duplicate(true))
	if not effect_id.is_empty():
		result.effects.append({"effect_id": effect_id, "kind": kind, "intensity": 1.0, "source": key})


func _num(data: Dictionary, key: String, default_value: float) -> float:
	return float(data.get(key, default_value))
