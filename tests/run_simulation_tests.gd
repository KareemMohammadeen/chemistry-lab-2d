extends Node
## Headless scenario tests for the simulation core. No window, no views: it drives the same
## commands the interface uses and checks the laboratory state.
##
## One-time setup (creates the class cache; also done by opening the project in the editor):
##   godot --headless --path . --import
## Run (as a scene so the EventBus / InputManager autoloads exist before any script compiles):
##   godot --headless --path . res://tests/run_simulation_tests.tscn
## Exit code is 0 when every check passes.

const SETUP_PATH := "res://data/setups/first_demo.json"
const STEP_S := 0.1
const TOLERANCE_ML := 0.01
const SESSION_TEST_PATH := "user://session_roundtrip_test.json"
const INVALID_SESSION_TEST_PATH := "user://invalid_lab_session.json"

var _host: SimulationHost
var _checks: int = 0
var _failures: int = 0


func _ready() -> void:
	var content := ContentDatabase.new()
	content.load_all()
	_check(content.errors.is_empty(), "content loads without errors: %s" % str(content.errors))
	_host = SimulationHost.new()
	_check(_host.initialise(content, SETUP_PATH), "first demo setup loads")

	_test_setup()
	_test_infinite_spawn_and_reagents()
	_test_invalid_actions_explain_themselves()
	_test_water_and_copper_sulfate_demo()
	_test_undo_and_redo()
	_test_neutralisation()
	_test_heating_and_thermometer()
	_test_pour_moves_dissolved_substance()
	_test_reference_data()
	_test_gas_closed_system_and_magnesium_demo()
	_test_guided_experiment_progress()
	_test_reaction_registry_and_matcher()
	_test_save_load_session()
	_test_state_replacement_contract()
	_test_generic_stoichiometry()
	_test_every_registered_reaction()
	_test_simulation_clock()

	print("\n%d check(s), %d failure(s)" % [_checks, _failures])
	# The host is a Node that was never added to the tree, so nothing else frees it.
	_host.free()
	_host = null
	get_tree().quit(1 if _failures > 0 else 0)


# ---------------------------------------------------------------- scenarios

func _test_setup() -> void:
	_fresh()
	print("-- setup")
	_check(_sim().state.objects.size() == 11, "11 objects on the starting bench (found %d)" % _sim().state.objects.size())
	for equipment_id in ["beaker_250ml", "test_tube_20ml", "erlenmeyer_flask_250ml", "reagent_bottle_500ml",
			"dropper_3ml", "thermometer_general", "hot_plate_basic"]:
		_check(_find(equipment_id) != null, "equipment present: %s" % equipment_id)
	for chemical_id in ["water", "sodium_chloride", "copper_sulfate_pentahydrate", "hydrochloric_acid_0_1m", "sodium_hydroxide_0_1m"]:
		_check(_find("reagent_bottle_500ml", chemical_id) != null, "a bottle holds %s" % chemical_id)


func _test_infinite_spawn_and_reagents() -> void:
	_fresh()
	print("-- infinite workbench, spawning and direct reagents")
	var spawn := SpawnObjectCommand.new()
	spawn.context = InteractionContext.create(&"spawn", "", "", {"device": "test"}, {
		"equipment_id": "beaker_250ml",
		"position": Vector2(-12500.0, 34200.0),
		"contents": {},
	}, _sim().state.time_s)
	var spawn_result := _host.submit(spawn)
	_check(spawn_result.is_success, "spawn a new beaker anywhere on the infinite workbench")
	var beaker := _sim().state.get_object(spawn.created_object_id)
	_check(beaker != null and beaker.position.is_equal_approx(Vector2(-12500.0, 34200.0)),
		"the new beaker keeps its world position far beyond the original canvas")
	_check(_sim().state.objects.size() == 12, "spawning adds one object without rebuilding the setup")

	var water := AddReagentCommand.new()
	water.context = InteractionContext.create(&"add_reagent", beaker.id, "", {"device": "test"},
		{"chemical_id": "water", "amount": 50.0}, _sim().state.time_s)
	var water_result := _host.submit(water)
	_check(water_result.is_success, "add classroom water directly from the Library")
	_near(beaker.vessel.liquid_volume_ml(), 50.0, "the beaker receives 50 mL of water")

	var salt := AddReagentCommand.new()
	salt.context = InteractionContext.create(&"add_reagent", beaker.id, "", {"device": "test"},
		{"chemical_id": "sodium_chloride", "amount": 5.0}, _sim().state.time_s)
	var salt_result := _host.submit(salt)
	_check(salt_result.is_success, "add table salt directly from the Library")
	_check(absf(float(beaker.vessel.solids.get("sodium_chloride", 0.0)) - 5.0) < 0.001,
		"the beaker receives 5 g of table salt")
	_expect_success(MixCommand.new(), &"mix", beaker.id, "", {}, "mix the water and table salt")
	_check(beaker.vessel.stir_time_left_s > 0.0, "mix starts the stirring period")
	_check(_host.undo().is_success, "undo reverses the latest workbench operation")
	beaker = _sim().state.get_object(spawn.created_object_id)
	_check(beaker.vessel.stir_time_left_s <= 0.0, "undo restores the state before stirring")
	_check(_host.redo().is_success, "redo restores the mixing operation")


func _test_invalid_actions_explain_themselves() -> void:
	_fresh()
	print("-- invalid actions")
	var beaker := _find("beaker_250ml")
	var tube := _find("test_tube_20ml")
	var bottle := _find("reagent_bottle_500ml", "water")
	_expect_failure(PourCommand.new(), &"pour", beaker.id, beaker.id, {}, "pour into itself")
	_expect_failure(PourCommand.new(), &"pour", tube.id, beaker.id, {}, "pour from an empty tube")
	_expect_success(PlaceCommand.new(), &"place", bottle.id, "",
		{"mode": PlaceCommand.MODE_SURFACE, "position": Vector2(-2400.0, 5300.0)}, "place anywhere on the infinite workbench")
	_expect_failure(HeatCommand.new(), &"heat", beaker.id, "", {}, "heat a vessel that is not on the hot plate")
	_expect_failure(PlaceCommand.new(), &"place", bottle.id, _find("hot_plate_basic").id,
		{"mode": PlaceCommand.MODE_SUPPORT}, "put a reagent bottle on the hot plate")
	var failed := 0
	for entry in _host.commands.history:
		if not bool(entry["ok"]) and str(entry["reason"]) != "":
			failed += 1
	_check(failed == 4, "all four rejected commands are in the command log with a reason (%d)" % failed)


func _test_water_and_copper_sulfate_demo() -> void:
	_fresh()
	print("-- demo: water + copper sulfate")
	var beaker := _find("beaker_250ml")
	var water_bottle := _find("reagent_bottle_500ml", "water")
	var salt_bottle := _find("reagent_bottle_500ml", "copper_sulfate_pentahydrate")

	_expect_success(PickUpCommand.new(), &"pick_up", beaker.id, "", {}, "pick up the beaker")
	_check(_sim().held_object_id == beaker.id, "the beaker is held")
	_expect_success(PlaceCommand.new(), &"place", beaker.id, "",
		{"mode": PlaceCommand.MODE_SURFACE, "position": Vector2(600.0, 740.0)}, "place the beaker on the bench")
	_check(_sim().held_object_id == "", "nothing is held after placing")
	_check(beaker.position.is_equal_approx(Vector2(600.0, 740.0)), "the beaker stands where it was put")

	_expect_success(PourCommand.new(), &"pour", water_bottle.id, beaker.id, {"amount_ml": 100.0}, "pour 100 mL of water")
	_near(beaker.vessel.liquid_volume_ml(), 100.0, "the beaker holds 100 mL of liquid")
	_near(water_bottle.vessel.liquid_volume_ml(), 350.0, "the bottle lost 100 mL")
	_check(SolutionAppearance.liquid_color(beaker.vessel, _host.database).b > 0.0, "water has a colour value")
	var clear_color := SolutionAppearance.liquid_color(beaker.vessel, _host.database)

	_expect_success(AddSolidCommand.new(), &"add_solid", salt_bottle.id, beaker.id, {"amount_g": 5.0}, "add 5 g of copper sulfate")
	_near(float(beaker.vessel.solids.get("copper_sulfate_pentahydrate", 0.0)), 5.0, "5 g of crystals lie in the beaker")
	_run_seconds(2.0)
	_check(float(beaker.vessel.dissolved.get("copper_sulfate_pentahydrate", 0.0)) > 0.0, "crystals have started to dissolve")
	_run_seconds(120.0)
	_near(float(beaker.vessel.dissolved.get("copper_sulfate_pentahydrate", 0.0)), 5.0, "all 5 g dissolved (well below the solubility limit)")
	_check(float(beaker.vessel.solids.get("copper_sulfate_pentahydrate", 0.0)) < 0.05, "no crystals remain")

	var blue := SolutionAppearance.liquid_color(beaker.vessel, _host.database)
	_check(blue.b > blue.r + 0.1, "the solution is blue (%s)" % str(blue))
	_check(blue != clear_color, "the colour changed from plain water")
	var texts: Array = []
	for entry in beaker.vessel.observations:
		texts.append(str(entry["text"]))
	_check(texts.any(func(t: String) -> bool: return t.to_lower().contains("blue")), "an observation mentions the blue colour: %s" % str(texts))

	var data := ObjectInspector.inspect(_sim(), beaker.id)
	_check(not data.is_empty() and data["title"] == "Beaker 250 mL", "the inspector names the beaker")
	_check(data["contents"].size() == 2, "the inspector lists water and copper sulfate")
	_check(data["observations"].size() >= 1, "the inspector explains what happened")
	var action_ids: Array = []
	for action in data["actions"]:
		action_ids.append(action["id"])
	_check(action_ids.has("pour") and action_ids.has("mix") and action_ids.has("heat"), "the inspector offers Pour, Mix and Heat")


func _test_undo_and_redo() -> void:
	_fresh()
	print("-- undo and redo")
	var beaker := _find("beaker_250ml")
	var bottle := _find("reagent_bottle_500ml", "water")
	_expect_success(PourCommand.new(), &"pour", bottle.id, beaker.id, {"amount_ml": 60.0}, "pour 60 mL")
	_run_seconds(1.0)
	_check(_host.undo().is_success, "undo succeeds")
	beaker = _find("beaker_250ml")
	bottle = _find("reagent_bottle_500ml", "water")
	_near(beaker.vessel.liquid_volume_ml(), 0.0, "undo empties the beaker")
	_near(bottle.vessel.liquid_volume_ml(), 450.0, "undo refills the bottle")
	_check(_host.redo().is_success, "redo succeeds")
	beaker = _find("beaker_250ml")
	_near(beaker.vessel.liquid_volume_ml(), 60.0, "redo pours again")
	_check(not _host.redo().is_success, "a second redo is refused")
	_check(_host.undo().is_success and not _host.undo().is_success, "undo twice: the second has nothing to undo")


func _test_neutralisation() -> void:
	_fresh()
	print("-- neutralisation")
	var flask := _find("erlenmeyer_flask_250ml")
	var acid := _find("reagent_bottle_500ml", "hydrochloric_acid_0_1m")
	var base := _find("reagent_bottle_500ml", "sodium_hydroxide_0_1m")
	_expect_success(PourCommand.new(), &"pour", acid.id, flask.id, {"amount_ml": 50.0}, "pour 50 mL of acid")
	var acid_ph := AcidBase.compute_ph(flask.vessel, _host.database)
	_check(absf(acid_ph - 1.0) < 0.1, "0.1 M strong acid has pH about 1 (%.2f)" % acid_ph)
	_expect_success(PourCommand.new(), &"pour", base.id, flask.id, {"amount_ml": 50.0}, "pour 50 mL of base")
	_run_seconds(2.0)
	var ph := AcidBase.compute_ph(flask.vessel, _host.database)
	_check(absf(ph - 7.0) < 0.5, "equal amounts of strong acid and base give pH about 7 (%.2f)" % ph)
	var ambient := _host.database.constant("ambient_temperature_c", 22.0)
	_check(flask.vessel.temperature_c > ambient + 0.2, "neutralisation warms the mixture (%.2f degC)" % flask.vessel.temperature_c)


func _test_heating_and_thermometer() -> void:
	_fresh()
	print("-- heating and thermometer")
	var beaker := _find("beaker_250ml")
	var bottle := _find("reagent_bottle_500ml", "water")
	var plate := _find("hot_plate_basic")
	var thermometer := _find("thermometer_general")
	_expect_success(PourCommand.new(), &"pour", bottle.id, beaker.id, {"amount_ml": 100.0}, "pour 100 mL of water")
	_expect_success(PlaceCommand.new(), &"place", beaker.id, plate.id, {"mode": PlaceCommand.MODE_SUPPORT}, "put the beaker on the hot plate")
	_check(beaker.supported_by == plate.id, "the beaker stands on the hot plate")
	_expect_success(PlaceCommand.new(), &"insert", thermometer.id, beaker.id, {"mode": PlaceCommand.MODE_INSERT}, "put the thermometer in the beaker")
	_expect_success(HeatCommand.new(), &"heat", beaker.id, "", {"power": "on", "target_c": 80.0}, "switch the hot plate on")
	var ambient := _host.database.constant("ambient_temperature_c", 22.0)
	_run_seconds(120.0)
	_check(plate.surface_temperature_c > ambient + 30.0, "the plate surface heated up (%.1f degC)" % plate.surface_temperature_c)
	_check(beaker.vessel.temperature_c > ambient + 25.0, "the water heated up (%.1f degC)" % beaker.vessel.temperature_c)
	_check(beaker.vessel.temperature_c < HeatSystem.boiling_point_c(_host.database) + 0.01, "the water never exceeds the boiling point")
	_near(_sim().thermometer_reading_c(thermometer.id), beaker.vessel.temperature_c, "the thermometer reads the water temperature")
	_expect_success(HeatCommand.new(), &"heat", beaker.id, "", {"power": "off"}, "switch the hot plate off")
	_check(not plate.power_on, "the plate is off")
	_run_seconds(30.0)
	_check(plate.surface_temperature_c > ambient + 5.0, "the plate is still warm after switching off")


func _test_pour_moves_dissolved_substance() -> void:
	_fresh()
	print("-- pouring a solution")
	var beaker := _find("beaker_250ml")
	var flask := _find("erlenmeyer_flask_250ml")
	var water := _find("reagent_bottle_500ml", "water")
	var salt := _find("reagent_bottle_500ml", "sodium_chloride")
	_expect_success(PourCommand.new(), &"pour", water.id, beaker.id, {"amount_ml": 100.0}, "pour 100 mL of water")
	_expect_success(AddSolidCommand.new(), &"add_solid", salt.id, beaker.id, {"amount_g": 10.0}, "add 10 g of sodium chloride")
	_run_seconds(120.0)
	_expect_success(PourCommand.new(), &"pour", beaker.id, flask.id, {"amount_ml": 50.0}, "pour half of the solution into the flask")
	var in_beaker := float(beaker.vessel.dissolved.get("sodium_chloride", 0.0))
	var in_flask := float(flask.vessel.dissolved.get("sodium_chloride", 0.0))
	_near(in_beaker + in_flask, 10.0, "no sodium chloride is lost or created by pouring")
	_check(in_flask > 3.0 and in_flask < 7.0, "about half of the salt moved with the water (%.2f g)" % in_flask)


func _test_reference_data() -> void:
	print("-- reference data")
	var db := _host.database
	_check(db.elements.size() == 118, "118 elements are loaded (found %d)" % db.elements.size())
	var numbers_ok := true
	for number in range(1, 119):
		if db.get_element_by_number(number) == null:
			numbers_ok = false
	_check(numbers_ok, "atomic numbers 1 to 118 are all present")
	var iron := db.get_element("Fe")
	_check(iron != null and iron.atomic_number == 26 and iron.group == 8 and iron.block == "d", "iron: Z 26, group 8, d block")
	_check(iron != null and iron.electron_configuration == "[Ar] 3d6 4s2", "iron configuration is [Ar] 3d6 4s2 (%s)" % (iron.electron_configuration if iron != null else ""))
	var oganesson := db.get_element("Og")
	_check(oganesson != null and is_nan(oganesson.melting_c), "unknown values stay unknown (oganesson melting point is NAN)")
	_check(db.get_element("Dy") != null and is_nan(db.get_element("Dy").melting_c), "a value known to be wrong in the source is withheld (dysprosium melting point)")
	_check(db.compounds.size() >= 30, "at least 30 reference compounds are loaded (found %d)" % db.compounds.size())
	var copper_sulfate := db.get_compound("copper_sulfate_pentahydrate")
	_check(copper_sulfate != null and absf(copper_sulfate.molar_mass_g_mol - 249.68) < 0.05, "copper sulfate pentahydrate molar mass is about 249.68 g/mol")
	_check(copper_sulfate != null and db.get_chemical(copper_sulfate.simulation_chemical_id) != null, "the compound links to its playable chemical")
	for compound_id in db.compounds.keys():
		var compound: CompoundDefinition = db.compounds[compound_id]
		_check(compound.hazard_summary != "" and compound.storage != "", "%s has hazard and storage text" % compound.display_name)



func _test_gas_closed_system_and_magnesium_demo() -> void:
	_fresh()
	print("-- virtual gas, closed system and magnesium observation model")
	var beaker := _find("beaker_250ml")
	var ambient_pressure := _host.database.constant("ambient_pressure_kpa", 101.325)
	_expect_success(AddGasCommand.new(), &"add_gas", beaker.id, "",
		{"chemical_id": "carbon_dioxide", "amount_mol": 0.002}, "add an approved virtual carbon-dioxide sample")
	_check(beaker.vessel.is_closed_system, "adding virtual gas automatically closes the vessel")
	_check(absf(float(beaker.vessel.gases.get("carbon_dioxide", 0.0)) - 0.002) < 0.000001,
		"the vessel retains the gas amount in moles")
	_check(beaker.vessel.pressure_kpa(ambient_pressure) > ambient_pressure,
		"the simplified model reports pressure above ambient after retaining gas")

	var data := ObjectInspector.inspect(_sim(), beaker.id)
	_check(data["rows"].any(func(row: Dictionary) -> bool: return str(row.get("label", "")) == "Pressure (model)"),
		"the Inspector displays the closed-vessel pressure estimate")
	var gas_contents: bool = false
	for content_row in data["contents"]:
		if str(content_row.get("detail", "")) == "retained gas":
			gas_contents = true
	_check(gas_contents, "the Inspector lists the retained gas and its amount")
	var action_ids: Array = []
	for action in data["actions"]:
		action_ids.append(str(action["id"]))
	_check(action_ids.has("vent_system"), "the closed-vessel Inspector offers a return-to-open-system action")

	_check(_host.undo().is_success, "undo the gas addition")
	beaker = _find("beaker_250ml")
	_check(not beaker.vessel.is_closed_system and not beaker.vessel.has_gas(),
		"undo restores the vessel to open with no retained gas")
	_check(_host.redo().is_success, "redo the gas addition")
	beaker = _find("beaker_250ml")
	_check(beaker.vessel.is_closed_system and beaker.vessel.has_gas(),
		"redo restores the closed vessel and gas ledger")

	_expect_success(VentSystemCommand.new(), &"vent_system", beaker.id, "",
		{}, "return the virtual vessel to the open-system model")
	_check(not beaker.vessel.is_closed_system and not beaker.vessel.has_gas(),
		"opening clears retained gas and returns to ambient conditions")
	_check(_host.undo().is_success, "undo the system-opening action")
	beaker = _find("beaker_250ml")
	_check(beaker.vessel.is_closed_system and beaker.vessel.has_gas(),
		"undo restores the previously closed gas state")

	_fresh()
	beaker = _find("beaker_250ml")
	_expect_success(RunVirtualDemoCommand.new(), &"run_virtual_demo", beaker.id, "",
		{}, "run the qualitative magnesium observation model")
	_check(float(beaker.vessel.solids.get("magnesium_oxide", 0.0)) > 0.0,
		"the virtual demonstration creates a white magnesium-oxide product")
	var demo_observed := false
	for observation in beaker.vessel.observations:
		if str(observation.get("effect_id", "")) == "white_flash":
			demo_observed = true
	_check(demo_observed, "the magnesium observation records the white-light visual effect")
	_expect_failure(RunVirtualDemoCommand.new(), &"run_virtual_demo", beaker.id, "",
		{}, "the same one-time visual demo cannot be duplicated in a vessel")
	_check(_host.undo().is_success, "undo the qualitative magnesium demonstration")
	beaker = _find("beaker_250ml")
	_check(not beaker.vessel.solids.has("magnesium_oxide"), "undo removes the illustrative demo product")


func _test_guided_experiment_progress() -> void:
	_fresh()
	print("-- guided virtual experiment progress")
	var pack: Dictionary = JsonDataLoader.load_dictionary("res://data/learning/guided_experiments.json")
	var activities: Array = pack.get("experiments", [])
	var activity_ids: Array = []
	var all_approved := true
	for listed in activities:
		activity_ids.append(str(listed.get("id", "")))
		if not bool(listed.get("enabled", false)) or str(listed.get("safety_scope", "")) != "virtual_only_classroom_model":
			all_approved = false
	_check(activities.size() >= 2 and all_approved and activity_ids.has("water_and_salt_guided") \
		and activity_ids.has("sucrose_and_water_guided") and activity_ids.size() == activity_ids.duplicate().size(),
		"the guided activity pack loads only approved, virtual-only classroom activities (%s)" % str(activity_ids))
	if activities.is_empty():
		return
	var activity: Dictionary = {}
	for listed in activities:
		if str(listed.get("id", "")) == "water_and_salt_guided":
			activity = listed
	var start_index: int = _host.commands.history.size()
	var progress: Dictionary = GuidedExperimentTracker.evaluate(activity, _host.commands.history, start_index, _sim())
	_check(int(progress.get("progress", -1)) == 0, "guided tracking begins at step zero")
	var unsafe_activity: Dictionary = activity.duplicate(true)
	unsafe_activity["safety_scope"] = "real_world_procedure"
	var refused_scope: Dictionary = GuidedExperimentTracker.evaluate(unsafe_activity, _host.commands.history, start_index, _sim())
	_check(not str(refused_scope.get("error", "")).is_empty(), "guided tracker refuses activities outside the virtual-only safety scope")
	var unsafe_interaction: Dictionary = activity.duplicate(true)
	unsafe_interaction["steps"][0]["interaction_id"] = "unapproved_action"
	var refused_interaction: Dictionary = GuidedExperimentTracker.evaluate(unsafe_interaction, _host.commands.history, start_index, _sim())
	_check(not str(refused_interaction.get("error", "")).is_empty(), "guided tracker refuses unapproved interaction identifiers")

	var beaker := _find("beaker_250ml")
	var water_bottle := _find("reagent_bottle_500ml", "water")
	var salt_bottle := _find("reagent_bottle_500ml", "sodium_chloride")
	_expect_success(PourCommand.new(), &"pour", water_bottle.id, beaker.id,
		{"amount_ml": 50.0}, "perform the guided virtual water transfer")
	progress = GuidedExperimentTracker.evaluate(activity, _host.commands.history, start_index, _sim())
	_check(int(progress.get("progress", -1)) == 1, "the accepted water transfer completes guided step one")

	_expect_success(AddSolidCommand.new(), &"add_solid", salt_bottle.id, beaker.id,
		{"amount_g": 5.0}, "perform the guided virtual salt addition")
	progress = GuidedExperimentTracker.evaluate(activity, _host.commands.history, start_index, _sim())
	_check(int(progress.get("progress", -1)) == 2, "the salt addition to the same beaker completes step two")

	_expect_success(MixCommand.new(), &"mix", beaker.id, "", {},
		"perform the guided virtual mixing action")
	progress = GuidedExperimentTracker.evaluate(activity, _host.commands.history, start_index, _sim())
	_check(int(progress.get("progress", -1)) == 3, "the accepted mixing action completes step three")

	_run_seconds(30.0)
	progress = GuidedExperimentTracker.evaluate(activity, _host.commands.history, start_index, _sim())
	_check(bool(progress.get("complete", false)) and int(progress.get("progress", -1)) == 4,
		"the final observation condition completes after the model dissolves enough salt")


func _test_reaction_registry_and_matcher() -> void:
	_fresh()
	print("-- Reaction Engine V3 registry, matcher and result model")
	var registry: ReactionRegistryV3 = _host.database.reaction_registry
	_check(registry != null, "the content database loads the V3 reaction registry")
	if registry == null:
		return
	_check(registry.is_enabled("dissolve_sodium_chloride"), "the reviewed sodium-chloride dissolution handler is allowlisted")
	_check(registry.is_enabled("neutralisation_strong_acid_strong_base"), "the existing neutralisation handler is allowlisted")
	_check(registry.is_enabled("boil_water") and registry.get_handler_id("boil_water") == "boiling_observation_v1",
		"boiling is enabled only through its reviewed observation handler")
	_check(not registry.is_enabled("magnesium_combustion_virtual_demo"), "the magnesium visual demo cannot be enabled as a generic reaction")

	var matcher := ReactionMatcher.new(_host.database, registry)
	var beaker := _find("beaker_250ml")
	var water_bottle := _find("reagent_bottle_500ml", "water")
	var salt_bottle := _find("reagent_bottle_500ml", "sodium_chloride")
	_expect_success(PourCommand.new(), &"pour", water_bottle.id, beaker.id,
		{"amount_ml": 50.0}, "prepare the matcher with virtual water")
	_expect_success(AddSolidCommand.new(), &"add_solid", salt_bottle.id, beaker.id,
		{"amount_g": 5.0}, "prepare the matcher with virtual table salt")
	var before_match: Dictionary = _sim().capture_snapshot()
	var matched: ReactionResult = matcher.match_reaction("dissolve_sodium_chloride", beaker.vessel)
	_check(matched.status == ReactionResult.Status.MATCHED, "matcher recognises water and solid sodium chloride in the same vessel")
	_check(matched.matched_reactants.size() == 2 and matched.missing_reactants.is_empty(),
		"matched result records both required participants")
	_check(str(matched.matched_reactants[0].get("required_unit", "")) == "mL",
		"liquid requirements report millilitres")
	_check(str(matched.matched_reactants[1].get("required_unit", "")) == "g",
		"solid requirements report grams")

	var salt_definition: ReactionDefinition = _host.database.reactions.get("dissolve_sodium_chloride") as ReactionDefinition
	var original_reactants: Array = salt_definition.reactants.duplicate(true)
	var wrong_unit_reactants: Array = original_reactants.duplicate(true)
	var wrong_unit_participant: Dictionary = wrong_unit_reactants[0]
	wrong_unit_participant["minimum_amount_unit"] = "g"
	wrong_unit_reactants[0] = wrong_unit_participant
	salt_definition.reactants = wrong_unit_reactants
	var wrong_unit_result: ReactionResult = matcher.match_reaction("dissolve_sodium_chloride", beaker.vessel)
	_check(wrong_unit_result.status == ReactionResult.Status.INVALID,
		"matcher rejects a threshold unit that conflicts with its participant phase")
	salt_definition.reactants = original_reactants
	_check(_sim().capture_snapshot() == before_match, "matching is read-only and does not mutate vessel state")
	_check(matched.consumed.is_empty() and matched.produced.is_empty(),
		"the readiness result does not pretend to consume reactants or create products")
	var result_snapshot: Dictionary = matched.to_dictionary()
	(result_snapshot["matched_reactants"] as Array).clear()
	_check(matched.matched_reactants.size() == 2, "serialized result collections are independent copies")

	_fresh()
	beaker = _find("beaker_250ml")
	water_bottle = _find("reagent_bottle_500ml", "water")
	_expect_success(PourCommand.new(), &"pour", water_bottle.id, beaker.id,
		{"amount_ml": 50.0}, "prepare a vessel with water only")
	var missing: ReactionResult = matcher.match_reaction("dissolve_sodium_chloride", beaker.vessel)
	_check(missing.status == ReactionResult.Status.NOT_MATCHED and missing.missing_reactants.size() == 1,
		"matcher reports the missing solid when the solvent is present (status %d, missing %s, errors %s)" % [
			missing.status, str(missing.missing_reactants), str(missing.errors)])

	_fresh()
	var flask := _find("erlenmeyer_flask_250ml")
	var acid := _find("reagent_bottle_500ml", "hydrochloric_acid_0_1m")
	var base := _find("reagent_bottle_500ml", "sodium_hydroxide_0_1m")
	_expect_success(PourCommand.new(), &"pour", acid.id, flask.id,
		{"amount_ml": 50.0}, "prepare the dilute acid participant in the virtual model")
	_expect_success(PourCommand.new(), &"pour", base.id, flask.id,
		{"amount_ml": 50.0}, "prepare the dilute base participant in the virtual model")
	var neutralisation: ReactionResult = matcher.match_reaction("neutralisation_strong_acid_strong_base", flask.vessel)
	_check(neutralisation.status == ReactionResult.Status.MATCHED,
		"matcher recognises the registered acid/base participant pair")

	var demo: ReactionResult = matcher.match_reaction("magnesium_combustion_virtual_demo", flask.vessel)
	_check(demo.status == ReactionResult.Status.REJECTED,
		"matcher refuses a disabled, observation-only visual demonstration")
	var unknown: ReactionResult = matcher.match_reaction("not_a_real_reaction", flask.vessel)
	_check(unknown.status == ReactionResult.Status.REJECTED,
		"matcher refuses unknown reaction identifiers")


func _test_save_load_session() -> void:
	_fresh()
	print("-- session save and load")
	var beaker := _find("beaker_250ml")
	var water_bottle := _find("reagent_bottle_500ml", "water")
	_expect_success(PourCommand.new(), &"pour", water_bottle.id, beaker.id,
		{"amount_ml": 50.0}, "prepare a session with 50 mL of water")
	_expect_success(AddGasCommand.new(), &"add_gas", beaker.id, "",
		{"chemical_id": "carbon_dioxide", "amount_mol": 0.001}, "seal the session with a retained virtual gas")
	var expected_state: Dictionary = _sim().capture_snapshot()
	var expected_history_size := _host.commands.history.size()
	var report_text := LabReport.build_markdown(_sim(), _host.commands)
	_check(report_text.contains("# Chemistry Lab Report") and report_text.contains("## Objects"),
		"Markdown report includes the current laboratory snapshot")
	_check(report_text.contains("## Actions") and report_text.contains("closed system"),
		"Markdown report includes the action log and closed-vessel state")
	var save_result := LabSessionStore.save_to_path(_sim(), _host.commands, SESSION_TEST_PATH)
	_check(bool(save_result.get("ok", false)), "session save succeeds: %s" % str(save_result.get("message", "")))

	_check(_host.undo().is_success, "change the session state before reloading")
	beaker = _find("beaker_250ml")
	_check(not beaker.vessel.has_gas() and _sim().capture_snapshot() != expected_state,
		"undoing the gas addition changes the session away from the saved state")

	var load_result := LabSessionStore.load_from_path(_sim(), _host.commands, _host.database, SESSION_TEST_PATH)
	_check(bool(load_result.get("ok", false)), "session load succeeds: %s" % str(load_result.get("message", "")))
	beaker = _find("beaker_250ml")
	_near(beaker.vessel.liquid_volume_ml(), 50.0, "loading restores vessel contents")
	_check(beaker.vessel.is_closed_system and beaker.vessel.has_gas(),
		"loading restores the closed-system state and retained gas ledger")
	_check(beaker.vessel.pressure_kpa() > _host.database.constant("ambient_pressure_kpa", 101.325),
		"loading restores the calculated virtual pressure")
	var restored_state: Dictionary = _sim().capture_snapshot()
	# Godot's JSON writer emits at most 16-17 significant digits, so a double may
	# come back one ulp (~1e-16 relative) away. Compare with a 1e-12 tolerance.
	var snapshot_difference := _first_difference(expected_state, restored_state, "state")
	_check(snapshot_difference == "same", "loading restores the complete simulation snapshot (%s)" % snapshot_difference)
	_check(_host.commands.history.size() == expected_history_size, "loading restores the experiment action log")
	_check(not _host.commands.can_undo() and not _host.commands.can_redo(),
		"loaded history is reportable without stale undo snapshots")

	var invalid_file := FileAccess.open(INVALID_SESSION_TEST_PATH, FileAccess.WRITE)
	invalid_file.store_string("{\"not_a_session\":true}")
	invalid_file.close()
	var before_invalid_load: Dictionary = _sim().capture_snapshot()
	var invalid_result := LabSessionStore.load_from_path(_sim(), _host.commands, _host.database, INVALID_SESSION_TEST_PATH)
	_check(not bool(invalid_result.get("ok", false)), "an invalid session is refused")
	_check(_sim().capture_snapshot() == before_invalid_load, "an invalid session cannot replace the live laboratory")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SESSION_TEST_PATH))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(INVALID_SESSION_TEST_PATH))


## Views and the interaction controller reconcile themselves on `state_restored`, and object ids are
## reused after a replacement; these checks pin down that contract and the loader's cycle refusal.
func _test_state_replacement_contract() -> void:
	_fresh()
	print("-- state replacement contract")
	var emitted := [0]
	var counter := func() -> void: emitted[0] += 1
	_sim().state_restored.connect(counter)
	var snapshot: Dictionary = _sim().capture_snapshot()
	var spawned := _sim().spawn_object("beaker_250ml", Vector2(900.0, 500.0))
	_check(spawned != null, "a beaker can be spawned for the id-reuse check")
	var spawned_id := spawned.id
	_sim().restore_snapshot(snapshot)
	_check(emitted[0] == 1, "restore_snapshot emits state_restored exactly once (%d)" % emitted[0])
	_check(_sim().state.get_object(spawned_id) == null, "restoring removes the object spawned after the snapshot")
	var reused := _sim().spawn_object("thermometer_general", Vector2(900.0, 500.0))
	_check(reused.id == spawned_id and reused.equipment_id == "thermometer_general",
		"after a restore the same id is reused by different equipment (%s)" % reused.id)
	_host.reset()
	_check(emitted[0] == 2, "reset emits state_restored (%d)" % emitted[0])
	_sim().state_restored.disconnect(counter)

	var plate_a := _sim().spawn_object("hot_plate_basic", Vector2(300.0, 600.0))
	var plate_b := _sim().spawn_object("hot_plate_basic", Vector2(700.0, 600.0))
	var circular: Dictionary = _sim().capture_snapshot()
	circular["objects"][plate_a.id]["supported_by"] = plate_b.id
	circular["objects"][plate_b.id]["supported_by"] = plate_a.id
	var message := LabSessionStore._validate_snapshot(circular, _host.database)
	_check(message.contains("circular"), "a circular support chain in a session file is refused (%s)" % message)
	_fresh()


# ---------------------------------------------------------------- helpers

## Names the first path at which two nested values differ, for readable failures.
func _first_difference(expected: Variant, actual: Variant, path: String) -> String:
	if typeof(expected) == TYPE_DICTIONARY and typeof(actual) == TYPE_DICTIONARY:
		for key in (expected as Dictionary).keys():
			if not (actual as Dictionary).has(key):
				return "%s.%s missing" % [path, str(key)]
			var nested := _first_difference(expected[key], actual[key], "%s.%s" % [path, str(key)])
			if nested != "same":
				return nested
		for key in (actual as Dictionary).keys():
			if not (expected as Dictionary).has(key):
				return "%s.%s unexpected" % [path, str(key)]
		return "same"
	if typeof(expected) == TYPE_ARRAY and typeof(actual) == TYPE_ARRAY:
		if (expected as Array).size() != (actual as Array).size():
			return "%s size %d vs %d" % [path, (expected as Array).size(), (actual as Array).size()]
		for index in (expected as Array).size():
			var nested := _first_difference(expected[index], actual[index], "%s[%d]" % [path, index])
			if nested != "same":
				return nested
		return "same"
	if typeof(expected) == TYPE_FLOAT and typeof(actual) == TYPE_FLOAT:
		var scale := maxf(absf(expected), absf(actual))
		if absf(expected - actual) <= 1e-12 * maxf(scale, 1e-12):
			return "same"
		return "%s: %s vs %s" % [path, String.num(expected, 17), String.num(actual, 17)]
	if typeof(expected) != typeof(actual) or expected != actual:
		return "%s: %s (%s) vs %s (%s)" % [path, str(expected), type_string(typeof(expected)), str(actual), type_string(typeof(actual))]
	return "same"


func _test_generic_stoichiometry() -> void:
	_fresh()
	print("-- generic executor stoichiometry is done in moles")
	var database: ContentDatabase = _host.database
	var engine := ReactionEngineAdvanced.new(database)
	# 20 mL of 0.1 mol/L HCl is 0.002 mol; 1 g NaHCO3 is 0.0119 mol, so the acid limits.
	var vessel := VesselState.new()
	vessel.capacity_ml = 250.0
	vessel.add_liquid("hydrochloric_acid_0_1m", 20.0)
	vessel.add_solid("sodium_bicarbonate", 1.0)
	# The student has stoppered the vessel: gas evolved by the reaction stays in (an open vessel lets it
	# escape, see the open-vessel check below).
	vessel.seal_system()
	var result: ReactionResult = engine.execute_registered_reaction("acid_carbonate_hydrochloric_sodium_bicarbonate", vessel)
	_check(result.status == ReactionResult.Status.EXECUTED, "acid + bicarbonate executes (status %d, %s)" % [result.status, str(result.errors)])
	_near(float(vessel.gases.get("carbon_dioxide", 0.0)), 0.002, "0.002 mol of acid releases 0.002 mol of CO2")
	_near(float(vessel.solids.get("sodium_bicarbonate", 0.0)), 1.0 - 0.002 * 84.006, "bicarbonate is consumed by moles, not by the raw mL number")
	_check(not vessel.liquids.has("hydrochloric_acid_0_1m") or float(vessel.liquids["hydrochloric_acid_0_1m"]) < 1e-6, "the limiting acid is used up")
	_check(vessel.is_closed_system, "the evolved gas is retained in a sealed vessel")
	var open_vessel := VesselState.new()
	open_vessel.capacity_ml = 250.0
	open_vessel.add_liquid("hydrochloric_acid_0_1m", 20.0)
	open_vessel.add_solid("sodium_bicarbonate", 1.0)
	var open_result: ReactionResult = engine.execute_registered_reaction("acid_carbonate_hydrochloric_sodium_bicarbonate", open_vessel)
	_check(open_result.status == ReactionResult.Status.EXECUTED and not open_vessel.gases.has("carbon_dioxide") and not open_vessel.is_closed_system,
		"in an open vessel the carbon dioxide escapes into the room and the vessel is not sealed")
	_near(float((open_result.produced.get("gas", {}) as Dictionary).get("carbon_dioxide", 0.0)), 0.002, "the escaped carbon dioxide is still recorded in the ledger")
	# Zinc: Zn + 2 HCl -> ZnCl2 + H2. 50 mL of 0.1 M acid is 0.005 mol HCl -> 0.0025 mol H2.
	var zinc_vessel := VesselState.new()
	zinc_vessel.capacity_ml = 250.0
	zinc_vessel.add_liquid("hydrochloric_acid_0_1m", 50.0)
	zinc_vessel.add_solid("zinc", 1.0)
	var zinc_result: ReactionResult = engine.execute_registered_reaction("gas_evolution_zinc_hydrochloric_acid", zinc_vessel)
	_check(zinc_result.status == ReactionResult.Status.EXECUTED, "zinc + acid executes (status %d, %s)" % [zinc_result.status, str(zinc_result.errors)])
	_near(float(zinc_vessel.gases.get("hydrogen_gas", 0.0)), 0.0025, "the 2:1 acid-to-zinc coefficient gives 0.0025 mol of hydrogen")
	_near(float(zinc_vessel.solids.get("zinc", 0.0)), 1.0 - 0.0025 * 65.38, "zinc is consumed by moles")
	# A participant without a molar mass must make the reaction fail closed rather than guess.
	var broken := VesselState.new()
	broken.capacity_ml = 250.0
	broken.add_liquid("hydrochloric_acid_0_1m", 20.0)
	broken.add_solid("sodium_bicarbonate", 1.0)
	var chemical: ChemicalDefinition = database.get_chemical("sodium_bicarbonate")
	var kept_mass: float = chemical.molar_mass_g_mol
	chemical.molar_mass_g_mol = NAN
	var compound := database.get_compound("sodium_bicarbonate")
	var kept_compound_mass := NAN
	if compound != null:
		kept_compound_mass = compound.molar_mass_g_mol
		compound.molar_mass_g_mol = NAN
	var refused: ReactionResult = engine.execute_registered_reaction("acid_carbonate_hydrochloric_sodium_bicarbonate", broken)
	_check(refused.status != ReactionResult.Status.EXECUTED and is_equal_approx(float(broken.solids.get("sodium_bicarbonate", 0.0)), 1.0),
		"a participant with no molar mass is not executed and nothing is consumed")
	chemical.molar_mass_g_mol = kept_mass
	if compound != null:
		compound.molar_mass_g_mol = kept_compound_mass
	engine = null


func _test_every_registered_reaction() -> void:
	_fresh()
	print("-- every registered reaction: integrity and execution")
	var database: ContentDatabase = _host.database
	var registry: ReactionRegistryV3 = database.reaction_registry
	var engine := ReactionEngineAdvanced.new(database)
	var ids: Array = database.reactions.keys()
	ids.sort()
	var executed := 0
	var not_ready: Array = []
	for reaction_id in ids:
		var reaction: ReactionDefinition = database.reactions[reaction_id]
		var problems: Array = []
		if not registry.has_reaction(reaction_id):
			problems.append("not registered")
		for participant in (reaction.reactants + reaction.products) if reaction.type != "visual_demo" else []:
			if typeof(participant) != TYPE_DICTIONARY:
				problems.append("non-object participant %s" % str(participant))
				continue
			var chemical_id := str(participant.get("chemical_id", ""))
			if database.get_chemical(chemical_id) == null:
				problems.append("unknown chemical '%s'" % chemical_id)
		var enabled := registry.is_enabled(reaction_id)
		if not enabled and str(registry.get_entry(reaction_id).get("disabled_reason", "")).is_empty():
			problems.append("disabled without a disabled_reason")
		for condition in reaction.conditions:
			if typeof(condition) != TYPE_DICTIONARY:
				# Plain-text tags are only legitimate on the observation-only visual demo.
				if reaction.type != "visual_demo" or enabled:
					problems.append("non-object condition %s" % str(condition))
			elif enabled and not ["temperature", "pressure", "ph", "closed_system", "catalyst"].has(str(condition.get("type", ""))):
				problems.append("unsupported condition %s on an enabled reaction" % str(condition))
		_check(problems.is_empty(), "reaction '%s' is consistent (%s)" % [reaction_id, ", ".join(problems)])
		if not registry.is_enabled(reaction_id):
			continue

		var vessel := VesselState.new()
		vessel.capacity_ml = 1000.0
		for participant in reaction.reactants:
			var chemical_id := str(participant.get("chemical_id", ""))
			match str(participant.get("phase", "")):
				"liquid":
					vessel.add_liquid(chemical_id, 20.0)
				"solid":
					vessel.add_solid(chemical_id, 0.2)
				"dissolved":
					vessel.dissolved[chemical_id] = 0.2
				"gas":
					vessel.add_gas(chemical_id, 0.001)
		if reaction.type == "dissolution":
			# A solid can only dissolve in a solvent; the older definitions do not list water as a reactant.
			vessel.add_liquid("water", 20.0)
		if reaction.type == "boiling":
			vessel.add_liquid(reaction.substance, 20.0)
			vessel.temperature_c = float(database.get_chemical(reaction.substance).boiling_point_c) + 1.0
		for condition in reaction.conditions:
			if typeof(condition) != TYPE_DICTIONARY:
				continue
			match str(condition.get("type", "")):
				"temperature":
					var low := float(condition.get("min", condition.get("value", 22.0) if not condition.has("max") else -50.0))
					var high := float(condition.get("max", condition.get("value", 22.0) if not condition.has("min") else low + 100.0))
					vessel.temperature_c = (low + high) * 0.5 if condition.has("min") and condition.has("max") else (low + 1.0 if condition.has("min") else (high - 1.0 if condition.has("max") else low))
				"catalyst":
					vessel.add_solid(str(condition.get("chemical_id", "")), 1.0)
				"closed_system":
					vessel.seal_system()
		var before_total := vessel.liquid_volume_ml()
		var result: ReactionResult
		if reaction.type == "electrolysis":
			# Electrolysis has no ambient step: it runs only while a powered cell passes current (Faraday's law).
			result = ReactionResult.new()
			engine.execute_electrolysis(vessel, 0.5, 1.0)
			result.status = ReactionResult.Status.EXECUTED if vessel.active_effects.has(reaction_id) else ReactionResult.Status.NOT_MATCHED
			result.message = "electrolysis did not run with its own electrolyte present"
		else:
			result = engine.execute_registered_reaction(reaction_id, vessel)
		var sane := result.errors.is_empty() and result.status != ReactionResult.Status.INVALID \
			and result.status != ReactionResult.Status.REJECTED
		for bucket in [vessel.liquids, vessel.solids, vessel.dissolved, vessel.gases]:
			for key in (bucket as Dictionary).keys():
				var amount := float(bucket[key])
				if not is_finite(amount) or amount < -1e-9:
					sane = false
		if vessel.liquid_volume_ml() > vessel.capacity_ml + 1e-6 or not is_finite(vessel.temperature_c):
			sane = false
		_check(sane, "enabled reaction '%s' executes sanely (status %d, errors %s, volume %.2f->%.2f mL)" % [
			reaction_id, result.status, str(result.errors), before_total, vessel.liquid_volume_ml()])
		if result.status == ReactionResult.Status.EXECUTED:
			executed += 1
		else:
			not_ready.append("%s(%d: %s)" % [reaction_id, result.status, result.message])
	_check(not_ready.is_empty() and executed == registry.enabled_reaction_ids().size(),
		"all %d enabled reactions execute end-to-end on a vessel built from their own reactants (not executed: %s)" % [
			registry.enabled_reaction_ids().size(), str(not_ready)])
	engine = null


func _test_simulation_clock() -> void:
	print("-- simulation clock and speed control")
	var clock := SimulationClock.new()
	clock.configure(0.1, 8)
	_check(is_equal_approx(clock.speed, 1.0), "default speed is 1x")
	_check(clock.advance(0.35) == 3, "1x: 0.35 s of real time gives 3 whole 0.1 s steps")
	clock.set_speed(0.5)
	var half_steps := 0
	for _frame in range(10):
		half_steps += clock.advance(0.1)
	_check(half_steps == 5 or half_steps == 4, "0.5x: one real second runs about half the steps (%d)" % half_steps)
	clock.set_speed(8.0)
	_check(clock.advance(0.1) == 8, "8x: 0.1 s of real time gives 8 steps")
	clock.set_speed(-3.0)
	_check(is_equal_approx(clock.speed, 8.0), "a negative speed is ignored")
	clock.set_speed(NAN)
	_check(is_equal_approx(clock.speed, 8.0), "a NaN speed is ignored")
	clock.set_speed(1000.0)
	_check(is_equal_approx(clock.speed, SimulationClock.MAX_SPEED), "speed is clamped to the maximum")
	var presets: Array = _host.database.constants.get("speeds", [])
	_check(presets.size() >= 4 and float(presets.min()) < 1.0, "presets include a slow-motion speed")
	clock.set_speed(1.0)
	_check(is_equal_approx(clock.step_speed(1, presets), 2.0), "step up from 1x goes to 2x")
	_check(is_equal_approx(clock.step_speed(-1, presets), 1.0), "step down from 2x goes to 1x")
	clock.step_speed(-1, presets)
	_check(clock.speed < 1.0, "step down from 1x reaches slow motion")
	for _i in range(20):
		clock.step_speed(-1, presets)
	_check(is_equal_approx(clock.speed, float(presets.min())), "stepping down stops at the slowest preset")
	for _i in range(20):
		clock.step_speed(1, presets)
	_check(is_equal_approx(clock.speed, float(presets.max())), "stepping up stops at the fastest preset")
	clock.paused = true
	_check(clock.advance(1.0) == 0, "a paused clock runs no steps")


func _sim() -> LabSimulation:
	return _host.simulation


func _fresh() -> void:
	_host.reset()


func _find(equipment_id: String, content_id: String = "") -> LabObject:
	for object_id in _sim().state.objects.keys():
		var item: LabObject = _sim().state.objects[object_id]
		if item.equipment_id != equipment_id:
			continue
		if content_id == "":
			return item
		if item.vessel != null and (item.vessel.liquids.has(content_id) or item.vessel.solids.has(content_id) or item.vessel.gases.has(content_id)):
			return item
	return null


func _run_seconds(seconds: float) -> void:
	var steps := int(round(seconds / STEP_S))
	for _step in range(steps):
		_sim().step(STEP_S)


func _submit(command: LabCommand, interaction: StringName, source: String, target: String, payload: Dictionary) -> InteractionResult:
	var context := InteractionContext.create(interaction, source, target, {"device": "test"}, payload, _sim().state.time_s)
	return _host.submit(command.with_context(context))


func _expect_success(command: LabCommand, interaction: StringName, source: String, target: String, payload: Dictionary, label: String) -> void:
	var result := _submit(command, interaction, source, target, payload)
	_check(result.is_success, "%s%s" % [label, "" if result.is_success else " -> refused: %s" % result.message])


func _expect_failure(command: LabCommand, interaction: StringName, source: String, target: String, payload: Dictionary, label: String) -> void:
	var result := _submit(command, interaction, source, target, payload)
	_check(not result.is_success and result.message != "", "refused with a reason: %s (%s)" % [label, result.message])


func _near(actual: float, expected: float, label: String) -> void:
	_check(absf(actual - expected) <= maxf(TOLERANCE_ML, absf(expected) * 0.001), "%s (%.3f, expected %.3f)" % [label, actual, expected])


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if condition:
		print("  PASS  %s" % label)
	else:
		_failures += 1
		print("  FAIL  %s" % label)
