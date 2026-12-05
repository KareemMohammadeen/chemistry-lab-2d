extends Node
## Headless tests for the explicit "no reaction" catalogue and the limestone vs sandstone comparison
## (Prep 1, term 2 listing; not yet checked against the official book).
## Run: godot --headless --path . res://tests/run_no_reaction_tests.tscn

var _db: ContentDatabase
var _checks: int = 0
var _failures: int = 0


func _ready() -> void:
	_db = ContentDatabase.new()
	_db.load_all()
	_check(_db.errors.is_empty(), "content loads without errors: %s" % str(_db.errors))
	_check(_db.no_reaction_pairs.size() >= 1, "the no-reaction catalogue loaded (%d entries)" % _db.no_reaction_pairs.size())
	_test_sand_and_acid()
	_test_limestone_still_reacts()
	_test_unlisted_pair_is_silent()
	_test_reported_once_and_saved()
	_test_catalogue_rejects_contradictions()
	print("%d check(s), %d failure(s)" % [_checks, _failures])
	get_tree().quit(1 if _failures > 0 else 0)


func _vessel() -> VesselState:
	var vessel := VesselState.new()
	vessel.capacity_ml = 250.0
	return vessel


func _kinds(events: Array) -> Array:
	var kinds: Array = []
	for event in events:
		kinds.append(str((event as Dictionary).get("kind", "")))
	return kinds


func _test_sand_and_acid() -> void:
	print("-- sand in dilute hydrochloric acid")
	var sim := LabSimulation.new(_db)
	var vessel := _vessel()
	vessel.add_liquid("hydrochloric_acid_0_1m", 50.0)
	_check(not _kinds(sim.engine.step_vessel(vessel, 0.1, 0.0)).has("no_reaction"), "acid alone reports nothing")
	vessel.add_solid("sand", 5.0)
	var events: Array = sim.engine.step_vessel(vessel, 0.1, 0.0)
	_check(_kinds(events).has("no_reaction"), "sand plus dilute acid reports an explicit no-reaction")
	_check(float(vessel.solids.get("sand", 0.0)) == 5.0 and vessel.gases.is_empty(), "nothing is consumed and no gas forms")


func _test_limestone_still_reacts() -> void:
	print("-- limestone in dilute hydrochloric acid")
	var sim := LabSimulation.new(_db)
	var vessel := _vessel()
	vessel.add_liquid("hydrochloric_acid_0_1m", 50.0)
	vessel.add_solid("calcium_carbonate", 1.0)
	var events: Array = sim.engine.step_vessel(vessel, 1.0, 0.0)
	_check(not _kinds(events).has("no_reaction"), "limestone plus acid is not reported as no reaction")
	_check(float(vessel.solids.get("calcium_carbonate", 0.0)) < 1.0, "limestone is consumed by the acid")
	var fizz := ""
	for event in events:
		fizz += str(event.get("text", ""))
	_check(fizz.contains("CO₂"), "carbon dioxide is released and announced (it escapes from the open vessel)")


func _test_unlisted_pair_is_silent() -> void:
	print("-- an unlisted pair is unknown, not 'no reaction'")
	var sim := LabSimulation.new(_db)
	var vessel := _vessel()
	vessel.add_liquid("vegetable_oil", 20.0)
	vessel.add_solid("sand", 5.0)
	_check(not _kinds(sim.engine.step_vessel(vessel, 0.1, 0.0)).has("no_reaction"), "no entry, no claim")


func _test_reported_once_and_saved() -> void:
	print("-- reported once and survives save and load")
	var sim := LabSimulation.new(_db)
	var dish := sim.spawn_object("beaker_250ml", Vector2(0.0, 0.0), {"liquids": {"hydrochloric_acid_0_1m": 50.0}, "solids": {"sand": 5.0}})
	var heard := []
	sim.observation_added.connect(func(_id: String, entry: Dictionary) -> void: heard.append(str(entry.get("kind", ""))))
	for _step in range(30):
		sim.step(0.1)
	_check(heard.count("no_reaction") == 1, "the no-reaction note appears exactly once (%d)" % heard.count("no_reaction"))
	var snapshot := sim.capture_snapshot()
	_check(LabSessionStore._validate_snapshot(snapshot, _db).is_empty(), "the state validates for saving")
	var restored := LabSimulation.new(_db)
	restored.restore_snapshot(snapshot)
	var again := []
	restored.observation_added.connect(func(_id: String, entry: Dictionary) -> void: again.append(str(entry.get("kind", ""))))
	for _step in range(30):
		restored.step(0.1)
	_check(again.count("no_reaction") == 0, "a restored vessel does not repeat the note")
	_check(dish != null, "the beaker exists")


func _test_catalogue_rejects_contradictions() -> void:
	print("-- the catalogue cannot contradict a real reaction")
	for entry_value in _db.no_reaction_pairs:
		var entry: Dictionary = entry_value
		for reaction_id in _db.reactions.keys():
			var reaction: ReactionDefinition = _db.reactions[reaction_id]
			# Electrolysis needs a powered cell, so mixing alone never triggers it (see ContentDatabase).
			if reaction.reactants.is_empty() or reaction.type == "electrolysis":
				continue
			var covered := true
			for reactant_value in reaction.reactants:
				if not (entry["participants"] as Array).has(str((reactant_value as Dictionary).get("chemical_id", ""))):
					covered = false
			_check(not covered, "'%s' does not contradict '%s'" % [entry["id"], reaction_id])


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("  PASS  ", message)
	else:
		_failures += 1
		print("  FAIL  ", message)
