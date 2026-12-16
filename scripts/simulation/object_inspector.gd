class_name ObjectInspector
extends RefCounted
## Builds the information shown in the Inspector panel for one object, as plain data.
## All chemistry and formatting decisions happen here so the UI only has to display it.

## Number of recent observations listed per object.
const MAX_OBSERVATIONS_SHOWN := 8
const MIN_AMOUNT_ML := 0.05
const MIN_AMOUNT_G := 0.1
const MAX_AMOUNT_G := 500.0


## Returns {} if the object does not exist. Keys: object_id, title, material, summary, rows,
## contents, observations, actions, safety, heater, amount.
static func inspect(sim: LabSimulation, object_id: String) -> Dictionary:
	var item := sim.state.get_object(object_id)
	if item == null:
		return {}
	var db := sim.database
	var equipment := db.get_equipment(item.equipment_id)
	var data := {
		"object_id": object_id,
		"title": sim.object_label(item),
		"material": equipment.material,
		"summary": "",
		"rows": [],
		"contents": [],
		"observations": [],
		"actions": [],
		"safety": [],
		"heater": {"available": false},
		"amount": {"visible": false},
		"experiments": [],
	}
	var rows: Array = data["rows"]
	rows.append({"label": "State", "value": _state_text(sim, item, equipment)})
	if equipment.is_electrolysis_cell():
		rows.append({"label": "Power", "value": ("On: %.0f V, %.1f A" % [float(equipment.electrolysis.get("voltage_v", 0.0)), float(equipment.electrolysis.get("current_a", 0.0))]) if item.power_on else "Off"})

	if equipment.is_heater():
		rows.append({"label": "Surface temperature", "value": UnitFormat.temperature_c(item.surface_temperature_c)})
		data["heater"] = {
			"available": true,
			"power_on": item.power_on,
			"target_c": item.target_temperature_c,
			"min_c": float(equipment.heater.get("min_surface_temperature_c", db.constant("ambient_temperature_c", 22.0))),
			"max_c": float(equipment.heater.get("max_surface_temperature_c", 300.0)),
		}
		var coldest := float(equipment.heater.get("min_surface_temperature_c", db.constant("ambient_temperature_c", 22.0)))
		if coldest < db.constant("ambient_temperature_c", 22.0):
			data["summary"] = "Cooled surfaces warm slowly back to room temperature. Very cold surfaces can hurt skin; check the surface temperature before touching."
		else:
			data["summary"] = "Hot surfaces stay hot after switching off. Check the surface temperature before touching."
	elif equipment.is_galvanic_meter():
		_describe_meter(sim, item, equipment, data)
	elif not equipment.thermometer.is_empty():
		rows.append({"label": "Reading", "value": UnitFormat.temperature_c(sim.thermometer_reading_c(object_id))})
		data["summary"] = "Put it into a vessel to measure the temperature of its contents."
	elif item.vessel != null:
		_describe_vessel(sim, item, equipment, data)
	return data


static func _describe_vessel(sim: LabSimulation, item: LabObject, equipment: EquipmentDefinition, data: Dictionary) -> void:
	var db := sim.database
	var vessel := item.vessel
	var rows: Array = data["rows"]
	rows.append({"label": "Temperature", "value": UnitFormat.temperature_c(vessel.temperature_c)})
	rows.append({"label": "Volume", "value": "%s of %s" % [
		UnitFormat.volume_ml(vessel.liquid_volume_ml()), UnitFormat.volume_ml(vessel.capacity_ml)]})
	if equipment.has_scale_from_top():
		# Burette reading: 0 mL at the top mark. Titre = final reading - initial reading.
		rows.append({"label": "Burette reading", "value": "%.2f mL (0 at the top; titre = final - initial)" % maxf(vessel.capacity_ml - vessel.liquid_volume_ml(), 0.0)})
	_describe_galvanic_vessel(sim, item, equipment, data)
	var ph := AcidBase.compute_ph(vessel, db)
	if not is_nan(ph):
		rows.append({"label": "pH (calculated)", "value": "%.1f" % ph})
	rows.append({"label": "System", "value": "Closed · gas retained" if vessel.is_closed_system else "Open"})
	if vessel.is_closed_system:
		rows.append({"label": "Pressure (model)", "value": "%.1f kPa" % vessel.pressure_kpa(db.constant("ambient_pressure_kpa", 101.325))})

	var material_text := material_state_text(vessel, db)
	if not material_text.is_empty():
		rows.append({"label": "Material", "value": material_text})

	var contents: Array = data["contents"]
	var chemical_ids: Array = []
	for chemical_id in vessel.liquids.keys():
		var liquid := db.get_chemical(str(chemical_id))
		contents.append({"name": _name_of(liquid, str(chemical_id)),
			"amount": UnitFormat.volume_ml(float(vessel.liquids[chemical_id])), "detail": ""})
		chemical_ids.append(str(chemical_id))
	for gas_id in vessel.gases.keys():
		var gas := db.get_chemical(str(gas_id))
		contents.append({"name": _name_of(gas, str(gas_id)),
			"amount": "%.4f mol" % float(vessel.gases[gas_id]), "detail": "retained gas"})
		chemical_ids.append(str(gas_id))

	var solute_ids: Array = []
	for chemical_id in vessel.solids.keys():
		solute_ids.append(str(chemical_id))
	for chemical_id in vessel.dissolved.keys():
		if not solute_ids.has(str(chemical_id)):
			solute_ids.append(str(chemical_id))
	for solute_id in solute_ids:
		var solute := db.get_chemical(str(solute_id))
		var undissolved := float(vessel.solids.get(solute_id, 0.0))
		var dissolved_g := float(vessel.dissolved.get(solute_id, 0.0))
		var detail := ""
		var melts_instead_of_dissolving := solute != null and solute.thermal != null and solute.thermal.can_melt() \
			and db.find_dissolution(str(solute_id)) == null and dissolved_g <= 0.0
		if melts_instead_of_dissolving:
			detail = "solid"
		elif vessel.has_liquid():
			detail = "%s dissolved, %s undissolved" % [UnitFormat.mass_g(dissolved_g), UnitFormat.mass_g(undissolved)]
		contents.append({"name": _name_of(solute, str(solute_id)),
			"amount": UnitFormat.mass_g(undissolved + dissolved_g), "detail": detail})
		chemical_ids.append(str(solute_id))

	for chemical_id in chemical_ids:
		for reaction_value in db.heating_reactions_for(str(chemical_id)):
			var reaction: ReactionDefinition = reaction_value
			var onset := ContentDatabase.onset_temperature_c(reaction)
			var chemical := db.get_chemical(str(chemical_id))
			rows.append({"label": "Heating: %s" % _name_of(chemical, str(chemical_id)),
				"value": "From %s: %s (%s)" % [UnitFormat.temperature_c(onset) if is_finite(onset) else "high temperature",
					reaction.equation, "absorbs heat" if reaction.enthalpy_kj_per_mol > 0.0 else "releases heat"]})

	var safety: Array = data["safety"]
	for chemical_id in chemical_ids:
		var chemical := db.get_chemical(str(chemical_id))
		if chemical != null:
			safety.append("%s: %s" % [chemical.short_name, str(chemical.safety.get("summary", "No safety information."))])

	var observations: Array = data["observations"]
	var first := maxi(vessel.observations.size() - MAX_OBSERVATIONS_SHOWN, 0)
	for index in range(vessel.observations.size() - 1, first - 1, -1):
		var entry: Dictionary = vessel.observations[index]
		observations.append({
			"time_text": "t = %s" % UnitFormat.time_mmss(float(entry.get("time_s", 0.0))),
			"text": str(entry.get("text", "")),
			"explanation": str(entry.get("explanation", "")),
		})

	var actions: Array = data["actions"]
	if equipment.supports("pour"):
		var verb := "Add solid" if (not vessel.has_liquid() and vessel.has_solids()) else "Pour"
		actions.append({"id": "pour", "label": verb,
			"hint": "Then click the vessel to pour into, or drag this vessel onto another one."})
	if equipment.supports("mix"):
		actions.append({"id": "mix", "label": "Mix", "hint": "Stir the contents."})
	if equipment.supports("heat"):
		actions.append({"id": "heat", "label": "Heat", "hint": "Switch the hot plate under this vessel on or off."})
	if equipment.supports("power") and equipment.is_electrolysis_cell():
		actions.append({"id": "power", "label": "Switch power off" if item.power_on else "Switch power on",
			"hint": "Passes a constant %.1f A (%.0f V DC) through the liquid between the graphite electrodes." % [
				float(equipment.electrolysis.get("current_a", 0.0)), float(equipment.electrolysis.get("voltage_v", 0.0))]})
	if equipment.is_salt_bridge():
		actions.append({"id": "connect", "label": "Connect to beakers" if item.links.is_empty() else "Move to other beakers",
			"hint": "Then click the first beaker and the second beaker. The legs dip into their solutions."})
		if not item.links.is_empty():
			actions.append({"id": "disconnect", "label": "Disconnect", "hint": "Lift the legs out of both beakers."})
	if vessel.is_closed_system:
		actions.append({"id": "vent_system", "label": "Return to open system", "hint": "Clear the retained virtual-gas ledger and return the model to ambient pressure."})
	if db.reactions.has("magnesium_combustion_virtual_demo") and not equipment.is_galvanic_link():
		actions.append({"id": "run_demo", "label": "Show magnesium model", "hint": "Play the qualitative, observation-only white-light and white-product demonstration."})

	if equipment.supports("pour"):
		var use_grams := not vessel.has_liquid() and vessel.has_solids()
		data["amount"] = {
			"visible": true,
			"unit": "g" if use_grams else "mL",
			"value": equipment.default_solid_g if use_grams else equipment.default_pour_ml,
			"min": MIN_AMOUNT_G if use_grams else MIN_AMOUNT_ML,
			"max": MAX_AMOUNT_G if use_grams else maxf(equipment.capacity_ml, 1.0),
			"step": MIN_AMOUNT_G if use_grams else MIN_AMOUNT_ML,
		}
	var main_chemical := _first_chemical(db, chemical_ids)
	if main_chemical != null:
		var experiments: Array = []
		if db.has_method("get_experiments_for_chemical"):
			experiments = db.call("get_experiments_for_chemical", main_chemical.id) as Array
		if not experiments.is_empty():
			rows.append({"label": "Suggested experiments", "value": "%d virtual demos" % experiments.size()})
			data["experiments"] = experiments.slice(0, 5)
	data["summary"] = main_chemical.summary if main_chemical != null else "Empty. Drag a bottle onto it to fill it."


## Half-cell facts for a beaker with a metal electrode, and the connection of a salt bridge.
static func _describe_galvanic_vessel(sim: LabSimulation, item: LabObject, equipment: EquipmentDefinition, data: Dictionary) -> void:
	var rows: Array = data["rows"]
	if equipment.is_salt_bridge():
		var electrolyte := sim.database.galvanic.bridge_electrolyte(item.vessel)
		rows.append({"label": "Electrolyte", "value": "none: fill it with a potassium salt solution" if electrolyte.is_empty()
			else _name_of(sim.database.get_chemical(str((electrolyte["salt"] as Dictionary)["solid"])), str((electrolyte["salt"] as Dictionary)["solid"]))})
		rows.append({"label": "Legs", "value": _wired_text(sim, item)})
		return
	var has_electrode := false
	for solid_id in item.vessel.solids.keys():
		if sim.database.galvanic.has_couple_for_metal(str(solid_id)):
			has_electrode = true
	if not has_electrode:
		return
	var half := sim.database.galvanic.half_cell(item.vessel)
	if bool(half["ok"]):
		var couple: Dictionary = half["couple"]
		var metal := sim.database.get_chemical(str(couple["metal_chemical"]))
		rows.append({"label": "Half-cell", "value": "%s electrode in %.3f mol/L of its ions: E = %+.3f V (Nernst, standard hydrogen electrode scale)" % [
			metal.display_name if metal != null else str(couple["metal_chemical"]), float(half["concentration_mol_l"]), float(half["potential_v"])]})
	else:
		rows.append({"label": "Half-cell", "value": str(half["reason"])})


static func _wired_text(sim: LabSimulation, item: LabObject) -> String:
	if item.links.size() != 2:
		return "Not connected"
	var first := sim.state.get_object(str(item.links[0]))
	var second := sim.state.get_object(str(item.links[1]))
	if first == null or second == null:
		return "Not connected"
	return "%s and %s" % [_half_cell_name(sim, first), _half_cell_name(sim, second)]


## "Zinc half-cell" when the beaker holds a recognisable electrode and solution, else the beaker's own name.
static func _half_cell_name(sim: LabSimulation, vessel_object: LabObject) -> String:
	var half := sim.database.galvanic.half_cell(vessel_object.vessel)
	if bool(half["ok"]):
		var metal := sim.database.get_chemical(str((half["couple"] as Dictionary)["metal_chemical"]))
		return "%s half-cell" % (metal.display_name if metal != null else "metal")
	return sim.object_label(vessel_object)


## The voltmeter and load: open-circuit voltage, which electrode is which, and the current with the load on.
static func _describe_meter(sim: LabSimulation, item: LabObject, equipment: EquipmentDefinition, data: Dictionary) -> void:
	var rows: Array = data["rows"]
	var status := sim.galvanic_status(item.id)
	rows.append({"label": "Leads", "value": _wired_text(sim, item)})
	var analysis: Dictionary = status["analysis"]
	var actions: Array = data["actions"]
	actions.append({"id": "connect", "label": "Connect leads" if item.links.is_empty() else "Move leads",
		"hint": "Then click the first beaker and the second beaker. Each lead clips onto the metal electrode."})
	if not item.links.is_empty():
		actions.append({"id": "disconnect", "label": "Disconnect", "hint": "Take the leads off both beakers."})
	if bool(status["connected"]) and analysis.has("cells") and not (analysis["cells"] as Array).is_empty():
		var cells: Array = analysis["cells"]
		var first_half: Dictionary = cells[0]
		var second_half: Dictionary = cells[1]
		if bool(first_half["ok"]) and bool(second_half["ok"]) and bool(status["complete"]):
			var anode_index := int(analysis["anode"])
			var cathode_index := int(analysis["cathode"])
			rows.append({"label": "Voltage (EMF)", "value": "%.3f V" % float(analysis["e_cell_v"])})
			rows.append({"label": "Anode (-): oxidation", "value": _electrode_text(sim, cells[anode_index])})
			rows.append({"label": "Cathode (+): reduction", "value": _electrode_text(sim, cells[cathode_index])})
			rows.append({"label": "Electrons flow", "value": "through the wire from the anode to the cathode"})
		else:
			rows.append({"label": "Voltage (EMF)", "value": "no reading until the circuit is complete"})
	rows.append({"label": "Circuit", "value": "Complete: ions can move through the salt bridge" if bool(status["complete"]) else str(status["reason"])})
	rows.append({"label": "Load", "value": ("Closed: %.0f ohm, %.1f mA" % [float(status["load_ohm"]), float(status["current_a"]) * 1000.0]) if item.power_on else "Open (no current)"})
	actions.append({"id": "power", "label": "Open the load switch" if item.power_on else "Close the load switch",
		"hint": "With the switch closed the cell drives a current of E / %.0f ohm; the anode metal dissolves and the cathode metal plates out." % float(status["load_ohm"])})
	data["summary"] = "Measures the cell voltage. Needs two half-cells joined by a salt bridge; the voltage follows the Nernst equation, so it changes with concentration and temperature."


static func _electrode_text(sim: LabSimulation, half: Dictionary) -> String:
	var couple: Dictionary = half["couple"]
	var metal := sim.database.get_chemical(str(couple["metal_chemical"]))
	return "%s, E = %+.3f V (%.3f mol/L ions)" % [metal.display_name if metal != null else str(couple["metal_chemical"]), float(half["potential_v"]), float(half["concentration_mol_l"])]


## Plain-language classification of what the solids and melts in a vessel are: a physical mixture,
## a molten solution, or one fused alloy. Empty when there is nothing to classify.
## A pair is only called an alloy after it was melted together (VesselState.fused_systems) and
## only for pairs listed in data/materials/binary_systems.json; any other pair of solids is a
## physical mixture, never a chemical fusion.
static func material_state_text(vessel: VesselState, db: ContentDatabase) -> String:
	var parts := PackedStringArray()
	var covered := {}
	for system_value in db.binary_systems:
		var system: BinaryMeltSystem = system_value
		var has_a := float(vessel.solids.get(system.component_a, 0.0)) > 0.0 or float(vessel.liquids.get(system.component_a, 0.0)) > 0.0
		var has_b := float(vessel.solids.get(system.component_b, 0.0)) > 0.0 or float(vessel.liquids.get(system.component_b, 0.0)) > 0.0
		if not (has_a and has_b):
			continue
		covered[system.component_a] = true
		covered[system.component_b] = true
		var any_liquid := float(vessel.liquids.get(system.component_a, 0.0)) > 0.0 or float(vessel.liquids.get(system.component_b, 0.0)) > 0.0
		var any_solid := float(vessel.solids.get(system.component_a, 0.0)) > 0.0 or float(vessel.solids.get(system.component_b, 0.0)) > 0.0
		if vessel.fused_systems.has(system.id):
			if any_liquid and any_solid:
				parts.append("%s, partly melted" % system.product_name)
			elif any_liquid:
				parts.append("Molten %s (one liquid solution)" % system.product_name.to_lower())
			else:
				parts.append("%s: one fused solid material" % system.product_name)
		else:
			parts.append("Physical mixture of %s and %s (not melted together)" % [
				_name_of(db.get_chemical(system.component_a), system.component_a),
				_name_of(db.get_chemical(system.component_b), system.component_b)])
	var loose: Array = []
	for solid_id in vessel.solids.keys():
		if not covered.has(solid_id) and float(vessel.solids[solid_id]) > 0.0 and db.find_dissolution(str(solid_id)) == null:
			loose.append(_name_of(db.get_chemical(str(solid_id)), str(solid_id)))
	if loose.size() >= 2:
		parts.append("Physical mixture of solids (%s); no alloy data, so they stay separate" % ", ".join(loose))
	return "; ".join(parts)


static func _state_text(sim: LabSimulation, item: LabObject, equipment: EquipmentDefinition) -> String:
	if equipment.is_heater():
		if item.power_on:
			return "On (setpoint %.0f °C)" % item.target_temperature_c
		return "Off"
	if not equipment.thermometer.is_empty():
		if item.inserted_in != "":
			var host_object := sim.state.get_object(item.inserted_in)
			if host_object != null:
				return "In the %s" % sim.object_label(host_object)
		return "Not in a vessel"
	var vessel := item.vessel
	if vessel == null:
		if equipment.id == "burette_stand":
			var clamped := ""
			for other in sim.state.objects.values():
				if (other as LabObject).supported_by == item.id:
					clamped = sim.object_label(other)
			return "Holding the %s" % clamped if clamped != "" else "Empty: drop a burette on it, and stand a flask underneath"
		if equipment.enables_hot_handling():
			return "On the bench: hot vessels (60 °C and above) can be moved"
		return equipment.default_state
	var parts := PackedStringArray()
	if vessel.is_empty():
		parts.append("Empty")
	elif HeatSystem.is_boiling(vessel, sim.database):
		parts.append("Boiling")
	elif vessel.has_liquid():
		if vessel.has_solids():
			parts.append("Liquid with undissolved solid")
		elif not vessel.dissolved.is_empty():
			parts.append("Solution")
		else:
			parts.append("Contains liquid")
	elif vessel.has_solids():
		parts.append("Contains solid")
	elif vessel.has_gas():
		parts.append("Contains virtual gas")
	else:
		parts.append("No liquid or solid contents")
	if vessel.has_gas():
		parts.append("contains retained gas")
	if vessel.is_closed_system:
		parts.append("closed system")
	if vessel.stir_time_left_s > 0.0:
		parts.append("being stirred")
	if item.supported_by != "":
		var support_object := sim.state.get_object(item.supported_by)
		if support_object != null:
			parts.append("on the %s" % sim.database.get_equipment(support_object.equipment_id).display_name.to_lower())
	return ", ".join(parts)


static func _name_of(chemical: ChemicalDefinition, fallback: String) -> String:
	return fallback if chemical == null else chemical.display_name


static func _first_chemical(db: ContentDatabase, chemical_ids: Array) -> ChemicalDefinition:
	for chemical_id in chemical_ids:
		var chemical := db.get_chemical(str(chemical_id))
		if chemical != null:
			return chemical
	return null