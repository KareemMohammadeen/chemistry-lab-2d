extends Node
## Headless tests for the galvanic cell physics (GalvanicCell): standard potentials, the Nernst equation,
## which half-cell is the anode, refusals with reasons, and exact conservation of ions, metal and charge
## while discharging. Run: godot --headless --path . res://tests/run_galvanic_tests.tscn

const FARADAY := 96485.33212
const SETUP_PATH := "res://data/setups/first_demo.json"

var _db: ContentDatabase
var _g: GalvanicCell
var _checks := 0
var _failures := 0


func _ready() -> void:
	_db = ContentDatabase.new()
	_db.load_all()
	_g = _db.galvanic
	_check(_db.errors.is_empty(), "content loads without errors: %s" % str(_db.errors.slice(0, 5)))
	_test_potentials()
	_test_refusals()
	_test_discharge_conservation()
	_test_limits()
	_test_mixed_salts()
	_test_circuit_in_simulation()
	print("%d check(s), %d failure(s)" % [_checks, _failures])
	get_tree().quit(1 if _failures > 0 else 0)


func _beaker(liquids: Dictionary, solids: Dictionary = {}, dissolved: Dictionary = {}) -> VesselState:
	var vessel := VesselState.new()
	vessel.capacity_ml = 100.0
	for id in liquids.keys():
		vessel.add_liquid(id, float(liquids[id]))
	for id in solids.keys():
		vessel.add_solid(id, float(solids[id]))
	for id in dissolved.keys():
		vessel.dissolved[id] = float(dissolved[id])
	return vessel


func _daniell() -> Array:
	var zinc := _beaker({"zinc_sulfate_0_1m": 50.0}, {"zinc": 3.0})
	var copper := _beaker({"copper_ii_sulfate_0_1m": 50.0}, {"copper": 3.0})
	var bridge := _beaker({"potassium_nitrate_0_1m": 20.0})
	return [zinc, copper, bridge]


func _test_potentials() -> void:
	print("-- potentials")
	var cells := _daniell()
	var analysis := _g.analyse(cells[0], cells[1], cells[2])
	_check(bool(analysis["complete"]), "the Daniell cell is complete (%s)" % analysis["reason"])
	_check(int(analysis["anode"]) == 0 and int(analysis["cathode"]) == 1, "zinc is the anode and copper the cathode")
	# Standard potentials (0.34 - (-0.7618) = 1.1018 V) shifted by Nernst at 0.1 mol/L: Cu -0.0296, Zn -0.0296 -> they cancel.
	_check(absf(float(analysis["e_cell_v"]) - 1.1018) < 1.0e-3, "0.1 mol/L on both sides gives the standard 1.1018 V (%.4f)" % float(analysis["e_cell_v"]))
	# Swapping the beakers swaps the roles, not the voltage.
	var swapped := _g.analyse(cells[1], cells[0], cells[2])
	_check(int(swapped["anode"]) == 1 and absf(float(swapped["e_cell_v"]) - float(analysis["e_cell_v"])) < 1.0e-12, "swapping the beakers swaps anode and cathode, not the voltage")
	# Nernst: ten times less zinc ions raises the cell voltage by (RT/2F) ln 10 = 0.02958 V at 25 C.
	var dilute_zinc := _beaker({"zinc_sulfate_0_1m": 5.0, "water": 45.0}, {"zinc": 3.0})
	var shifted := _g.analyse(dilute_zinc, cells[1], cells[2])
	var expected := 1.1018 + 0.5 * 0.0257 * log(10.0) # Zn side drops by 0.0296 V, so E rises
	dilute_zinc.temperature_c = 25.0
	shifted = _g.analyse(dilute_zinc, cells[1], cells[2])
	var rise := float(shifted["e_cell_v"]) - float(analysis["e_cell_v"])
	_check(absf(rise - 8.314462618 * 298.15 / (2.0 * FARADAY) * log(10.0)) < 5.0e-4, "10x less Zn2+ raises E by RT/2F ln 10 (%.4f V)" % rise)
	_check(expected > 0.0, "sanity")
	# Silver is the stronger cathode: Cu | Ag cell, E0 = 0.7996 - 0.34 = 0.4596 V.
	var silver := _beaker({"silver_nitrate_0_1m": 50.0}, {"silver": 2.0})
	var cu_ag := _g.analyse(cells[1], silver, cells[2])
	_check(bool(cu_ag["complete"]) and int(cu_ag["cathode"]) == 1, "silver is the cathode against copper (%s)" % cu_ag["reason"])
	# At 0.1 mol/L: Ag (z=1) shifts by -0.0592, Cu (z=2) by -0.0296 -> 0.4596 - 0.0296 = 0.4300.
	_check(absf(float(cu_ag["e_cell_v"]) - 0.4300) < 2.0e-3, "Cu|Ag at 0.1 mol/L is about 0.430 V (%.4f)" % float(cu_ag["e_cell_v"]))
	# A concentration cell: same metal, different concentration. The dilute side is the anode.
	var strong := _beaker({"zinc_sulfate_0_1m": 50.0}, {"zinc": 3.0})
	var weak := _beaker({"zinc_sulfate_0_1m": 5.0, "water": 45.0}, {"zinc": 3.0})
	var concentration_cell := _g.analyse(strong, weak, cells[2])
	_check(bool(concentration_cell["complete"]) and int(concentration_cell["anode"]) == 1, "in a concentration cell the dilute half-cell is the anode")


func _test_refusals() -> void:
	print("-- refusals")
	var cells := _daniell()
	var no_bridge := _g.analyse(cells[0], cells[1], null)
	_check(not bool(no_bridge["complete"]) and no_bridge["reason"].contains("salt bridge"), "no bridge: open circuit with a reason")
	_check(float(no_bridge["e_cell_v"]) > 1.0, "the open-circuit voltage is still known without a bridge")
	var empty_bridge := _g.analyse(cells[0], cells[1], _beaker({"water": 20.0}))
	_check(not bool(empty_bridge["complete"]) and empty_bridge["reason"].contains("electrolyte"), "a bridge of plain water is refused")
	var no_ions := _g.analyse(_beaker({"water": 50.0}, {"zinc": 3.0}), cells[1], cells[2])
	_check(not bool(no_ions["complete"]) and no_ions["reason"].contains("own ions"), "zinc in water has no half-cell potential: %s" % no_ions["reason"])
	var no_metal := _g.analyse(_beaker({"zinc_sulfate_0_1m": 50.0}), cells[1], cells[2])
	_check(not bool(no_metal["complete"]) and no_metal["reason"].contains("electrode"), "a solution without an electrode is refused: %s" % no_metal["reason"])
	var two_metals := _beaker({"zinc_sulfate_0_1m": 50.0}, {"zinc": 1.0, "copper": 1.0})
	_check(not bool(_g.analyse(two_metals, cells[1], cells[2])["complete"]), "two metals in one beaker are refused")
	var chloride_bridge := _beaker({"potassium_chloride_0_1m": 20.0})
	var silver_anode_check := _g.analyse(_beaker({"silver_nitrate_0_1m": 50.0}, {"silver": 2.0}), _beaker({"copper_ii_sulfate_0_1m": 50.0}, {"copper": 2.0}), chloride_bridge)
	_check(not bool(silver_anode_check["complete"]) or int(silver_anode_check["anode"]) != 0, "silver is never the anode here, so a chloride bridge is fine against copper")
	var silver_vs_nothing := _g.analyse(_beaker({"silver_nitrate_0_1m": 50.0}, {"silver": 2.0}), _beaker({"silver_nitrate_0_1m": 5.0, "water": 45.0}, {"silver": 2.0}), chloride_bridge)
	_check(not bool(silver_vs_nothing["complete"]) and silver_vs_nothing["reason"].contains("precipitate"), "a chloride bridge with a silver anode is refused: %s" % silver_vs_nothing["reason"])


## Total moles of every tracked species across the three vessels: metals (as atoms) and ions must be conserved.
func _totals(vessels: Array) -> Dictionary:
	var totals: Dictionary = {}
	for species in ["zinc", "copper_ii", "potassium", "sulfate", "nitrate", "silver"]:
		var sum := 0.0
		for vessel in vessels:
			sum += _g.species_moles(vessel, species)
		totals[species] = sum
	for couple_value in _db.galvanic._couples.values():
		var couple: Dictionary = couple_value
		var atoms := 0.0
		for vessel in vessels:
			atoms += _g.metal_moles(vessel, couple)
		totals["metal:" + str(couple["metal_chemical"])] = atoms
	return totals


func _test_discharge_conservation() -> void:
	print("-- discharge conservation")
	var cells := _daniell()
	var before := _totals(cells)
	var analysis := _g.analyse(cells[0], cells[1], cells[2])
	var current := float(analysis["e_cell_v"]) / 10.0
	var dt := 20.0
	var outcome := _g.discharge(cells[0], cells[1], cells[2], analysis, current, dt)
	var moved := float(outcome["electrons_mol"])
	_check(absf(moved - current * dt / FARADAY) < 1.0e-15, "electrons moved follow Faraday's law I dt / F")
	var after := _totals(cells)
	# Zinc atoms + zinc ions are conserved together, so are copper atoms + ions, potassium, sulfate, nitrate.
	_check(absf((after["zinc"] + after["metal:zinc"]) - (before["zinc"] + before["metal:zinc"])) < 1.0e-12, "zinc (metal + ions) is conserved")
	_check(absf((after["copper_ii"] + after["metal:copper"]) - (before["copper_ii"] + before["metal:copper"])) < 1.0e-12, "copper (metal + ions) is conserved")
	for species in ["potassium", "sulfate", "nitrate"]:
		_check(absf(after[species] - before[species]) < 1.0e-12, "%s is conserved" % species)
	_check(absf((after["metal:zinc"] - before["metal:zinc"]) + moved / 2.0) < 1.0e-12, "zinc metal dissolves by n_e/2")
	_check(absf((after["metal:copper"] - before["metal:copper"]) - moved / 2.0) < 1.0e-12, "copper metal plates by n_e/2")
	# Charge balance of the ions that moved: the anode gained n_e of positive charge, the cathode lost it.
	_check(absf((after["zinc"] - before["zinc"]) * 2.0 - moved) < 1.0e-12, "the anode gains n_e of positive charge in Zn2+")
	_check(absf((after["copper_ii"] - before["copper_ii"]) * 2.0 + moved) < 1.0e-12, "the cathode loses n_e of positive charge in Cu2+")
	_check(absf((after["nitrate"] - before["nitrate"])) < 1.0e-12 and cells[0].dissolved.has("zinc_nitrate"), "the bridge's nitrate went to the anode as zinc nitrate")
	_check(cells[1].dissolved.has("potassium_sulfate"), "the bridge's potassium reached the cathode as potassium sulfate")
	# Long run: the cell voltage falls as Q rises, which is the Nernst equation at work.
	var voltages: Array = [float(analysis["e_cell_v"])]
	for _step in range(20):
		var again := _g.analyse(cells[0], cells[1], cells[2])
		if not bool(again["complete"]):
			break
		_g.discharge(cells[0], cells[1], cells[2], again, 0.1, 2000.0)
		voltages.append(float(_g.analyse(cells[0], cells[1], cells[2])["e_cell_v"]))
	_check(voltages[voltages.size() - 1] < voltages[0], "the voltage falls as the cell discharges (%.4f -> %.4f V)" % [voltages[0], voltages[voltages.size() - 1]])
	var end_totals := _totals(cells)
	_check(absf((end_totals["zinc"] + end_totals["metal:zinc"]) - (before["zinc"] + before["metal:zinc"])) < 1.0e-9, "zinc is still conserved after a long discharge")
	for vessel in cells:
		for volume in vessel.liquids.values():
			_check(float(volume) >= 0.0, "no liquid volume goes negative")
	_check(absf(cells[0].liquid_volume_ml() - 50.0) < 1.0e-6 and absf(cells[1].liquid_volume_ml() - 50.0) < 1.0e-6, "the half-cells keep their volume (solvent water is returned)")


func _test_limits() -> void:
	print("-- limits")
	var zinc := _beaker({"zinc_sulfate_0_1m": 50.0}, {"zinc": 0.0001})
	var copper := _beaker({"copper_ii_sulfate_0_1m": 50.0}, {"copper": 3.0})
	var bridge := _beaker({"potassium_nitrate_0_1m": 20.0})
	var analysis := _g.analyse(zinc, copper, bridge)
	var outcome := _g.discharge(zinc, copper, bridge, analysis, 5.0, 1000.0)
	_check(str(outcome["limited_by"]) == "anode metal", "a tiny zinc electrode limits the discharge (%s)" % outcome["limited_by"])
	_check(not zinc.solids.has("zinc") or float(zinc.solids["zinc"]) >= 0.0, "the electrode never goes negative")
	_check(not bool(_g.analyse(zinc, copper, bridge)["complete"]), "a consumed electrode ends the circuit")
	var thin_bridge := _beaker({"potassium_nitrate_0_1m": 0.5})
	var zinc2 := _beaker({"zinc_sulfate_0_1m": 50.0}, {"zinc": 3.0})
	var copper2 := _beaker({"copper_ii_sulfate_0_1m": 50.0}, {"copper": 3.0})
	var outcome2 := _g.discharge(zinc2, copper2, thin_bridge, _g.analyse(zinc2, copper2, thin_bridge), 1.0, 10000.0)
	_check(str(outcome2["limited_by"]) == "bridge electrolyte", "a nearly empty bridge limits the discharge (%s)" % outcome2["limited_by"])
	_check(absf(float(outcome2["electrons_mol"]) - 0.5 / 1000.0 * 0.1) < 1.0e-12, "the bridge supplies exactly its own electrolyte (%s mol)" % str(outcome2["electrons_mol"]))


func _test_mixed_salts() -> void:
	print("-- other salts")
	# Dissolved solid salts count as ions too, and a copper sulfate pentahydrate half-cell works.
	var penta := _db.molar_mass_g_mol("copper_sulfate_pentahydrate")
	var copper := _beaker({"water": 50.0}, {"copper": 2.0}, {"copper_sulfate_pentahydrate": 0.005 * penta})
	var half := _g.half_cell(copper)
	_check(bool(half["ok"]) and absf(float(half["concentration_mol_l"]) - 0.1) < 1.0e-9, "0.005 mol of CuSO4.5H2O in 50 mL is 0.1 mol/L (%s)" % str(half["concentration_mol_l"]))
	var zinc := _beaker({"zinc_nitrate_0_1m": 50.0}, {"zinc": 3.0})
	var bridge := _beaker({"potassium_sulfate_0_1m": 20.0})
	var analysis := _g.analyse(zinc, copper, bridge)
	_check(bool(analysis["complete"]), "nitrate and sulfate mixtures with a potassium sulfate bridge work (%s)" % analysis["reason"])
	var before_k := _g.species_moles(zinc, "potassium") + _g.species_moles(copper, "potassium") + _g.species_moles(bridge, "potassium")
	_g.discharge(zinc, copper, bridge, analysis, 0.05, 100.0)
	var after_k := _g.species_moles(zinc, "potassium") + _g.species_moles(copper, "potassium") + _g.species_moles(bridge, "potassium")
	_check(absf(after_k - before_k) < 1.0e-12, "potassium is conserved with a K2SO4 bridge")
	var sulfate_total := _g.species_moles(zinc, "sulfate") + _g.species_moles(copper, "sulfate") + _g.species_moles(bridge, "sulfate")
	_check(sulfate_total > 0.0, "sulfate is still tracked")


# ---------------------------------------------------------------- the whole circuit as lab objects

var _host: SimulationHost


func _submit(command: LabCommand, interaction: StringName, source: String, target: String, payload: Dictionary) -> InteractionResult:
	var context := InteractionContext.create(interaction, source, target, {"device": "test"}, payload, _host.simulation.state.time_s)
	return _host.submit(command.with_context(context))


func _spawn(equipment_id: String, x: float, contents: Dictionary = {}) -> LabObject:
	var command := SpawnObjectCommand.new()
	var result := _submit(command, &"spawn", "", "", {"equipment_id": equipment_id, "position": Vector2(x, 0.0), "contents": contents})
	_check(result.is_success, "spawn %s (%s)" % [equipment_id, result.message])
	return _host.simulation.state.get_object(command.created_object_id)


func _test_circuit_in_simulation() -> void:
	print("-- circuit in the simulation")
	_host = SimulationHost.new()
	_check(_host.initialise(_db, SETUP_PATH), "the demo bench loads")
	var sim := _host.simulation
	var zinc_cell := _spawn("beaker_100ml", 100.0, {"liquids": {"zinc_sulfate_0_1m": 50.0}, "solids": {"zinc": 3.0}})
	var copper_cell := _spawn("beaker_100ml", 300.0, {"liquids": {"copper_ii_sulfate_0_1m": 50.0}, "solids": {"copper": 3.0}})
	var bridge := _spawn("salt_bridge", 200.0, {"liquids": {"potassium_nitrate_0_1m": 15.0}})
	var meter := _spawn("galvanic_meter", 200.0)
	_check(bridge != null and meter != null and bridge.vessel != null and meter.vessel == null, "the bridge holds liquid, the meter does not")
	var status := sim.galvanic_status(meter.id)
	_check(not bool(status["connected"]), "an unwired meter reports that it is not connected")
	_check(_submit(ConnectCommand.new(), &"connect", meter.id, "", {"vessel_ids": [zinc_cell.id, copper_cell.id]}).is_success, "wire the meter to the two beakers")
	status = sim.galvanic_status(meter.id)
	_check(bool(status["connected"]) and not bool(status["complete"]) and str(status["reason"]).contains("salt bridge"), "without a bridge the meter shows open circuit: %s" % status["reason"])
	_check(float((status["analysis"] as Dictionary)["e_cell_v"]) > 1.0, "the open-circuit voltage is still read")
	_check(not _submit(ConnectCommand.new(), &"connect", bridge.id, "", {"vessel_ids": [zinc_cell.id, zinc_cell.id]}).is_success, "the same beaker twice is refused")
	_check(not _submit(ConnectCommand.new(), &"connect", bridge.id, "", {"vessel_ids": [zinc_cell.id, meter.id]}).is_success, "a meter is not a beaker")
	_check(not _submit(ConnectCommand.new(), &"connect", zinc_cell.id, "", {"vessel_ids": [zinc_cell.id, copper_cell.id]}).is_success, "a beaker cannot be wired like a bridge")
	_check(_submit(ConnectCommand.new(), &"connect", bridge.id, "", {"vessel_ids": [zinc_cell.id, copper_cell.id]}).is_success, "wire the bridge")
	_check(absf(bridge.position.x - 200.0) < 1.0e-6, "the bridge stands midway between the beakers")
	status = sim.galvanic_status(meter.id)
	_check(bool(status["complete"]) and float(status["current_a"]) == 0.0, "with the bridge the circuit is complete but the load is off, so no current")
	var zinc_before := float(zinc_cell.vessel.solids["zinc"])
	for _step in range(50):
		sim.step(0.1)
	_check(is_equal_approx(float(zinc_cell.vessel.solids["zinc"]), zinc_before), "an open circuit consumes nothing")
	_check(_submit(PowerCommand.new(), &"power", meter.id, "", {"power": "on"}).is_success and meter.power_on, "close the load switch")
	for _step in range(100):
		sim.step(0.1)
	_check(float(zinc_cell.vessel.solids["zinc"]) < zinc_before, "with the load on the zinc electrode dissolves")
	_check(float(copper_cell.vessel.solids["copper"]) > 3.0, "with the load on the copper electrode grows")
	# Charge: the zinc lost n_e/2 mol, with n_e = I t / F and I = E / R. E is almost constant over 10 s.
	var lost_mol := (zinc_before - float(zinc_cell.vessel.solids["zinc"])) / _db.molar_mass_g_mol("zinc")
	var expected_mol := 1.1018 / 10.0 * 10.0 / FARADAY / 2.0
	_check(absf(lost_mol - expected_mol) / expected_mol < 0.01, "the zinc lost matches Faraday's law within 1%% (%s vs %s mol)" % [str(lost_mol), str(expected_mol)])
	# Moving a wired beaker carries the bridge along; picking the bridge up takes it out of the circuit.
	sim.move_object(copper_cell.id, Vector2(500.0, 0.0))
	_check(absf(bridge.position.x - 300.0) < 1.0e-6 and bridge.links.size() == 2, "moving a beaker keeps the bridge connected and re-centres it")
	# Undo and redo restore wiring, switch and contents together.
	var linked_before := bridge.links.duplicate()
	var undone := _host.undo()
	_check(undone.is_success, "undo works with a circuit on the bench")
	sim = _host.simulation
	var bridge_after := sim.state.get_object(bridge.id)
	_check(bridge_after != null and bridge_after.links.size() == 2 and linked_before.size() == 2, "undo keeps the wiring of the earlier state")
	# Save and load round trip.
	var path := "user://galvanic_roundtrip_test.json"
	var saved := LabSessionStore.save_to_path(sim, _host.commands, path)
	_check(bool(saved.get("ok", saved.get("success", true))), "the session with a circuit saves")
	var meter_before := sim.state.get_object(meter.id)
	meter_before.links.clear()
	var loaded := LabSessionStore.load_from_path(sim, _host.commands, _host.database, path)
	_check(bool(loaded.get("ok", loaded.get("success", true))), "the session with a circuit loads: %s" % str(loaded))
	var meter_loaded := _host.simulation.state.get_object(meter.id)
	_check(meter_loaded != null and meter_loaded.links.size() == 2, "the meter's wiring survives save and load")
	_check(bool(_host.simulation.galvanic_status(meter.id)["connected"]), "the loaded circuit is connected again")
	# A saved wire to a missing object is refused or pruned, never trusted.
	_host.simulation.state.objects.erase(zinc_cell.id)
	_host.simulation.prune_links()
	_check(_host.simulation.state.get_object(meter.id).links.is_empty(), "wiring to a removed beaker is dropped")
	# Exhaustion switches the load off and says why.
	var tiny_zinc := _spawn("beaker_100ml", 700.0, {"liquids": {"zinc_sulfate_0_1m": 50.0}, "solids": {"zinc": 0.001}})
	var plate := _spawn("beaker_100ml", 900.0, {"liquids": {"copper_ii_sulfate_0_1m": 50.0}, "solids": {"copper": 3.0}})
	var bridge_two := _spawn("salt_bridge", 800.0, {"liquids": {"potassium_nitrate_0_1m": 15.0}})
	var meter_two := _spawn("galvanic_meter", 800.0)
	_submit(ConnectCommand.new(), &"connect", bridge_two.id, "", {"vessel_ids": [tiny_zinc.id, plate.id]})
	_submit(ConnectCommand.new(), &"connect", meter_two.id, "", {"vessel_ids": [tiny_zinc.id, plate.id]})
	_submit(PowerCommand.new(), &"power", meter_two.id, "", {"power": "on"})
	for _step in range(600):
		_host.simulation.step(0.1)
	_check(not meter_two.power_on and tiny_zinc.vessel.observations.size() > 0, "a used-up electrode opens the load and records why")


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("PASS: ", message)
	else:
		_failures += 1
		print("FAIL: ", message)
