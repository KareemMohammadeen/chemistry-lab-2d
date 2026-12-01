extends Node
## Headless tests for the Bunsen burner / porcelain dish and the "burning magnesium ribbon" experiment
## (Prep 1, term 2, per a third-party listing; not yet checked against the official book).
## Run: godot --headless --path . res://tests/run_burner_tests.tscn

var _db: ContentDatabase
var _checks: int = 0
var _failures: int = 0


func _ready() -> void:
	_db = ContentDatabase.new()
	_db.load_all()
	_check(_db.errors.is_empty(), "content loads without errors: %s" % str(_db.errors))
	_test_support_rules()
	_test_magnesium_burns_in_an_open_dish()
	_test_no_burn_without_flame()
	_test_closed_vessel_runs_out_of_oxygen()
	_test_save_validates()
	print("%d check(s), %d failure(s)" % [_checks, _failures])
	get_tree().quit(1 if _failures > 0 else 0)


func _test_support_rules() -> void:
	print("-- the burner only carries the porcelain dish")
	var burner := _db.get_equipment("bunsen_burner")
	_check(burner != null and burner.is_heater() and burner.library_spawnable, "the burner is a heater that can be added from the Library")
	_check(burner.can_support(_db.get_equipment("evaporating_dish_porcelain")), "a porcelain dish may stand on the burner")
	_check(not burner.can_support(_db.get_equipment("beaker_250ml")), "a glass beaker may not stand on the burner")
	_check(_db.get_equipment("hot_plate_basic").can_support(_db.get_equipment("evaporating_dish_porcelain")), "the dish still fits on a hot plate")
	_check(_db.get_equipment("hot_plate_basic").can_support(_db.get_equipment("beaker_250ml")), "a beaker still fits on a hot plate")


func _setup() -> Array:
	var sim := LabSimulation.new(_db)
	var burner := sim.spawn_object("bunsen_burner", Vector2(0.0, 0.0))
	var dish := sim.spawn_object("evaporating_dish_porcelain", Vector2(0.0, -150.0), {"solids": {"magnesium": 0.5}})
	dish.supported_by = burner.id
	return [sim, burner, dish]


func _test_magnesium_burns_in_an_open_dish() -> void:
	print("-- magnesium ribbon in a dish over a lit burner")
	var parts := _setup()
	var sim: LabSimulation = parts[0]
	var burner: LabObject = parts[1]
	var dish: LabObject = parts[2]
	burner.power_on = true
	var peak := 0.0
	var burned_at := -1.0
	var first_enthalpy_check := false
	for step in range(1200):
		sim.step(0.1)
		peak = maxf(peak, dish.vessel.temperature_c)
		if burned_at < 0.0 and dish.vessel.solids.has("magnesium_oxide"):
			burned_at = dish.vessel.temperature_c
			first_enthalpy_check = true
	_check(first_enthalpy_check, "magnesium oxide forms")
	_check(burned_at >= 650.0, "burning starts only at or above 650 degC (started at %.1f)" % burned_at)
	_check(not dish.vessel.solids.has("magnesium") or float(dish.vessel.solids["magnesium"]) < 0.01, "the magnesium is used up")
	var oxide_g := float(dish.vessel.solids.get("magnesium_oxide", 0.0))
	var expected := 0.5 / 24.305 * 40.304
	# Known limitation: magnesium vapour is not tracked in an open vessel, so a little metal that boils
	# before it burns is lost. The burn is fast enough that this stays under 3 %.
	_check(oxide_g <= expected + 1.0e-6 and oxide_g > expected * 0.97,
		"0.5 g Mg gives %.3f g MgO by stoichiometry, within 3 percent (got %.3f)" % [expected, oxide_g])
	_check(dish.vessel.gases.is_empty(), "no oxygen ledger entry is created from open air")


func _test_no_burn_without_flame() -> void:
	print("-- no flame, no reaction")
	var parts := _setup()
	var sim: LabSimulation = parts[0]
	var dish: LabObject = parts[2]
	for _step in range(600):
		sim.step(0.1)
	_check(dish.vessel.solids.has("magnesium") and not dish.vessel.solids.has("magnesium_oxide"), "magnesium in air at room temperature stays unchanged")


func _test_closed_vessel_runs_out_of_oxygen() -> void:
	print("-- sealed vessel: only the trapped air can burn the metal")
	var sim := LabSimulation.new(_db)
	var vessel := VesselState.new()
	vessel.capacity_ml = 60.0
	vessel.add_solid("magnesium", 5.0)
	vessel.seal_system()
	vessel.temperature_c = 700.0
	var before := vessel.trapped_air_moles
	var o2_available := before * 0.2095
	var result: ReactionResult = sim.engine.execute_registered_reaction("combustion_magnesium_oxygen", vessel)
	_check(result.status == ReactionResult.Status.EXECUTED, "the sealed vessel burns some magnesium")
	var used_mg_mol := (5.0 - float(vessel.solids.get("magnesium", 0.0))) / 24.305
	_check(used_mg_mol <= 2.0 * o2_available + 1.0e-9, "no more magnesium burns than the trapped oxygen allows")
	_check(vessel.trapped_air_moles < before, "the trapped air loses the oxygen that burned")


func _test_save_validates() -> void:
	print("-- the burner scene saves")
	var parts := _setup()
	var sim: LabSimulation = parts[0]
	(parts[1] as LabObject).power_on = true
	for _step in range(200):
		sim.step(0.1)
	_check(LabSessionStore._validate_snapshot(sim.capture_snapshot(), _db).is_empty(), "the state validates for saving")


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("  PASS  ", message)
	else:
		_failures += 1
		print("  FAIL  ", message)
