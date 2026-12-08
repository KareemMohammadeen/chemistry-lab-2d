class_name ReactionDefinition
extends RefCounted
## One reaction or physical process, loaded from data/reactions/*.json.
## Types in use: dissolution, neutralisation, boiling. The ReactionEngine interprets them.

var id: String = ""
var type: String = ""
var display_name: String = ""
## Dissolution: the dissolving substance. Boiling: the boiling substance.
var solute: String = ""
var substance: String = ""
var tier: String = "qualitative"
var equation: String = ""
var explanation: String = ""
var level: String = ""
var time_constant_s: float = 10.0
var enthalpy_kj_per_mol: float = 0.0
var observations: Dictionary = {}
## Forward-compatible reaction participants. These are descriptive until a validated handler executes them.
var reactants: Array = []
var products: Array = []
var conditions: Array = []
## Optional generic kinetics and equilibrium metadata for the advanced executor.
var kinetics: Dictionary = {}
var equilibrium: Dictionary = {}
var safety_status: String = ""
var source_ids: Array = []
## Optional visual-only demonstration metadata; never interpreted as a real procedure.
var virtual_only: bool = false
var product_solid_id: String = ""
var illustrative_output_g: float = 0.0
var visual_effect: String = ""
## Structured, sourced description of what a student would SEE (gas, precipitate, colour change, heat,
## light, smoke, odour). See docs/OBSERVABLE_EFFECTS.md. Empty for reactions with nothing to observe.
var observable: Dictionary = {}
## Electrolysis only: electrons transferred per mole of reaction as written (Faraday's law).
var electrons_transferred: float = 0.0
## Electrolysis only: mol of solvent water used per mole of reaction as written (taken from the electrolyte solution).
var solvent_water_consumed_mol: float = 0.0
var _notes_cache: Array = []
var _notes_cache_built: bool = false
var grade_suggestion: String = ""
var curriculum_alignment_status: String = ""


static func from_dictionary(data: Dictionary) -> ReactionDefinition:
	var reaction_id := str(data.get("id", ""))
	var reaction_type := str(data.get("type", ""))
	if reaction_id.is_empty() or reaction_type.is_empty():
		push_error("ReactionDefinition: entry needs 'id' and 'type': %s" % str(data))
		return null
	var reaction := ReactionDefinition.new()
	reaction.id = reaction_id
	reaction.type = reaction_type
	reaction.display_name = str(data.get("name", reaction_id))
	reaction.solute = str(data.get("solute", ""))
	reaction.substance = str(data.get("substance", ""))
	reaction.tier = str(data.get("tier", "qualitative"))
	reaction.equation = str(data.get("equation", ""))
	reaction.explanation = str(data.get("explanation", ""))
	reaction.level = str(data.get("level", ""))
	reaction.time_constant_s = DataValue.number(data, "time_constant_s", 10.0)
	reaction.enthalpy_kj_per_mol = DataValue.number(data, "enthalpy_kj_per_mol", 0.0)
	reaction.observations = data.get("observations", {}) if typeof(data.get("observations", {})) == TYPE_DICTIONARY else {}
	reaction.reactants = _as_array(data.get("reactants", []))
	reaction.products = _as_array(data.get("products", []))
	reaction.conditions = _as_array(data.get("conditions", []))
	reaction.kinetics = _as_dictionary(data.get("kinetics", {}))
	reaction.equilibrium = _as_dictionary(data.get("equilibrium", {}))
	reaction.safety_status = str(data.get("safety_status", ""))
	reaction.source_ids = _as_array(data.get("source_ids", []))
	reaction.virtual_only = bool(data.get("virtual_only", false))
	reaction.product_solid_id = str(data.get("product_solid_id", ""))
	reaction.illustrative_output_g = DataValue.number(data, "illustrative_output_g", 0.0)
	reaction.visual_effect = str(data.get("visual_effect", ""))
	reaction.observable = _as_dictionary(data.get("observable", {}))
	reaction.electrons_transferred = float(data.get("electrons_transferred", 0.0))
	reaction.solvent_water_consumed_mol = float(data.get("solvent_water_consumed_mol", 0.0))
	reaction.grade_suggestion = str(data.get("grade_suggestion", ""))
	reaction.curriculum_alignment_status = str(data.get("curriculum_alignment_status", ""))
	return reaction


func observation(key: String) -> String:
	return str(observations.get(key, ""))


static func _as_array(value: Variant) -> Array:
	if typeof(value) == TYPE_ARRAY:
		return value
	return []


static func _as_dictionary(value: Variant) -> Dictionary:
	if typeof(value) == TYPE_DICTIONARY:
		return value
	return {}


## Student-facing notes derived from the observable block, in the order a student notices them.
## Each entry: {aspect, text, explanation, effect_id}. Pure data -> text; no chemistry decisions.
func observable_notes() -> Array:
	# The observable block never changes after load, and the engine asks for the notes on every step a
	# reaction progresses, so the text is built once. Callers only read the returned entries.
	if _notes_cache_built:
		return _notes_cache
	_notes_cache = _build_observable_notes()
	_notes_cache_built = true
	return _notes_cache


func _build_observable_notes() -> Array:
	var notes: Array = []
	var gas: Dictionary = _as_dictionary(observable.get("gas", {}))
	if not gas.is_empty():
		var gas_text := "%s %s gas (%s) is released%s." % [
			str(gas.get("colour", "Colourless")).capitalize(), str(gas.get("name", "")).to_lower(),
			str(gas.get("formula", "")), _rate_phrase(str(gas.get("rate", "")))]
		var gas_why := "Odour: %s." % str(gas.get("odour", "none"))
		if not str(gas.get("test", "")).is_empty():
			gas_why += " Identification test: %s." % str(gas.get("test"))
		notes.append({"aspect": "gas", "text": gas_text.replace("  ", " "), "explanation": gas_why, "effect_id": "gas_released"})
	var solid: Dictionary = _as_dictionary(observable.get("precipitate", {}))
	if not solid.is_empty():
		var solid_text := "A %s %s forms%s." % [str(solid.get("colour", "")), str(solid.get("kind", "precipitate")),
			"" if str(solid.get("form", "")).is_empty() else " (%s)" % str(solid.get("form"))]
		notes.append({"aspect": "precipitate", "text": solid_text, "explanation": str(solid.get("explanation", "")), "effect_id": "precipitate_appears"})
	var change: Dictionary = _as_dictionary(observable.get("colour_change", {}))
	if not change.is_empty():
		notes.append({"aspect": "colour", "text": "The colour changes from %s to %s." % [str(change.get("from_name", "")), str(change.get("to_name", ""))],
			"explanation": str(change.get("explanation", "")), "effect_id": "colour_change"})
	var heat := str(observable.get("heat", ""))
	if heat == "exothermic":
		notes.append({"aspect": "heat", "text": "The mixture gets warmer: this reaction releases heat.", "explanation": "Exothermic: bonds formed release more energy than the bonds broken absorb.", "effect_id": "heat_released"})
	elif heat == "endothermic":
		notes.append({"aspect": "heat", "text": "The mixture gets colder: this process absorbs heat.", "explanation": "Endothermic: energy is taken from the surroundings.", "effect_id": "heat_absorbed"})
	for aspect in ["light", "flame", "smoke"]:
		if not str(observable.get(aspect, "")).is_empty():
			notes.append({"aspect": aspect, "text": str(observable.get(aspect)),
				"explanation": "", "effect_id": "%s_seen" % aspect})
	var smell: Dictionary = _as_dictionary(observable.get("odour", {}))
	if not smell.is_empty():
		notes.append({"aspect": "odour", "text": "Odour (waft gently, never sniff directly): %s." % str(smell.get("description", "")),
			"explanation": str(smell.get("hazard_note", "")), "effect_id": "odour_noted"})
	return notes


static func _rate_phrase(rate: String) -> String:
	match rate:
		"vigorous":
			return " vigorously"
		"slow":
			return " slowly"
		"moderate":
			return " steadily"
	return ""
