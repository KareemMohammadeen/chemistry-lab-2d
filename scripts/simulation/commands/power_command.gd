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
	if equipment == null or not equipment.supports("power") or not equipment.is_electrolysis_cell():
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
	if item.power_on:
		description = "Switched the %s on" % equipment.display_name
		var electrolyte_present := item.vessel != null and item.vessel.has_liquid()
		if electrolyte_present:
			note = "Current flows at %.1f V. Watch the electrodes." % float(equipment.electrolysis.get("voltage_v", 0.0))
		else:
			note = "The cell is on, but there is no liquid between the electrodes, so no current can flow."
	else:
		description = "Switched the %s off" % equipment.display_name
		note = "The cell is off."
	return InteractionResult.success(note, {"power_on": item.power_on})
