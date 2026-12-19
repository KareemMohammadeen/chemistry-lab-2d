extends Node
## Headless tests for observable reaction effects (docs/OBSERVABLE_EFFECTS.md): every reaction that makes
## a gas, a precipitate, smoke/light or noticeable heat must say so in its `observable` block, the
## engine must report it to the student, and heat must follow the sign of the enthalpy.
## Run: godot --headless --path . res://tests/run_observable_tests.tscn

const HEAT_THRESHOLD_KJ := 10.0

var _db: ContentDatabase
var _checks: int = 0
var _failures: int = 0


func _ready() -> void:
	_db = ContentDatabase.new()
	_db.load_all()
	_check(_db.errors.is_empty(), "content loads without errors: %s" % str(_db.errors))
	_test_coverage()
	_test_validator_rejects_bad_blocks()
	_test_gas_reactions_announce_their_gas()
	_test_effect_lifetime_and_saving()
	_test_heat_follows_enthalpy()
	_test_precipitate_and_other_notes()
	print("%d check(s), %d failure(s)" % [_checks, _failures])
	get_tree().quit(1 if _failures > 0 else 0)


func _enabled() -> Array:
	var list: Array = []
	for id in _db.reaction_registry.enabled_reaction_ids():
		var reaction: ReactionDefinition = _db.reactions.get(id)
		if reaction != null and not reaction.virtual_only and reaction.type != "visual_demo":
			list.append(reaction)
	return list


func _test_coverage() -> void:
	print("-- every observable consequence is declared")
	for reaction in _enabled():
		var obs: Dictionary = reaction.observable
		var skip_physical: bool = ["phase_change", "boiling"].has(reaction.type)
		for participant in reaction.products:
			var phase := str(participant.get("phase", ""))
			var chemical_id := str(participant.get("chemical_id", ""))
			if skip_physical or chemical_id == "water_vapor":
				continue
			if phase == "gas":
				var gas: Dictionary = obs.get("gas", {})
				_check(str(gas.get("chemical_id", "")) == chemical_id or _gas_declared_elsewhere(reaction, chemical_id),
					"%s: gas product %s is declared as an observable gas" % [reaction.id, chemical_id])
			elif phase == "solid" and ["precipitation", "double_displacement", "neutralisation"].has(reaction.type):
				_check(obs.has("precipitate"), "%s: solid product %s is declared as a precipitate" % [reaction.id, chemical_id])
			elif phase == "solid" and reaction.type == "combustion":
				_check(obs.has("smoke") or obs.has("light"), "%s: burning that leaves a solid shows smoke or light" % reaction.id)
		if not skip_physical and absf(reaction.enthalpy_kj_per_mol) >= HEAT_THRESHOLD_KJ:
			_check(str(obs.get("heat", "")) != "" or reaction.observation("heat") != "",
				"%s: |ΔH| = %.1f kJ/mol so warming or cooling is declared" % [reaction.id, reaction.enthalpy_kj_per_mol])
		if not obs.is_empty():
			_check((obs.get("sources", []) as Array).size() > 0, "%s: observable block lists its sources" % reaction.id)


func _gas_declared_elsewhere(reaction: ReactionDefinition, _chemical_id: String) -> bool:
	return reaction.observable.has("gas")


func _test_validator_rejects_bad_blocks() -> void:
	print("-- the loader rejects inconsistent observables")
	var base: ReactionDefinition = _db.reactions["gas_evolution_zinc_hydrochloric_acid"]
	var bad_cases := {
		"gas that is not a product": {"gas": {"chemical_id": "oxygen_gas", "name": "Oxygen", "formula": "O2", "colour": "colourless", "odour": "none"}, "sources": ["x"]},
		"unknown key": {"sparkles": true, "sources": ["x"]},
		"no sources": {"heat": "exothermic"},
		"heat sign wrong": {"heat": "endothermic", "sources": ["x"]},
	}
	for label in bad_cases.keys():
		var copy := ReactionDefinition.from_dictionary({"id": "t", "type": "gas_evolution", "enthalpy_kj_per_mol": base.enthalpy_kj_per_mol,
			"products": base.products, "observable": bad_cases[label]})
		var checker := ContentDatabase.new()
		checker._validate_observable(copy)
		_check(not checker.errors.is_empty(), "rejected: %s" % label)


func _vessel_with(sim: LabSimulation, solids: Dictionary, liquids: Dictionary, temperature_c: float = 22.0) -> VesselState:
	var vessel := VesselState.new()
	vessel.capacity_ml = 250.0
	vessel.temperature_c = temperature_c
	for id in solids.keys():
		vessel.add_solid(id, float(solids[id]))
	for id in liquids.keys():
		vessel.add_liquid(id, float(liquids[id]))
	return vessel


func _texts(events: Array) -> String:
	var all := ""
	for event in events:
		all += str(event.get("text", "")) + " | " + str(event.get("explanation", "")) + "\n"
	return all


func _test_gas_reactions_announce_their_gas() -> void:
	print("-- gas reactions name the gas and its test")
	var sim := LabSimulation.new(_db)
	var cases := [
		["acid_carbonate_hydrochloric_calcium_carbonate", {"calcium_carbonate": 1.0}, {"hydrochloric_acid_0_1m": 60.0}, "CO₂", "limewater"],
		["acid_carbonate_hydrochloric_sodium_bicarbonate", {"sodium_bicarbonate": 1.0}, {"hydrochloric_acid_0_1m": 60.0}, "CO₂", "limewater"],
		["gas_evolution_zinc_hydrochloric_acid", {"zinc": 1.0}, {"hydrochloric_acid_0_1m": 60.0}, "H₂", "pop"],
		["single_displacement_magnesium_hydrochloric_acid", {"magnesium": 0.2}, {"hydrochloric_acid_0_1m": 60.0}, "H₂", "pop"]]
	for case in cases:
		var vessel := _vessel_with(sim, case[1], case[2])
		var result: ReactionResult = sim.engine.execute_registered_reaction(str(case[0]), vessel, 30.0)
		_check(result.status == ReactionResult.Status.EXECUTED, "%s runs" % case[0])
		var text := _texts(result.observations)
		_check(text.contains(str(case[3])), "%s: the log names the gas %s" % [case[0], case[3]])
		_check(text.contains(str(case[4])), "%s: the log gives the identification test (%s)" % [case[0], case[4]])
		_check(text.contains("colourless") or text.contains("Colourless"), "%s: the gas colour is stated" % case[0])
		_check(vessel.active_effects.has(str(case[0])), "%s: the vessel carries an active effect for the view" % case[0])


func _test_effect_lifetime_and_saving() -> void:
	print("-- effects expire and are never saved")
	var sim := LabSimulation.new(_db)
	var vessel := _vessel_with(sim, {"sodium_bicarbonate": 0.05}, {"hydrochloric_acid_0_1m": 60.0})
	sim.engine.step_vessel(vessel, 0.1, 30.0)
	_check(not vessel.active_effects.is_empty(), "a step that reacts starts the effect")
	var before := vessel.to_dictionary()
	_check(not before.has("active_effects"), "active effects are not written to a save")
	for i in range(1200):
		sim.engine.step_vessel(vessel, 0.1, 30.0)
	_check(vessel.active_effects.is_empty(), "the effect disappears once the reaction has finished (%s)" % str(vessel.active_effects.keys()))
	var again := VesselState.from_dictionary(vessel.to_dictionary())
	_check(again.active_effects.is_empty(), "a loaded vessel starts with no effects")


func _test_heat_follows_enthalpy() -> void:
	print("-- warming and cooling match the sign of the enthalpy")
	var sim := LabSimulation.new(_db)
	var cases := [
		["acid_carbonate_hydrochloric_sodium_bicarbonate", {"sodium_bicarbonate": 3.0}, {"hydrochloric_acid_0_1m": 30.0}, -1.0],
		["single_displacement_magnesium_hydrochloric_acid", {"magnesium": 0.1}, {"hydrochloric_acid_0_1m": 30.0}, 1.0],
		["dissolution_ammonium_chloride_classroom", {"ammonium_chloride": 5.0}, {"water": 50.0}, -1.0],
		["dissolution_sodium_carbonate_classroom", {"sodium_carbonate": 5.0}, {"water": 50.0}, 1.0]]
	for case in cases:
		var vessel := _vessel_with(sim, case[1], case[2])
		var start := vessel.temperature_c
		for i in range(40):
			sim.engine.step_vessel(vessel, 0.5, 30.0)
		var delta := vessel.temperature_c - start
		_check(delta * float(case[3]) > 0.0, "%s: temperature moved %+.3f C (expected %s)" % [case[0], delta, "up" if float(case[3]) > 0.0 else "down"])
	# legacy-path dissolution heat (no reactant list): sodium chloride is nearly thermoneutral
	var salty := _vessel_with(sim, {"sodium_chloride": 5.0}, {"water": 50.0})
	for i in range(40):
		sim.engine.step_vessel(salty, 0.5, 30.0)
	_check(salty.temperature_c < 22.0 and salty.temperature_c > 20.0, "salt dissolving cools only slightly, ~3.9 kJ/mol (%.3f C)" % salty.temperature_c)


func _test_precipitate_and_other_notes() -> void:
	print("-- precipitate, smoke, odour and colour notes")
	var sim := LabSimulation.new(_db)
	var vessel := _vessel_with(sim, {}, {"calcium_chloride_0_1m": 30.0, "sodium_carbonate_0_1m": 30.0})
	var result: ReactionResult = sim.engine.execute_registered_reaction("precipitation_calcium_chloride_sodium_carbonate", vessel, 30.0)
	_check(result.status == ReactionResult.Status.EXECUTED, "calcium chloride + sodium carbonate reacts")
	_check(_texts(result.observations).contains("white precipitate"), "a white precipitate is announced")
	var notes: Array = (_db.reactions["thermal_dehydration_copper_sulfate_pentahydrate"] as ReactionDefinition).observable_notes()
	var aspects: Array = []
	for note in notes:
		aspects.append(note["aspect"])
	_check(aspects.has("colour") and aspects.has("heat") and aspects.has("smoke"), "copper sulfate dehydration reports colour, heat and condensation: %s" % str(aspects))
	var ammonia: ReactionDefinition = _db.reactions["neutralisation_ammonia_hydrochloric_acid"]
	var smell := ""
	for note in ammonia.observable_notes():
		if note["aspect"] == "odour":
			smell = str(note["text"])
	_check(smell.contains("never sniff"), "odour notes tell students to waft, never sniff")


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("  PASS  ", message)
	else:
		_failures += 1
		print("  FAIL  ", message)
