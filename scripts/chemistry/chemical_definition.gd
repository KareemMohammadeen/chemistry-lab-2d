class_name ChemicalDefinition
extends RefCounted
## One substance, loaded from data/chemicals/*.json. Read-only after loading.
## Systems query this class; no script holds substance properties of its own.

var id: String = ""
var display_name: String = ""
var short_name: String = ""
var formula_display: String = ""
var state: String = "liquid"
var category: String = ""
## Appearance of the substance itself (display value, not a measurement).
var color: Color = Color.WHITE
## Acid-base indicator behaviour (data "indicator" block): {low, high, below: Color, above: Color, name_below, name_above}.
## Empty for every other chemical. Display and log only; it never changes the chemistry.
var indicator: Dictionary = {}
var has_solution_color: bool = false
## Colour of a concentrated solution of this substance in water.
var solution_color: Color = Color.WHITE
## Dissolved concentration (g per 100 mL) at which the solution colour is fully shown.
var color_full_at_g_per_100ml: float = 1.0
var density_g_ml: float = 1.0
## NAN when unknown.
var melting_point_c: float = NAN
var boiling_point_c: float = NAN
## Heat capacities, latent heats and phase ids of this substance's family. Null when the file
## has no "thermal" block. Members of a shared family (ice, water vapour) point at the same object.
var thermal: ThermalProfile = null
## Id of the family root when this chemical is one phase of another record ("ice" -> "water").
var thermal_family_id: String = ""
var is_aqueous_solvent: bool = false
## NAN when unknown. Needed to convert grams or millilitres of this substance to moles.
var molar_mass_g_mol: float = NAN
## Molarity of a prepared solution (mol of the named solute per litre); 0 for pure substances.
var concentration_mol_per_l: float = 0.0
var h_plus_mol_per_l: float = 0.0
var oh_minus_mol_per_l: float = 0.0
## [[temperature_c, grams_per_100_ml], ...] sorted by temperature. Empty when unknown.
var solubility_curve: Array = []
var label_lines: Array = []
var safety: Dictionary = {}
var summary: String = ""
## Explicit opt-in for safe virtual simulation. Reference-only chemistry stays disabled.
var virtual_simulation_enabled: bool = false
var simulation_role: String = ""
## False for bulk-generated catalogue entries (concentration series) that exist for the reaction
## data but would bury the real substances if each had its own Library card.
var offered_in_library: bool = true
## "core" reagents are listed in the Library; "extended" ones (the rule-generated solutions) are found by search.
var library_tier: String = "core"
## Largest amount of a virtual gas one Library drop may add (mol); 0 when none is approved.
var max_virtual_addition_mol: float = 0.0
## Names of data fields whose provenance status is not "reference" (see DataValue).
var unreviewed_fields: Array = []


## True when this substance may be taken from the Library and added to a vessel. This is the single
## rule used by the Library, the drop handler and the add/spawn commands. It follows the data:
## the substance must be approved for the virtual simulation (`simulation.enabled`) with the role
## `classroom_reagent`, and a gas additionally needs an explicit per-drop amount limit.
## Reaction products (`classroom_product`, `visual_demo_product`) and gases without a limit
## (water vapour, oxygen, ammonia) are not offered as Library reagents.
func is_indicator() -> bool:
	return not indicator.is_empty()


func is_library_reagent() -> bool:
	if not virtual_simulation_enabled or not offered_in_library:
		return false
	if state == "gas":
		return simulation_role == "virtual_gas" and max_virtual_addition_mol > 0.0
	return simulation_role == "classroom_reagent"


static func from_dictionary(data: Dictionary) -> ChemicalDefinition:
	var chemical_id := str(data.get("id", ""))
	if chemical_id.is_empty():
		push_error("ChemicalDefinition: entry has no 'id': %s" % str(data))
		return null
	var chemical := ChemicalDefinition.new()
	chemical.id = chemical_id
	chemical.display_name = str(data.get("name", chemical_id))
	chemical.short_name = str(data.get("short_name", chemical.display_name))
	chemical.formula_display = str(data.get("formula_display", data.get("formula", "")))
	chemical.state = str(data.get("state", "liquid"))
	chemical.category = str(data.get("category", ""))
	chemical.color = DataValue.color(data.get("color"), Color.WHITE)
	if data.has("solution_color"):
		chemical.has_solution_color = true
		chemical.solution_color = DataValue.color(data["solution_color"], Color.WHITE)
	var indicator_data: Variant = data.get("indicator", {})
	if typeof(indicator_data) == TYPE_DICTIONARY and not (indicator_data as Dictionary).is_empty():
		var block: Dictionary = indicator_data
		var range_values: Array = block.get("transition_ph", [])
		if range_values.size() == 2 and float(range_values[1]) > float(range_values[0]):
			chemical.indicator = {
				"low": float(range_values[0]), "high": float(range_values[1]),
				"below": DataValue.color(block.get("colour_below"), Color.WHITE),
				"above": DataValue.color(block.get("colour_above"), Color.WHITE),
				"name_below": str(block.get("name_below", "")), "name_above": str(block.get("name_above", ""))}
	chemical.color_full_at_g_per_100ml = float(data.get("color_full_at_g_per_100ml", 1.0))
	chemical.density_g_ml = DataValue.number(data, "density_g_ml", 1.0)
	chemical.melting_point_c = DataValue.number(data, "melting_point_c", NAN)
	chemical.boiling_point_c = DataValue.number(data, "boiling_point_c", NAN)
	chemical.molar_mass_g_mol = DataValue.number(data, "molar_mass_g_mol", NAN)
	chemical.concentration_mol_per_l = DataValue.number(data, "concentration_mol_per_l", 0.0)
	chemical.is_aqueous_solvent = bool(data.get("is_aqueous_solvent", false))
	var acid_base: Dictionary = data.get("acid_base", {})
	chemical.h_plus_mol_per_l = float(acid_base.get("h_plus_mol_per_l", 0.0))
	chemical.oh_minus_mol_per_l = float(acid_base.get("oh_minus_mol_per_l", 0.0))
	var solubility: Dictionary = data.get("solubility_in_water", {})
	chemical.solubility_curve = solubility.get("curve", [])
	chemical.label_lines = data.get("label_lines", [])
	chemical.safety = data.get("safety", {})
	var display: Dictionary = data.get("display", {})
	chemical.summary = str(display.get("summary", ""))
	var simulation: Dictionary = data.get("simulation", {})
	chemical.virtual_simulation_enabled = bool(simulation.get("enabled", false))
	chemical.simulation_role = str(simulation.get("role", ""))
	chemical.offered_in_library = bool(simulation.get("library", true))
	chemical.library_tier = str(simulation.get("library_tier", "core"))
	chemical.max_virtual_addition_mol = float(simulation.get("max_virtual_addition_mol", 0.0))
	var thermal_data: Variant = data.get("thermal", {})
	if typeof(thermal_data) == TYPE_DICTIONARY:
		var thermal_block: Dictionary = thermal_data
		chemical.thermal_family_id = str(thermal_block.get("family", ""))
		if chemical.thermal_family_id.is_empty() and not thermal_block.is_empty():
			chemical.thermal = ThermalProfile.from_dictionary(chemical_id, thermal_block, data, chemical.molar_mass_g_mol)
	for key in data.keys():
		if typeof(data[key]) == TYPE_DICTIONARY and data[key].has("status") and not DataValue.is_trusted(data, key):
			chemical.unreviewed_fields.append(str(key))
	return chemical


## Solubility in water (g per 100 mL) at a temperature, interpolated linearly along the data
## curve and held constant outside it. Returns 0 when the substance has no solubility data.
func solubility_g_per_100ml(temperature_c: float) -> float:
	if solubility_curve.is_empty():
		return 0.0
	var first: Array = solubility_curve[0]
	if temperature_c <= float(first[0]):
		return float(first[1])
	for index in range(1, solubility_curve.size()):
		var lower: Array = solubility_curve[index - 1]
		var upper: Array = solubility_curve[index]
		if temperature_c <= float(upper[0]):
			var span := float(upper[0]) - float(lower[0])
			var fraction := 0.0 if span <= 0.0 else (temperature_c - float(lower[0])) / span
			return lerpf(float(lower[1]), float(upper[1]), fraction)
	var last: Array = solubility_curve[solubility_curve.size() - 1]
	return float(last[1])


## Text for the label of a reagent bottle (up to two lines).
func get_label_lines() -> Array:
	if label_lines.is_empty():
		return [short_name, formula_display]
	return label_lines
