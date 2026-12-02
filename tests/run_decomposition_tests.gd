extends Node
## Headless tests for material-specific heating: limestone calcination, baking-soda decomposition and
## dehydration of blue copper sulfate. Run: godot --headless --path . res://tests/run_decomposition_tests.tscn

var _db: ContentDatabase
var _checks: int = 0
var _failures: int = 0


func _ready() -> void:
	_db = ContentDatabase.new()
	_db.load_all()
	_check(_db.errors.is_empty(), "content loads without errors: %s" % str(_db.errors))
	_test_data_consistency()
	_test_executor_stoichiometry_and_energy()
	_test_below_threshold_nothing_happens()
	_test_closed_vessel_keeps_gas()
	_test_dry_solid_does_not_dissolve()
	_test_limestone_on_the_burner()
	_test_baking_soda_and_copper_sulfate_on_a_hot_plate()
	_test_inspector_tells_what_happens_when_heated()
	_test_save_validates()
	print("%d check(s), %d failure(s)" % [_checks, _failures])
	get_tree().quit(1 if _failures > 0 else 0)


func _mm(id: String) -> float:
	# Same lookup the reaction engine uses (chemical record, else its compound record).
	return LabSimulation.new(_db).engine._molar_mass_g_mol(id)


func _test_data_consistency() -> void:
	print("-- data")
	for id in ["thermal_decomposition_calcium_carbonate", "thermal_decomposition_sodium_bicarbonate", "thermal_dehydration_copper_sulfate_pentahydrate"]:
		var reaction: ReactionDefinition = _db.reactions.get(id)
		_check(reaction != null and reaction.type == "thermal_decomposition", "%s is loaded" % id)
		_check(is_finite(ContentDatabase.onset_temperature_c(reaction)), "%s has an onset temperature" % id)
		# Mass balance of the equation, from the molar masses in the database.
		var left := 0.0
		for r in reaction.reactants:
			left += float(r["coefficient"]) * _mm(str(r["chemical_id"]))
		var right := 0.0
		for p in reaction.products:
			right += float(p["coefficient"]) * _mm(str(p["chemical_id"]))
		_check(absf(left - right) / left < 0.002, "%s balances by mass (%.3f vs %.3f g/mol)" % [id, left, right])
	_check(not _db.get_chemical("calcium_oxide").is_library_reagent(), "products cannot be added by hand")
	_check(_db.get_chemical("copper_sulfate_anhydrous").color.r > _db.get_chemical("copper_sulfate_pentahydrate").color.r + 0.5, "anhydrous copper sulfate is much less blue (more red) than the pentahydrate")


func _burn(vessel: VesselState, sim: LabSimulation, reaction_id: String) -> ReactionResult:
	return sim.engine.execute_registered_reaction(reaction_id, vessel)


func _test_executor_stoichiometry_and_energy() -> void:
	print("-- stoichiometry, energy and venting (open vessel)")
	var sim := LabSimulation.new(_db)
	var cases := [
		["thermal_decomposition_calcium_carbonate", "calcium_carbonate", "calcium_oxide", 1.0, 1.0, 178.0, 900.0],
		["thermal_decomposition_sodium_bicarbonate", "sodium_bicarbonate", "sodium_carbonate", 2.0, 1.0, 135.57, 150.0],
		["thermal_dehydration_copper_sulfate_pentahydrate", "copper_sulfate_pentahydrate", "copper_sulfate_anhydrous", 1.0, 1.0, 298.2, 250.0]]
	for case in cases:
		var vessel := VesselState.new()
		vessel.capacity_ml = 100.0
		vessel.add_solid(str(case[1]), 2.0)
		vessel.temperature_c = float(case[6])
		var result: ReactionResult = sim.engine.execute_registered_reaction(str(case[0]), vessel, 30.0)  # 30 J/K: the dish
		_check(result.status == ReactionResult.Status.EXECUTED, "%s runs when hot enough" % case[0])
		var moles_in := 2.0 / _mm(str(case[1]))
		var expected_out_g := moles_in / float(case[3]) * float(case[4]) * _mm(str(case[2]))
		var got_out_g := float(vessel.solids.get(str(case[2]), 0.0))
		_check(absf(got_out_g - expected_out_g) < 1.0e-6, "%s: %.4f g product (expected %.4f)" % [case[0], got_out_g, expected_out_g])
		_check(not vessel.solids.has(str(case[1])), "%s: the reactant is used up" % case[0])
		_check(vessel.gases.is_empty() and not vessel.is_closed_system, "%s: gas leaves the open vessel and does not seal it" % case[0])
		var expected_kj := moles_in / float(case[3]) * float(case[5])
		_check(absf(result.energy_kj - expected_kj) < 1.0e-6, "%s: energy %.4f kJ (expected %.4f, endothermic)" % [case[0], result.energy_kj, expected_kj])
		_check(result.temperature_delta_c < 0.0, "%s: the vessel cools while the reaction absorbs heat" % case[0])
		_check(result.produced.has("gas"), "%s: the escaping gas is still recorded in the ledger" % case[0])


func _test_below_threshold_nothing_happens() -> void:
	print("-- below the onset temperature")
	var sim := LabSimulation.new(_db)
	for pair in [["thermal_decomposition_calcium_carbonate", "calcium_carbonate", 500.0], ["thermal_decomposition_sodium_bicarbonate", "sodium_bicarbonate", 60.0], ["thermal_dehydration_copper_sulfate_pentahydrate", "copper_sulfate_pentahydrate", 150.0]]:
		var vessel := VesselState.new()
		vessel.capacity_ml = 100.0
		vessel.add_solid(str(pair[1]), 2.0)
		vessel.temperature_c = float(pair[2])
		var result: ReactionResult = _burn(vessel, sim, str(pair[0]))
		_check(result.status != ReactionResult.Status.EXECUTED and absf(float(vessel.solids[str(pair[1])]) - 2.0) < 1.0e-9, "%s does not run at %.0f C" % [pair[1], float(pair[2])])


func _test_closed_vessel_keeps_gas() -> void:
	print("-- sealed vessel keeps the gas it makes")
	var sim := LabSimulation.new(_db)
	var vessel := VesselState.new()
	vessel.capacity_ml = 250.0
	vessel.add_solid("sodium_bicarbonate", 0.3)
	vessel.seal_system()
	vessel.temperature_c = 150.0
	var result: ReactionResult = _burn(vessel, sim, "thermal_decomposition_sodium_bicarbonate")
	_check(result.status == ReactionResult.Status.EXECUTED, "the reaction runs in a closed vessel")
	_check(vessel.gases.has("carbon_dioxide") and vessel.gases.has("water_vapor"), "carbon dioxide and water vapour stay in the closed vessel")
	_check(is_equal_approx(float(vessel.gases["carbon_dioxide"]), 0.3 / _mm("sodium_bicarbonate") / 2.0), "the retained carbon dioxide matches the stoichiometry")


func _test_dry_solid_does_not_dissolve() -> void:
	print("-- a dry solid cannot dissolve")
	var sim := LabSimulation.new(_db)
	var vessel := VesselState.new()
	vessel.capacity_ml = 100.0
	vessel.add_solid("sodium_carbonate", 2.0)
	for _step in range(50):
		sim.engine.step_vessel(vessel, 0.1, 0.0)
	_check(vessel.dissolved.is_empty() and absf(float(vessel.solids.get("sodium_carbonate", 0.0)) - 2.0) < 1.0e-9, "sodium carbonate stays solid with no water present")
	vessel.add_liquid("water", 50.0)
	for _step in range(200):
		sim.engine.step_vessel(vessel, 0.1, 0.0)
	_check(float(vessel.dissolved.get("sodium_carbonate", 0.0)) > 0.0, "it still dissolves once water is added")


func _test_limestone_on_the_burner() -> void:
	print("-- limestone in a dish over the burner (full simulation)")
	var sim := LabSimulation.new(_db)
	var burner := sim.spawn_object("bunsen_burner", Vector2(0.0, 0.0))
	var dish := sim.spawn_object("evaporating_dish_porcelain", Vector2(0.0, -150.0), {"solids": {"calcium_carbonate": 2.0}})
	dish.supported_by = burner.id
	burner.power_on = true
	var kinds := []
	sim.observation_added.connect(func(_id: String, entry: Dictionary) -> void: kinds.append(str(entry.get("kind", ""))))
	var below_threshold_early := true
	for step in range(6000):
		sim.step(0.1)
		if dish.vessel.temperature_c < 800.0 and not dish.vessel.solids.has("calcium_carbonate"):
			below_threshold_early = false
	_check(below_threshold_early, "no decomposition below 800 C")
	var oxide_g := float(dish.vessel.solids.get("calcium_oxide", 0.0))
	var expected := 2.0 / _mm("calcium_carbonate") * _mm("calcium_oxide")
	_check(absf(oxide_g - expected) < 0.02, "2 g limestone leaves %.3f g quicklime (expected %.3f)" % [oxide_g, expected])
	_check(float(dish.vessel.solids.get("calcium_carbonate", 0.0)) < 0.01, "the limestone is gone")
	_check(kinds.has("reaction"), "the heating is reported as an observation")


func _test_baking_soda_and_copper_sulfate_on_a_hot_plate() -> void:
	print("-- baking soda and blue copper sulfate on a hot plate (full simulation)")
	for case in [["sodium_bicarbonate", "sodium_carbonate", 250.0], ["copper_sulfate_pentahydrate", "copper_sulfate_anhydrous", 300.0]]:
		var sim := LabSimulation.new(_db)
		var plate := sim.spawn_object("hot_plate_basic", Vector2(0.0, 0.0))
		var dish := sim.spawn_object("evaporating_dish_porcelain", Vector2(0.0, -46.0), {"solids": {str(case[0]): 3.0}})
		dish.supported_by = plate.id
		plate.target_temperature_c = float(case[2])
		plate.power_on = true
		for _step in range(9000):
			sim.step(0.1)
		var product_g := float(dish.vessel.solids.get(str(case[1]), 0.0))
		_check(product_g > 0.5 and float(dish.vessel.solids.get(str(case[0]), 0.0)) < 0.001, "%s on a hot plate turns into %s (%.3f g)" % [case[0], case[1], product_g])


func _test_inspector_tells_what_happens_when_heated() -> void:
	print("-- inspector")
	var sim := LabSimulation.new(_db)
	var dish := sim.spawn_object("evaporating_dish_porcelain", Vector2(0.0, 0.0), {"solids": {"calcium_carbonate": 2.0}})
	var data: Dictionary = ObjectInspector.inspect(sim, dish.id)
	var found := false
	for row in data["rows"]:
		if str(row["label"]).begins_with("Heating") and str(row["value"]).contains("825"):
			found = true
	_check(found, "a vessel with limestone says what happens when it is heated")


func _test_save_validates() -> void:
	print("-- saving")
	var sim := LabSimulation.new(_db)
	var dish := sim.spawn_object("evaporating_dish_porcelain", Vector2(0.0, 0.0), {"solids": {"calcium_oxide": 1.0, "copper_sulfate_anhydrous": 1.0}})
	_check(dish != null and LabSessionStore._validate_snapshot(sim.capture_snapshot(), _db).is_empty(), "a vessel holding the new materials validates for saving")


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("  PASS  ", message)
	else:
		_failures += 1
		print("  FAIL  ", message)
