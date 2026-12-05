extends Node
## Headless tests for the electrolysis cell: amounts follow Faraday's law, the right products appear for each
## electrolyte, nothing happens with the power off or without an electrolyte, and the switch is a command.
## Run: godot --headless --path . res://tests/run_electrolysis_tests.tscn

const FARADAY := 96485.33212

var _db: ContentDatabase
var _checks := 0
var _failures := 0


func _ready() -> void:
	_db = ContentDatabase.new()
	_db.load_all()
	_check(_db.errors.is_empty(), "content loads without errors: %s" % str(_db.errors.slice(0, 5)))
	_test_data()
	_test_water_electrolysis()
	_test_copper_sulfate()
	_test_no_current_no_reaction()
	_test_switch_and_step()
	print("%d check(s), %d failure(s)" % [_checks, _failures])
	get_tree().quit(1 if _failures > 0 else 0)


func _vessel(liquids: Dictionary) -> VesselState:
	var vessel := VesselState.new()
	vessel.capacity_ml = 150.0
	for id in liquids.keys():
		vessel.add_liquid(id, float(liquids[id]))
	return vessel


func _closed(vessel: VesselState) -> VesselState:
	vessel.seal_system()
	return vessel


func _test_data() -> void:
	print("-- data")
	_check(is_equal_approx(_db.constant("faraday_c_per_mol", 0.0), FARADAY), "the Faraday constant is a data constant")
	var cell := _db.get_equipment("electrolysis_cell")
	_check(cell != null and cell.is_electrolysis_cell() and cell.supports("power"), "the electrolysis cell is defined and switchable")
	var ids: Array = _db.reaction_registry.get_enabled_reaction_ids_by_type("electrolysis")
	_check(ids.size() == 4, "four electrolysis reactions are enabled (%d)" % ids.size())
	for id in ids:
		var reaction: ReactionDefinition = _db.reactions[id]
		_check(reaction.electrons_transferred > 0.0, "%s declares its electrons" % id)


func _test_water_electrolysis() -> void:
	print("-- water in dilute sulfuric acid")
	var sim := LabSimulation.new(_db)
	var vessel := _closed(_vessel({"sulfuric_acid_0_1m": 100.0}))
	var current := 0.5
	var seconds := 60.0
	var log := ""
	for step in range(int(seconds / 0.1)):
		for event in sim.engine.execute_electrolysis(vessel, current, 0.1):
			log += str(event.get("text", "")) + "\n"
	var charge := current * seconds
	var expected_h2 := charge / (2.0 * FARADAY)
	var expected_o2 := charge / (4.0 * FARADAY)
	var h2 := float(vessel.gases.get("hydrogen_gas", 0.0))
	var o2 := float(vessel.gases.get("oxygen_gas", 0.0))
	_check(absf(h2 - expected_h2) / expected_h2 < 0.01, "H2 follows Faraday's law (%.6f mol, expected %.6f)" % [h2, expected_h2])
	_check(absf(o2 - expected_o2) / expected_o2 < 0.01, "O2 follows Faraday's law (%.6f mol, expected %.6f)" % [o2, expected_o2])
	_check(absf(h2 / o2 - 2.0) < 0.01, "hydrogen and oxygen come out 2 : 1 (%.3f)" % (h2 / o2))
	_check(log.to_lower().contains("hydrogen gas"), "the log announces the gas and its test")
	_check(not vessel.active_effects.is_empty(), "bubbles are shown while current flows")
	# Mass balance: 2 H2O are used per mole of reaction (n = 4 electrons), so the solvent shrinks accordingly.
	var water_used_ml := 100.0 - vessel.liquid_volume_ml()
	var expected_ml := charge / (4.0 * FARADAY) * 2.0 * 18.015
	_check(absf(water_used_ml - expected_ml) / expected_ml < 0.05, "water is consumed, not created from nothing (%.4f mL, expected %.4f)" % [water_used_ml, expected_ml])
	for electrolyte in ["sodium_hydroxide_0_1m", "sodium_sulfate_0_1m"]:
		var other := _closed(_vessel({electrolyte: 100.0}))
		for step in range(100):
			sim.engine.execute_electrolysis(other, current, 0.1)
		_check(float(other.gases.get("hydrogen_gas", 0.0)) > 0.0 and float(other.gases.get("oxygen_gas", 0.0)) > 0.0, "%s also gives hydrogen and oxygen" % electrolyte)


func _test_copper_sulfate() -> void:
	print("-- copper sulfate with graphite electrodes")
	var sim := LabSimulation.new(_db)
	var vessel := _closed(_vessel({"copper_ii_sulfate_0_1m": 100.0}))
	var colour_before := SolutionAppearance.liquid_color(vessel, _db)
	var current := 0.5
	var seconds := 600.0
	var log := ""
	for step in range(int(seconds / 0.1)):
		for event in sim.engine.execute_electrolysis(vessel, current, 0.1):
			log += str(event.get("text", "")) + "\n"
	var charge := current * seconds
	var expected_cu_mol := charge / (2.0 * FARADAY)
	var copper_g := float(vessel.solids.get("copper", 0.0))
	var copper_mol := copper_g / 63.546
	_check(absf(copper_mol - expected_cu_mol) / expected_cu_mol < 0.02, "copper deposited follows Faraday's law (%.4f g, expected %.4f g)" % [copper_g, expected_cu_mol * 63.546])
	var o2 := float(vessel.gases.get("oxygen_gas", 0.0))
	_check(absf(copper_mol / o2 - 2.0) < 0.05, "Cu : O2 is 2 : 1 (%.3f)" % (copper_mol / o2))
	_check(not vessel.gases.has("hydrogen_gas"), "no hydrogen forms: copper is discharged instead")
	_check(float(vessel.liquids.get("sulfuric_acid_0_1m", 0.0)) > 0.0 and float(vessel.liquids.get("copper_ii_sulfate_0_1m", 0.0)) < 100.0, "the solution turns into sulfuric acid as copper ions are used")
	var colour_after := SolutionAppearance.liquid_color(vessel, _db)
	_check(colour_after.b - colour_after.r < colour_before.b - colour_before.r or colour_after.get_luminance() > colour_before.get_luminance(), "the blue colour fades")
	_check(log.contains("reddish-brown"), "the copper deposit is announced")
	# it stops when the copper ions run out
	var small := _closed(_vessel({"copper_ii_sulfate_0_1m": 1.0}))
	for step in range(20000):
		sim.engine.execute_electrolysis(small, 2.0, 0.1)
	_check(float(small.liquids.get("copper_ii_sulfate_0_1m", 0.0)) <= 1.0e-6, "all the copper ions are used up, never more")
	_check(float(small.solids.get("copper", 0.0)) <= 0.0064 + 1.0e-4, "no more copper than the dissolved ions can give (%.4f g from 1 mL of 0.1 M)" % float(small.solids.get("copper", 0.0)))


func _test_no_current_no_reaction() -> void:
	print("-- nothing without current or electrolyte")
	var sim := LabSimulation.new(_db)
	var vessel := _closed(_vessel({"sulfuric_acid_0_1m": 50.0}))
	sim.engine.execute_electrolysis(vessel, 0.0, 1.0)
	_check(vessel.gases.is_empty(), "zero current produces nothing")
	for step in range(50):
		sim.engine.step_vessel(vessel, 1.0, 0.0)
	_check(vessel.gases.is_empty(), "ordinary stepping never electrolyses on its own")
	var water := _closed(_vessel({"water": 50.0}))
	sim.engine.execute_electrolysis(water, 0.5, 10.0)
	_check(water.gases.is_empty(), "pure water has no ions to carry the current")
	var empty := VesselState.new()
	empty.capacity_ml = 150.0
	_check(sim.engine.execute_electrolysis(empty, 0.5, 10.0).is_empty(), "an empty cell does nothing")


func _test_switch_and_step() -> void:
	print("-- power switch")
	var sim := LabSimulation.new(_db)
	var cell := sim.spawn_object("electrolysis_cell", Vector2(300, 300), {"liquids": {"sulfuric_acid_0_1m": 80.0}}) if sim.has_method("spawn_object") else null
	if cell == null:
		_check(false, "spawn_object is available to create a cell for the switch test")
		return
	var command := PowerCommand.new()
	command.context = InteractionContext.new()
	command.context.source = cell.id
	command.context.payload = {"power": "toggle"}
	var verdict := command.validate(sim)
	_check(verdict.is_success, "the power command validates on a cell")
	command.execute(sim)
	_check(cell.power_on, "the switch turns the cell on")
	cell.vessel.seal_system()
	for step in range(300):
		sim.step(0.1)
	_check(float(cell.vessel.gases.get("hydrogen_gas", 0.0)) > 0.0, "a powered cell makes hydrogen during normal simulation steps")
	var restored := LabObject.from_dictionary(cell.to_dictionary())
	_check(restored.power_on, "the power state survives save and load")
	cell.power_on = false
	var before := float(cell.vessel.gases.get("hydrogen_gas", 0.0))
	for step in range(100):
		sim.step(0.1)
	_check(is_equal_approx(float(cell.vessel.gases.get("hydrogen_gas", 0.0)), before), "switching off stops the reaction")
	var beaker := sim.spawn_object("beaker_250ml", Vector2(500, 300), {})
	var bad := PowerCommand.new()
	bad.context = InteractionContext.new()
	bad.context.source = beaker.id
	_check(not bad.validate(sim).is_success, "a beaker has no power switch")


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("  PASS  ", message)
		return
	_failures += 1
	print("  FAIL  ", message)
