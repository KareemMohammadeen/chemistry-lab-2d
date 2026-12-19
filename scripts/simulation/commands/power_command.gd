class_name PowerCommand
extends LabCommand
## Switches a powered piece of equipment (an electrolysis cell) on or off.
## payload["power"]: "on", "off" or "toggle" (default).


func command_name() -> String:
	return "power"


func validate(sim: LabSimulation) -> InteractionResult:
	var reason := _missing_object_reason(sim, context.source)
	if not reason.is_empty():
		return InteractionResult.failure(reason)
	var item := sim.state.get_object(context.source)
	var equipment := sim.database.get_equipment(item.equipment_id)
	if equipment == null or not equipment.supports("power") or not (equipment.is_electrolysis_cell() or equipment.is_galvanic_meter()):
		return InteractionResult.failure("The %s has no power switch." % sim.object_label(item))
	return InteractionResult.success()


func execute(sim: LabSimulation) -> InteractionResult:
	var item := sim.state.get_object(context.source)
	var equipment := sim.database.get_equipment(item.equipment_id)
	match str(context.payload.get("power", "toggle")):
		"on":
			item.power_on = true
		"off":
			item.power_on = false
		_:
			item.power_on = not item.power_on
	var note := ""
	if equipment.is_galvanic_meter():
		return _execute_load(sim, item, equipment)
	if item.power_on:
		description = "Switched the %s on" % equipment.display_name
		if item.vessel == null or not item.vessel.has_liquid():
			note = "The cell is on, but there is no liquid between the electrodes, so no current can flow."
		elif sim.engine.can_electrolyse(item.vessel):
			note = "Current flows at %.1f V. Watch the electrodes." % float(equipment.electrolysis.get("voltage_v", 0.0))
		else:
			note = "The cell is on, but this liquid is not a modelled electrolyte, so nothing happens. Try a salt or acid solution."
	else:
		description = "Switched the %s off" % equipment.display_name
		note = "The cell is off."
	return InteractionResult.success(note, {"power_on": item.power_on})


## The load switch of a galvanic meter: closing it lets the cell drive a current through the load resistor.
func _execute_load(sim: LabSimulation, item: LabObject, equipment: EquipmentDefinition) -> InteractionResult:
	if not item.power_on:
		description = "Opened the load switch of the %s" % equipment.display_name
		return InteractionResult.success("The load is disconnected: the cell is at open circuit.", {"power_on": false})
	description = "Closed the load switch of the %s" % equipment.display_name
	var status := sim.galvanic_status(item.id)
	if not bool(status["complete"]):
		return InteractionResult.success("The load is connected, but no current flows yet: %s" % str(status["reason"]), {"power_on": true})
	var analysis: Dictionary = status["analysis"]
	return InteractionResult.success("The cell drives %.0f mA through the %.0f ohm load at %.3f V." % [
		float(status["current_a"]) * 1000.0, float(status["load_ohm"]), float(analysis["e_cell_v"])], {"power_on": true})
