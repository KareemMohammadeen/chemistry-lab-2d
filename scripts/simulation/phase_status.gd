class_name PhaseStatus
extends RefCounted
## What a vessel's contents are doing physically, derived only from the vessel state and the
## thermal data. UI code (labels, drawing) and the inspector read this instead of repeating the rules.
##
## kind:
##   "molten"      a substance that is a solid at room temperature is liquid (tin at 250 degC)
##   "coexisting"  solid and liquid of the same substance are present (melting or freezing in progress)
##   "frozen"      only the solid form of a freezable substance is present (ice)
##   "cold"        contents at or below 5 degC with no phase change under way
##   "none"        nothing to report
const COLD_LIMIT_C := 5.0
const NONE := {"kind": "none", "text": ""}


static func describe(vessel: VesselState, db: ContentDatabase) -> Dictionary:
	if vessel == null or db == null or vessel.is_empty():
		return NONE
	var temperature := vessel.temperature_c
	var molten := ""
	var coexisting := ""
	var frozen := ""
	for family_value in db.thermal_families.values():
		var profile: ThermalProfile = family_value
		var solid_id := profile.id_for_phase("solid")
		var liquid_id := profile.id_for_phase("liquid")
		var has_solid := float(vessel.solids.get(solid_id, 0.0)) > VesselState.EPSILON
		var has_liquid := float(vessel.liquids.get(liquid_id, 0.0)) > VesselState.EPSILON
		if not has_solid and not has_liquid:
			continue
		var label := _display_name(db, liquid_id if has_liquid else solid_id)
		if has_solid and has_liquid:
			coexisting = label
		elif has_liquid and _is_solid_at_room_temperature(db, liquid_id):
			molten = label
		elif has_solid and solid_id != liquid_id and profile.can_melt():
			frozen = label
	# A fused pair is one material: it is molten when any of its parts is liquid.
	for system_value in db.binary_systems:
		var system: BinaryMeltSystem = system_value
		if not vessel.fused_systems.has(system.id):
			continue
		var liquid_a := float(vessel.liquids.get(system.component_a, 0.0)) > VesselState.EPSILON
		var liquid_b := float(vessel.liquids.get(system.component_b, 0.0)) > VesselState.EPSILON
		var solid_a := float(vessel.solids.get(system.component_a, 0.0)) > VesselState.EPSILON
		var solid_b := float(vessel.solids.get(system.component_b, 0.0)) > VesselState.EPSILON
		if (liquid_a or liquid_b) and (solid_a or solid_b):
			coexisting = system.product_name
		elif liquid_a or liquid_b:
			molten = system.product_name
	if coexisting != "":
		return {"kind": "coexisting", "text": "MELTING / FREEZING  %.0f °C" % temperature, "name": coexisting}
	if molten != "":
		return {"kind": "molten", "text": "MOLTEN  %.0f °C" % temperature, "name": molten}
	if frozen != "":
		return {"kind": "frozen", "text": "FROZEN  %.0f °C" % temperature, "name": frozen}
	if temperature <= COLD_LIMIT_C:
		return {"kind": "cold", "text": "COLD  %.0f °C" % temperature, "name": ""}
	return NONE


## Substances that are liquid only because they are hot (tin, bismuth) are listed as "solid" in
## the chemical data; water, ethanol and the like are liquids at room temperature.
static func _is_solid_at_room_temperature(db: ContentDatabase, chemical_id: String) -> bool:
	var chemical := db.get_chemical(chemical_id)
	return chemical != null and chemical.state == "solid"


static func _display_name(db: ContentDatabase, chemical_id: String) -> String:
	var chemical := db.get_chemical(chemical_id)
	return chemical_id if chemical == null else chemical.short_name
