extends Node
## Headless tests for indicators and the burette: pH-dependent indicator colour and log notes, and a full
## NaOH-into-HCl titration whose end-point is reported where the chemistry says it should be.
## Run: godot --headless --path . res://tests/run_titration_tests.tscn

var _db: ContentDatabase
var _checks := 0
var _failures := 0


func _ready() -> void:
	_db = ContentDatabase.new()
	_db.load_all()
	_check(_db.errors.is_empty(), "content loads without errors: %s" % str(_db.errors.slice(0, 5)))
	_test_indicator_data()
	_test_indicator_colours()
	_test_burette_equipment()
	_test_titration()
	_test_indicator_state_survives_save()
	print("%d check(s), %d failure(s)" % [_checks, _failures])
	get_tree().quit(1 if _failures > 0 else 0)


func _test_indicator_data() -> void:
	print("-- indicator data")
	var expected := {"phenolphthalein_indicator": [8.2, 10.0], "methyl_orange_indicator": [3.2, 4.4], "bromothymol_blue_indicator": [6.0, 7.6]}
	for id in expected.keys():
		var chemical := _db.get_chemical(id)
		_check(chemical != null and chemical.is_indicator(), "%s is an indicator" % id)
		if chemical == null:
			continue
		_check(is_equal_approx(float(chemical.indicator["low"]), expected[id][0]) and is_equal_approx(float(chemical.indicator["high"]), expected[id][1]), "%s has its sourced transition range" % id)
		_check(chemical.is_library_reagent(), "%s is offered in the Library" % id)
	_check(not _db.get_chemical("hydrochloric_acid_0_1m").is_indicator(), "ordinary chemicals are not indicators")


func _vessel(liquids: Dictionary) -> VesselState:
	var vessel := VesselState.new()
	vessel.capacity_ml = 250.0
	for id in liquids.keys():
		vessel.add_liquid(id, float(liquids[id]))
	return vessel


func _test_indicator_colours() -> void:
	print("-- indicator colours follow the pH")
	var acid := _vessel({"hydrochloric_acid_0_1m": 20.0, "phenolphthalein_indicator": 0.3})
	var base := _vessel({"sodium_hydroxide_0_1m": 20.0, "phenolphthalein_indicator": 0.3})
	var plain_acid := SolutionAppearance.liquid_color(_vessel({"hydrochloric_acid_0_1m": 20.0}), _db)
	var acid_colour := SolutionAppearance.liquid_color(acid, _db)
	var base_colour := SolutionAppearance.liquid_color(base, _db)
	_check(absf(acid_colour.r - plain_acid.r) + absf(acid_colour.g - plain_acid.g) + absf(acid_colour.b - plain_acid.b) < 0.05, "phenolphthalein is colourless in acid")
	_check(base_colour.r > base_colour.g + 0.15, "phenolphthalein turns pink in base (r %.2f, g %.2f)" % [base_colour.r, base_colour.g])
	var mo_acid := SolutionAppearance.liquid_color(_vessel({"hydrochloric_acid_0_1m": 20.0, "methyl_orange_indicator": 0.3}), _db)
	var mo_base := SolutionAppearance.liquid_color(_vessel({"sodium_hydroxide_0_1m": 20.0, "methyl_orange_indicator": 0.3}), _db)
	_check(mo_acid.r > mo_acid.g + 0.15 and mo_acid.g < mo_base.g, "methyl orange is red in acid and yellower in base")
	var btb_acid := SolutionAppearance.liquid_color(_vessel({"hydrochloric_acid_0_1m": 20.0, "bromothymol_blue_indicator": 0.3}), _db)
	var btb_base := SolutionAppearance.liquid_color(_vessel({"sodium_hydroxide_0_1m": 20.0, "bromothymol_blue_indicator": 0.3}), _db)
	_check(btb_acid.r > btb_acid.b and btb_base.b > btb_base.r, "bromothymol blue is yellow in acid and blue in base")
	var neutral := SolutionAppearance.liquid_color(_vessel({"water": 20.0, "bromothymol_blue_indicator": 0.3}), _db)
	_check(neutral.g > neutral.r and neutral.g > neutral.b - 0.05 or neutral.b > 0.3, "bromothymol blue in neutral water is in between or greenish-blue")
	var few_drops := SolutionAppearance.liquid_color(_vessel({"sodium_hydroxide_0_1m": 20.0, "phenolphthalein_indicator": 0.05}), _db)
	_check(few_drops.r - few_drops.g < base_colour.r - base_colour.g, "less indicator gives a paler colour")
	_check(not SolutionAppearance.indicator_colour(_db.get_chemical("hydrochloric_acid_0_1m"), 7.0).a > 0.0, "a non-indicator has no indicator colour")


func _test_burette_equipment() -> void:
	print("-- burette")
	var burette := _db.get_equipment("burette_50ml")
	_check(burette != null, "burette_50ml is defined")
	if burette == null:
		return
	_check(burette.supports("pour") and burette.is_vessel(), "the burette can hold and pour liquid")
	_check(is_equal_approx(burette.capacity_ml, 50.0), "the burette holds 50 mL")
	_check(burette.default_pour_ml > 0.0 and burette.default_pour_ml <= 1.0, "the burette delivers a fine default amount (%.2f mL)" % burette.default_pour_ml)
	_check(burette.has_scale_from_top(), "the burette scale is numbered from 0 at the top")
	var beaker := _db.get_equipment("beaker_250ml")
	_check(beaker != null and not beaker.has_scale_from_top(), "an ordinary beaker is numbered from the bottom")
	var sim := LabSimulation.new(_db)
	var item := sim.spawn_object("burette_50ml", Vector2(0.0, 0.0), {"liquids": {"sodium_hydroxide_0_1m": 30.0}})
	var reading := ""
	for row in ObjectInspector.inspect(sim, item.id)["rows"]:
		if str(row["label"]) == "Burette reading":
			reading = str(row["value"])
	_check(reading.begins_with("20.00 mL"), "30 mL in a 50 mL burette reads 20.00 mL (got '%s')" % reading)
	var after: float = 30.0 - 12.4
	item.vessel.take_liquid_fraction(12.4 / 30.0)
	for row in ObjectInspector.inspect(sim, item.id)["rows"]:
		if str(row["label"]) == "Burette reading":
			reading = str(row["value"])
	_check(reading.begins_with("32.40 mL"), "after delivering 12.4 mL the reading is 32.40 mL (titre = 32.40 - 20.00; got '%s', %.1f mL left)" % [reading, after])


## Moves volume from the burette to the flask the way PourCommand does, then lets the engine run.
func _titrate(sim: LabSimulation, flask: VesselState, burette: VesselState, portion_ml: float, log: Array) -> void:
	var fraction := portion_ml / burette.liquid_volume_ml()
	var removed := burette.take_liquid_fraction(fraction)
	for id in removed.keys():
		flask.add_liquid(str(id), float(removed[id]))
	for step in range(60):
		for event in sim.engine.step_vessel(flask, 0.5, 30.0):
			log.append(event)


func _test_titration() -> void:
	print("-- titration: 0.1 M NaOH into 25 mL 0.1 M HCl with phenolphthalein")
	var sim := LabSimulation.new(_db)
	var flask := _vessel({"hydrochloric_acid_0_1m": 25.0, "phenolphthalein_indicator": 0.3})
	var burette := _vessel({"sodium_hydroxide_0_1m": 50.0})
	var log: Array = []
	for event in sim.engine.step_vessel(flask, 0.5, 30.0):
		log.append(event)
	_check(_has_text(log, "Phenolphthalein is colourless"), "the indicator announces its colour in acid")
	var added := 0.0
	while added < 24.45:
		_titrate(sim, flask, burette, 0.5, log)
		added += 0.5
	_check(not _has_text(log, "Phenolphthalein is pink"), "no colour change before the end-point (%.1f mL added)" % added)
	var before_ph := AcidBase.compute_ph(flask, _db)
	_check(before_ph < 6.0, "the flask is still acidic just before the end-point (pH %.2f)" % before_ph)
	while added < 25.25:
		_titrate(sim, flask, burette, 0.1, log)
		added += 0.1
	_check(_has_text(log, "Phenolphthalein is pink"), "the indicator turns pink just past 25 mL (%.1f mL added)" % added)
	_check(_has_text(log, "end-point"), "the log explains the end-point")
	var after_ph := AcidBase.compute_ph(flask, _db)
	_check(after_ph > 8.2, "the flask is basic after the end-point (pH %.2f)" % after_ph)
	# Solvent water must survive the reaction: 25.3 mL of base into 25.3 mL of acid + indicator keeps ~50.6 mL.
	var expected_volume := 25.0 + 0.3 + added
	_check(absf(flask.liquid_volume_ml() - expected_volume) < 0.5, "the flask keeps its volume through the titration (%.2f mL, expected %.2f)" % [flask.liquid_volume_ml(), expected_volume])
	var excess_mol := (added - 25.0) / 1000.0 * 0.1
	var expected_ph := 14.0 + log(excess_mol / (flask.liquid_volume_ml() / 1000.0)) / log(10.0)
	_check(absf(after_ph - expected_ph) < 0.2, "the pH matches the excess hydroxide in the real volume (%.2f, expected %.2f)" % [after_ph, expected_ph])
	_check(float(burette.liquid_volume_ml()) < 25.0 and float(burette.liquid_volume_ml()) > 24.0, "the burette volume reads about 24.7 mL (%.2f)" % burette.liquid_volume_ml())


func _test_indicator_state_survives_save() -> void:
	print("-- indicator announcements are not repeated after save/load or undo")
	var sim := LabSimulation.new(_db)
	var flask := _vessel({"sodium_hydroxide_0_1m": 25.0, "phenolphthalein_indicator": 0.3})
	var first: Array = sim.engine.step_vessel(flask, 0.5, 30.0)
	_check(_has_text(first, "Phenolphthalein is pink"), "the first step announces the colour")
	var restored := VesselState.from_dictionary(flask.to_dictionary())
	var again: Array = sim.engine.step_vessel(restored, 0.5, 30.0)
	_check(not _has_text(again, "Phenolphthalein is pink"), "a restored vessel does not announce it again")
	var no_water := _vessel({"phenolphthalein_indicator": 0.3})
	_check(sim.engine.step_vessel(no_water, 0.5, 30.0).is_empty() and SolutionAppearance.liquid_color(no_water, _db).a <= 0.5, "an indicator alone (no water, pH undefined) claims no colour")


func _has_text(events: Array, fragment: String) -> bool:
	for event in events:
		if str(event.get("text", "")).contains(fragment) or str(event.get("explanation", "")).contains(fragment):
			return true
	return false


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("  PASS  ", message)
		return
	_failures += 1
	print("  FAIL  ", message)
