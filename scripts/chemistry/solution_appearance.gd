class_name SolutionAppearance
extends RefCounted
## Derives how the liquid in a vessel looks from its contents. Display only: the result
## never feeds back into the simulation.

const STRENGTH_EXPONENT := 0.7
## Display only: tint opacity per unit fraction of indicator in the liquid, and its ceiling. A few drops
## (about 1 % of the liquid) already give a clear colour; a drop in a large volume is fainter.
const INDICATOR_TINT_PER_FRACTION := 80.0
const INDICATOR_TINT_MAX := 0.9


## Colour of the liquid (alpha 0 when there is no liquid).
static func liquid_color(vessel: VesselState, db: ContentDatabase) -> Color:
	var total_ml := 0.0
	var mixed := Color(0.0, 0.0, 0.0, 0.0)
	for chemical_id in vessel.liquids.keys():
		var chemical := db.get_chemical(str(chemical_id))
		if chemical == null:
			continue
		var amount := float(vessel.liquids[chemical_id])
		mixed += chemical.color * amount
		total_ml += amount
	if total_ml <= 0.0:
		return Color(1.0, 1.0, 1.0, 0.0)
	var result := mixed / total_ml
	for solute_id in vessel.dissolved.keys():
		var chemical := db.get_chemical(str(solute_id))
		if chemical == null or not chemical.has_solution_color:
			continue
		result = result.lerp(chemical.solution_color, solute_strength(vessel, db, str(solute_id)))
	return _with_indicators(result, vessel, db)


## An indicator in the vessel tints the liquid according to the pH. The tint fades in with the amount of
## indicator (a few drops are enough), and a colourless end (alpha 0, e.g. phenolphthalein in acid) adds none.
static func _with_indicators(base: Color, vessel: VesselState, db: ContentDatabase) -> Color:
	var result := base
	var ph := NAN
	var ph_known := false
	var total_ml := vessel.liquid_volume_ml()
	for chemical_id in vessel.liquids.keys():
		var chemical := db.get_chemical(str(chemical_id))
		if chemical == null or not chemical.is_indicator():
			continue
		if not ph_known:
			ph = AcidBase.compute_ph(vessel, db)   # once per call, not once per indicator
			ph_known = true
		if is_nan(ph):
			continue   # no water: the pH is undefined, so no colour is claimed (the log skips this case too)
		var tint := indicator_colour(chemical, ph)
		if tint.a <= 0.0 or total_ml <= 0.0:
			continue
		var strength := clampf(float(vessel.liquids[chemical_id]) / total_ml * INDICATOR_TINT_PER_FRACTION, 0.0, INDICATOR_TINT_MAX) * tint.a
		result = result.lerp(Color(tint.r, tint.g, tint.b, base.a), strength)
	return result


## The colour of an indicator at a pH (alpha is the opacity of its colour). It changes smoothly across
## the transition range. An unknown pH (no water) shows the acid-side colour.
static func indicator_colour(chemical: ChemicalDefinition, ph: float) -> Color:
	if not chemical.is_indicator():
		return Color(1.0, 1.0, 1.0, 0.0)
	var below: Color = chemical.indicator["below"]
	var above: Color = chemical.indicator["above"]
	if is_nan(ph):
		return below
	var t := clampf((ph - float(chemical.indicator["low"])) / (float(chemical.indicator["high"]) - float(chemical.indicator["low"])), 0.0, 1.0)
	var rgb_below := below if below.a > 0.0 else Color(above.r, above.g, above.b, 0.0)
	var rgb_above := above if above.a > 0.0 else Color(below.r, below.g, below.b, 0.0)
	return rgb_below.lerp(rgb_above, t)


## 0..1 strength of a dissolved substance's colour, from its concentration.
static func solute_strength(vessel: VesselState, db: ContentDatabase, solute_id: String) -> float:
	var chemical := db.get_chemical(solute_id)
	if chemical == null or not chemical.has_solution_color:
		return 0.0
	var solvent_ml := AcidBase.aqueous_volume_ml(vessel, db)
	if solvent_ml <= 0.0:
		return 0.0
	var concentration := float(vessel.dissolved.get(solute_id, 0.0)) / solvent_ml * 100.0
	var ratio := clampf(concentration / maxf(chemical.color_full_at_g_per_100ml, 0.001), 0.0, 1.0)
	return pow(ratio, STRENGTH_EXPONENT)
