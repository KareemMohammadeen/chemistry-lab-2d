class_name LabSimulation
extends RefCounted
## The laboratory simulation: owns the LabState, runs the fixed simulation step and offers
## the few operations commands need. It has no nodes and draws nothing.
## Simulation controls truth; views and UI only read it.

signal observation_added(object_id: String, entry: Dictionary)
## Emitted after the state was replaced (setup loaded, undo, redo, reset).
signal state_restored

var database: ContentDatabase
var state: LabState = LabState.new()
var engine: ReactionEngineAdvanced
## Object the operator is currently holding (dragging), or "".
var held_object_id: String = ""
var setup_title: String = ""


func _init(content: ContentDatabase) -> void:
	database = content
	engine = ReactionEngineAdvanced.new(content)


## Replaces the state with the objects described in a setup file (data/setups/*.json).
func load_setup(path: String) -> bool:
	var data := JsonDataLoader.load_dictionary(path)
	if data.is_empty():
		return false
	state = LabState.new()
	held_object_id = ""
	setup_title = str(data.get("title", ""))
	for entry in data.get("objects", []):
		var object_data: Dictionary = entry
		var coordinates: Array = object_data.get("position", [0, 0])
		var created := spawn_object(str(object_data.get("equipment", "")),
			Vector2(float(coordinates[0]), float(coordinates[1])), object_data.get("contents", {}))
		if created == null:
			push_error("LabSimulation: setup %s could not create %s" % [path, str(object_data)])
	state_restored.emit()
	return true


## Creates an object. contents: {"liquids": {id: mL}, "solids": {id: g}}.
func spawn_object(equipment_id: String, position: Vector2, contents: Dictionary = {}) -> LabObject:
	var equipment := database.get_equipment(equipment_id)
	if equipment == null:
		push_error("LabSimulation: unknown equipment '%s'" % equipment_id)
		return null
	var ambient := database.constant("ambient_temperature_c", 22.0)
	var created := state.create_object(equipment_id, equipment.capacity_ml, position, ambient)
	if equipment.is_heater():
		created.target_temperature_c = float(equipment.heater.get("default_setpoint_c", 80.0))
	if created.vessel != null:
		var liquids: Dictionary = contents.get("liquids", {})
		for chemical_id in liquids.keys():
			created.vessel.add_liquid(str(chemical_id), float(liquids[chemical_id]))
		var solids: Dictionary = contents.get("solids", {})
		for chemical_id in solids.keys():
			created.vessel.add_solid(str(chemical_id), float(solids[chemical_id]))
	elif not contents.is_empty():
		push_error("LabSimulation: %s cannot hold contents" % equipment_id)
	return created


## Advances the simulation by one fixed step (called by the SimulationHost).
func step(dt: float) -> void:
	state.time_s += dt
	for object_id in state.objects.keys():
		var item: LabObject = state.objects[object_id]
		if item.vessel == null:
			continue
		var item_equipment := database.get_equipment(item.equipment_id)
		var glass := ThermalProperties.glass_capacity_j_per_k(item_equipment, database)
		for event in engine.step_vessel(item.vessel, dt, glass):
			_record_observation(item.id, event)
		# A switched-on electrolysis cell passes its (constant) current through the electrolyte.
		if item.power_on and item_equipment != null and item_equipment.is_electrolysis_cell():
			for event in engine.execute_electrolysis(item.vessel, float(item_equipment.electrolysis.get("current_a", 0.0)), dt, glass):
				_record_observation(item.id, event)
	_step_galvanic(dt)
	for heat_event in HeatSystem.step(state, database, dt, held_object_id):
		_record_observation(str(heat_event["object_id"]), heat_event["entry"])


## Moves an object and everything inserted in it (thermometers). Moving a wired object (salt bridge,
## meter) takes it out of the circuit; moving a beaker carries the objects wired to it along.
func move_object(object_id: String, new_position: Vector2) -> void:
	var item := state.get_object(object_id)
	if item == null:
		return
	item.links.clear()
	item.position = new_position
	for other_id in state.objects.keys():
		var wired: LabObject = state.objects[other_id]
		if wired.links.has(object_id):
			_place_linked(wired)
	for other_id in state.objects.keys():
		var attached: LabObject = state.objects[other_id]
		if attached.inserted_in == object_id:
			attached.position = new_position + insert_offset(attached)


# ---------------------------------------------------------------- galvanic cell

## Wires a salt bridge or meter between two vessels and stands it between them.
func connect_object(object_id: String, first_id: String, second_id: String) -> void:
	var item := state.get_object(object_id)
	if item == null:
		return
	item.links = [first_id, second_id]
	item.supported_by = ""
	item.inserted_in = ""
	_place_linked(item)


## A wired object stands on the bench midway between its two vessels.
func _place_linked(item: LabObject) -> void:
	var first := state.get_object(str(item.links[0])) if item.links.size() == 2 else null
	var second := state.get_object(str(item.links[1])) if item.links.size() == 2 else null
	if first == null or second == null:
		item.links.clear()
		return
	item.position = Vector2((first.position.x + second.position.x) * 0.5, maxf(first.position.y, second.position.y))


## Drops wiring that points at vessels that no longer exist (after an undo, a load or a reset).
func prune_links() -> void:
	for object_id in state.objects.keys():
		var item: LabObject = state.objects[object_id]
		if item.links.is_empty():
			continue
		var owner_equipment := database.get_equipment(item.equipment_id)
		var valid := owner_equipment != null and owner_equipment.is_galvanic_link() \
				and item.links.size() == 2 and str(item.links[0]) != str(item.links[1])
		for linked_id in item.links:
			var other := state.get_object(str(linked_id))
			if other == null or other.vessel == null or other.id == item.id:
				valid = false
				continue
			var other_equipment := database.get_equipment(other.equipment_id)
			if other_equipment == null or not other_equipment.is_vessel() or other_equipment.is_galvanic_link():
				valid = false
		if not valid:
			item.links.clear()


## The salt bridge wired to exactly these two vessels, or null.
func bridge_between(first_id: String, second_id: String) -> LabObject:
	for object_id in state.objects.keys():
		var candidate: LabObject = state.objects[object_id]
		if candidate.vessel == null or candidate.links.size() != 2:
			continue
		var equipment := database.get_equipment(candidate.equipment_id)
		if equipment == null or not equipment.is_salt_bridge():
			continue
		if (str(candidate.links[0]) == first_id and str(candidate.links[1]) == second_id) \
				or (str(candidate.links[0]) == second_id and str(candidate.links[1]) == first_id):
			return candidate
	return null


## What a galvanic meter shows: {"connected", "complete", "reason", "analysis", "first", "second", "bridge",
## "load_ohm", "current_a"}. Nothing is stored; it is computed from the vessels.
func galvanic_status(meter_id: String) -> Dictionary:
	var status := {"connected": false, "complete": false, "reason": "", "analysis": {}, "first": "", "second": "",
		"bridge": "", "load_ohm": 0.0, "current_a": 0.0}
	var meter := state.get_object(meter_id)
	if meter == null:
		return status
	var equipment := database.get_equipment(meter.equipment_id)
	if equipment == null or not equipment.is_galvanic_meter():
		return status
	status["load_ohm"] = DataValue.number(equipment.galvanic, "load_resistance_ohm", 10.0)
	if meter.links.size() != 2:
		status["reason"] = "The leads are not connected. Select the meter and press Connect, then click the two beakers."
		return status
	var first := state.get_object(str(meter.links[0]))
	var second := state.get_object(str(meter.links[1]))
	if first == null or second == null or first.vessel == null or second.vessel == null:
		status["reason"] = "A connected beaker is gone."
		return status
	status["connected"] = true
	status["first"] = first.id
	status["second"] = second.id
	var bridge := bridge_between(first.id, second.id)
	status["bridge"] = "" if bridge == null else bridge.id
	var analysis := database.galvanic.analyse(first.vessel, second.vessel, null if bridge == null else bridge.vessel)
	status["analysis"] = analysis
	status["complete"] = bool(analysis["complete"])
	status["reason"] = str(analysis["reason"])
	if bool(analysis["complete"]) and meter.power_on:
		status["current_a"] = float(analysis["e_cell_v"]) / float(status["load_ohm"])
	return status


func _step_galvanic(dt: float) -> void:
	prune_links()
	var driven: Dictionary = {}   # one circuit is discharged once per step, however many meters are wired to it
	for object_id in state.objects.keys():
		var meter: LabObject = state.objects[object_id]
		if not meter.power_on or meter.links.size() != 2:
			continue
		var equipment := database.get_equipment(meter.equipment_id)
		if equipment == null or not equipment.is_galvanic_meter():
			continue
		var status := galvanic_status(meter.id)
		if not bool(status["complete"]):
			continue
		var pair_ids := [str(status["first"]), str(status["second"])]
		pair_ids.sort()
		if driven.has(pair_ids[0] + "|" + pair_ids[1]):
			continue
		driven[pair_ids[0] + "|" + pair_ids[1]] = true
		var analysis: Dictionary = status["analysis"]
		var first := state.get_object(str(status["first"]))
		var second := state.get_object(str(status["second"]))
		var bridge := state.get_object(str(status["bridge"]))
		var anode := first if int(analysis["anode"]) == 0 else second
		var cathode := second if int(analysis["anode"]) == 0 else first
		var outcome := database.galvanic.discharge(anode.vessel, cathode.vessel, bridge.vessel, analysis, float(status["current_a"]), dt)
		var limited := str(outcome["limited_by"])
		if limited != "":
			meter.power_on = false
			_record_observation(anode.id, {"text": "The current stops: the %s has run out." % limited,
				"explanation": "Charge can only flow while the anode has metal to dissolve, the cathode has ions to plate out and the salt bridge has ions to carry the current."})


## Offset of an inserted object (thermometer) from the vessel's base point.
func insert_offset(inserted: LabObject) -> Vector2:
	var equipment := database.get_equipment(inserted.equipment_id)
	if equipment == null:
		return Vector2.ZERO
	var entry: Array = equipment.thermometer.get("insert_offset", [0, 0])
	return Vector2(float(entry[0]), float(entry[1]))


func release_held() -> void:
	held_object_id = ""


## What a thermometer reads: the temperature of the vessel it is in, otherwise room temperature.
func thermometer_reading_c(object_id: String) -> float:
	var item := state.get_object(object_id)
	if item != null and item.inserted_in != "":
		var host_vessel := state.get_object(item.inserted_in)
		if host_vessel != null and host_vessel.vessel != null:
			return host_vessel.vessel.temperature_c
	return database.constant("ambient_temperature_c", 22.0)


## Operator-facing name of an object, including the main content of a reagent bottle.
func object_label(item: LabObject) -> String:
	var equipment := database.get_equipment(item.equipment_id)
	var base_name := item.equipment_id if equipment == null else equipment.display_name
	if equipment != null and equipment.style() == "bottle" and item.vessel != null:
		var main_content := _main_content_id(item.vessel)
		var chemical := database.get_chemical(main_content)
		if chemical != null:
			return "%s (%s)" % [base_name, chemical.short_name]
	return base_name


func capture_snapshot() -> Dictionary:
	return state.to_dictionary()


func restore_snapshot(snapshot: Dictionary) -> void:
	state.restore_from_dictionary(snapshot)
	prune_links()
	held_object_id = ""
	state_restored.emit()


func _main_content_id(vessel: VesselState) -> String:
	var best_id := ""
	var best_amount := 0.0
	for chemical_id in vessel.liquids.keys():
		if float(vessel.liquids[chemical_id]) > best_amount:
			best_amount = float(vessel.liquids[chemical_id])
			best_id = str(chemical_id)
	for chemical_id in vessel.solids.keys():
		if float(vessel.solids[chemical_id]) > best_amount:
			best_amount = float(vessel.solids[chemical_id])
			best_id = str(chemical_id)
	return best_id


func record_observation(object_id: String, entry: Dictionary) -> void:
	_record_observation(object_id, entry)


func _record_observation(object_id: String, entry: Dictionary) -> void:
	var item := state.get_object(object_id)
	if item == null or item.vessel == null:
		return
	entry["time_s"] = state.time_s
	item.vessel.add_observation(entry)
	observation_added.emit(object_id, entry)
