extends Node
## Headless tests for the burette stand and the tongs (hot-vessel handling rule).
## Run: godot --headless --path . res://tests/run_handling_tests.tscn

var _db: ContentDatabase
var _checks: int = 0
var _failures: int = 0


func _ready() -> void:
	_db = ContentDatabase.new()
	_db.load_all()
	_check(_db.errors.is_empty(), "content loads without errors: %s" % str(_db.errors))
	_test_stand_support_rules()
	_test_burette_stands_on_stand_only()
	_test_hot_vessel_needs_tongs()
	_test_save_round_trip()
	_test_held_and_loader_rules()
	_test_review_followups()
	print("%d check(s), %d failure(s)" % [_checks, _failures])
	get_tree().quit(1 if _failures > 0 else 0)


func _test_stand_support_rules() -> void:
	print("-- the stand carries only a burette; plates never take one")
	var stand := _db.get_equipment("burette_stand")
	var burette := _db.get_equipment("burette_50ml")
	_check(stand != null and stand.library_spawnable and not stand.movable, "the stand is a fixed appliance that can be added from the Library")
	_check(stand.can_support(burette), "a burette may be clamped in the stand")
	_check(not stand.can_support(_db.get_equipment("beaker_250ml")), "a beaker may not be clamped in the stand")
	_check(not _db.get_equipment("hot_plate_basic").can_support(burette), "a burette does not stand on a hot plate")
	_check(not _db.get_equipment("cold_plate_basic").can_support(burette), "a burette does not stand on a cold plate")
	_check(not _db.get_equipment("bunsen_burner").can_support(burette), "a burette does not stand on a burner")
	_check(_db.get_equipment("hot_plate_basic").can_support(_db.get_equipment("beaker_250ml")), "a beaker still fits on a hot plate")
	var tongs := _db.get_equipment("tongs")
	_check(tongs != null and tongs.enables_hot_handling() and tongs.movable, "tongs are movable and enable hot handling")
	_check(not _db.get_equipment("beaker_250ml").enables_hot_handling(), "a beaker does not enable hot handling")


func _test_burette_stands_on_stand_only() -> void:
	print("-- placing a burette on the stand")
	var sim := LabSimulation.new(_db)
	var stand := sim.spawn_object("burette_stand", Vector2(0.0, 0.0))
	var burette := sim.spawn_object("burette_50ml", Vector2(300.0, 0.0), {"liquids": {"water": 50.0}})
	var place := PlaceCommand.new().with_context(InteractionContext.create(&"place", burette.id, stand.id, {"device": "test"}, {"mode": PlaceCommand.MODE_SUPPORT}, 0.0))
	var result := place.validate(sim)
	_check(result.is_success, "a burette can be put on the stand: %s" % result.message)
	_check(place.execute(sim).is_success, "the placement runs")
	_check(burette.supported_by == stand.id, "the burette is carried by the stand")
	_check(is_equal_approx(burette.position.y, stand.position.y - 190.0), "its tip sits at the stand's support height")
	var beaker := sim.spawn_object("beaker_250ml", Vector2(300.0, 0.0))
	var bad := PlaceCommand.new().with_context(InteractionContext.create(&"place", beaker.id, stand.id, {"device": "test"}, {"mode": PlaceCommand.MODE_SUPPORT}, 0.0))
	_check(not bad.validate(sim).is_success, "a beaker is refused by the stand")


func _test_hot_vessel_needs_tongs() -> void:
	print("-- a hot vessel can be picked up only with tongs on the bench")
	var sim := LabSimulation.new(_db)
	var beaker := sim.spawn_object("beaker_250ml", Vector2(0.0, 0.0), {"liquids": {"water": 100.0}})
	var threshold := _db.constant("temperature_hot_label_c", 60.0)
	beaker.vessel.temperature_c = threshold - 1.0
	_check(_pick(sim, beaker).is_success, "a warm beaker below the HOT threshold is picked up by hand")
	beaker.vessel.temperature_c = threshold
	var refused := _pick(sim, beaker)
	_check(not refused.is_success and refused.message.contains("tongs"), "a beaker at the threshold is refused and the reason names tongs: %s" % refused.message)
	var empty := sim.spawn_object("beaker_100ml", Vector2(200.0, 0.0))
	empty.vessel.temperature_c = 200.0
	_check(_pick(sim, empty).is_success, "an empty vessel has no hot contents, so it is not refused")
	var tongs_object := sim.spawn_object("tongs", Vector2(400.0, 0.0))
	_check(_pick(sim, beaker).is_success, "with tongs on the bench the hot beaker can be moved")
	_check(_pick(sim, tongs_object).is_success, "the tongs themselves can be picked up")


func _test_save_round_trip() -> void:
	print("-- stand and tongs survive save and load")
	var sim := LabSimulation.new(_db)
	var stand := sim.spawn_object("burette_stand", Vector2(0.0, 0.0))
	var burette := sim.spawn_object("burette_50ml", Vector2(0.0, -190.0))
	burette.supported_by = stand.id
	sim.spawn_object("tongs", Vector2(300.0, 0.0))
	var snapshot: Dictionary = sim.capture_snapshot()
	var restored := LabSimulation.new(_db)
	restored.restore_snapshot(snapshot)
	_check(restored.state.objects.size() == 3, "all three objects come back")
	_check(restored.state.get_object(burette.id).supported_by == stand.id, "the burette is still on the stand")


func _test_held_and_loader_rules() -> void:
	print("-- a lifted burette frees the stand; a bad saved support is refused")
	var sim := LabSimulation.new(_db)
	var stand := sim.spawn_object("burette_stand", Vector2(0.0, 0.0))
	var first := sim.spawn_object("burette_50ml", Vector2(0.0, -190.0))
	first.supported_by = stand.id
	var second := sim.spawn_object("burette_50ml", Vector2(300.0, 0.0))
	var place := PlaceCommand.new().with_context(InteractionContext.create(&"place", second.id, stand.id, {"device": "test"}, {"mode": PlaceCommand.MODE_SUPPORT}, 0.0))
	_check(not place.validate(sim).is_success, "a second burette is refused while the first is clamped")
	sim.held_object_id = first.id
	_check(place.validate(sim).is_success, "while the first burette is lifted in the air the stand is free")
	sim.held_object_id = ""
	var plate := sim.spawn_object("hot_plate_basic", Vector2(600.0, 0.0))
	var bad: Dictionary = sim.capture_snapshot()
	bad["objects"][second.id]["supported_by"] = plate.id
	var message := LabSessionStore._validate_snapshot(bad, _db)
	_check(message.contains("cannot carry"), "a saved burette on a hot plate is refused (%s)" % message)


func _test_review_followups() -> void:
	print("-- follow-ups from the pull request review")
	# 1. the power switch only claims a current for a liquid the engine can electrolyse
	var sim := LabSimulation.new(_db)
	var cell := sim.spawn_object("electrolysis_cell", Vector2(0.0, 0.0), {"liquids": {"water": 80.0}})
	var power := PowerCommand.new().with_context(InteractionContext.create(&"power", cell.id, "", {"device": "test"}, {"power": "on"}, 0.0))
	var water_result := power.execute(sim)
	_check(water_result.is_success and not water_result.message.contains("Current flows"), "pure water is not claimed to carry a current: %s" % water_result.message)
	var cell2 := sim.spawn_object("electrolysis_cell", Vector2(300.0, 0.0), {"liquids": {"sulfuric_acid_0_1m": 80.0}})
	var power2 := PowerCommand.new().with_context(InteractionContext.create(&"power", cell2.id, "", {"device": "test"}, {"power": "on"}, 0.0))
	_check(power2.execute(sim).message.contains("Current flows"), "dilute sulfuric acid does carry a current")
	# 2. the capacity check counts the solvent water a consumed solution returns
	var tight := LabSimulation.new(_db)
	var beaker := tight.spawn_object("beaker_100ml", Vector2(0.0, 0.0), {"liquids": {"hydrochloric_acid_0_1m": 50.0, "sodium_hydroxide_0_1m": 50.0}})
	for _i in range(40):
		tight.step(0.1)
	_check(beaker.vessel.liquid_volume_ml() <= beaker.vessel.capacity_ml + 0.01, "a full beaker never ends more than 0.01 mL over capacity (%.4f of %.1f mL)" % [beaker.vessel.liquid_volume_ml(), beaker.vessel.capacity_ml])
	var restored := LabSimulation.new(_db)
	var message := LabSessionStore._validate_snapshot(tight.capture_snapshot(), _db)
	_check(message == "", "the resulting session still validates on load (%s)" % message)
	# 3. a plain-text formula finds a reagent whose display formula uses subscripts
	_check(LibraryPanel._ascii_formula("CuSO₄(aq)") == "CuSO4(aq)", "subscript digits are normalised for search")
	_check(LibraryPanel._ascii_formula("Fe³⁺").contains("Fe3"), "superscript digits are normalised for search")


func _pick(sim: LabSimulation, item: LabObject) -> InteractionResult:
	return PickUpCommand.new().with_context(InteractionContext.create(&"pick_up", item.id, "", {"device": "test"}, {}, 0.0)).validate(sim)


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		print("FAIL: ", message)
