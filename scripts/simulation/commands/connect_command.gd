class_name ConnectCommand
extends LabCommand
## Wires a salt bridge or a galvanic meter between two vessels (payload["vessel_ids"], two ids), or takes it
## out of the circuit again (payload["vessel_ids"] empty). The wiring is stored in LabObject.links, so undo/redo
## and save/load restore it with the rest of the state.


func command_name() -> String:
	return "connect"


func validate(sim: LabSimulation) -> InteractionResult:
	var reason := _missing_object_reason(sim, context.source)
	if not reason.is_empty():
		return InteractionResult.failure(reason)
	var item := sim.state.get_object(context.source)
	var equipment := sim.database.get_equipment(item.equipment_id)
	if equipment == null or not equipment.supports("connect") or not equipment.is_galvanic_link():
		return InteractionResult.failure("The %s cannot be connected to beakers." % sim.object_label(item))
	var ids: Array = context.payload.get("vessel_ids", [])
	if ids.is_empty():
		return InteractionResult.success()
	if ids.size() != 2:
		return InteractionResult.failure("Choose exactly two beakers.")
	if str(ids[0]) == str(ids[1]):
		return InteractionResult.failure("Choose two different beakers: a cell needs two half-cells.")
	for vessel_id in ids:
		var vessel_object := sim.state.get_object(str(vessel_id))
		if vessel_object == null or vessel_object.vessel == null:
			return InteractionResult.failure("That is not a vessel.")
		var vessel_equipment := sim.database.get_equipment(vessel_object.equipment_id)
		if vessel_equipment == null or not vessel_equipment.is_vessel() or vessel_equipment.is_galvanic_link():
			return InteractionResult.failure("Connect to a beaker or flask that holds a half-cell, not to a %s." % sim.object_label(vessel_object))
		if vessel_object.inserted_in != "":
			return InteractionResult.failure("That item is inside another vessel.")
	for other_id in sim.state.objects.keys():
		var other: LabObject = sim.state.objects[other_id]
		if other.id == item.id or other.links.size() != 2 or other.equipment_id != item.equipment_id:
			continue
		if (str(other.links[0]) == str(ids[0]) and str(other.links[1]) == str(ids[1])) \
				or (str(other.links[0]) == str(ids[1]) and str(other.links[1]) == str(ids[0])):
			return InteractionResult.failure("These two beakers already have a %s." % sim.object_label(other).to_lower())
	return InteractionResult.success()


func execute(sim: LabSimulation) -> InteractionResult:
	var item := sim.state.get_object(context.source)
	var ids: Array = context.payload.get("vessel_ids", [])
	var label := sim.object_label(item)
	if ids.is_empty():
		item.links.clear()
		description = "Disconnected the %s" % label
		return InteractionResult.success("The %s is disconnected." % label)
	sim.connect_object(item.id, str(ids[0]), str(ids[1]))
	description = "Connected the %s between %s and %s" % [label, sim.object_label(sim.state.get_object(str(ids[0]))), sim.object_label(sim.state.get_object(str(ids[1])))]
	var equipment := sim.database.get_equipment(item.equipment_id)
	if equipment.is_salt_bridge():
		return InteractionResult.success("The salt bridge now dips into both beakers.")
	var status := sim.galvanic_status(item.id)
	if bool(status["complete"]):
		return InteractionResult.success("Connected. Open-circuit voltage %.3f V." % float((status["analysis"] as Dictionary)["e_cell_v"]))
	return InteractionResult.success("Connected. %s" % str(status["reason"]))
