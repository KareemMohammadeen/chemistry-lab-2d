class_name ContentDatabase
extends RefCounted
## Loads and indexes all data-driven content: chemicals, reactions, equipment, layout and
## simulation constants. Created once by Main and passed to the systems that need it.
## Adding a chemical, reaction or equipment item means adding a JSON file; no code changes.

const CHEMICALS_DIR := "res://data/chemicals"
const GENERATED_CHEMICAL_SERIES_PATH := "res://data/generated/chemical_series_1000.json"
const REACTIONS_DIR := "res://data/reactions"
const NO_REACTION_PATH := "res://data/no_reaction/no_reaction_pairs.json"
## Output of tools/generate_reactions.py (rule-based, sourced; see docs/REACTION_COVERAGE.md).
const GENERATED_CHEMICALS_PATH := "res://data/generated/generated_chemicals.json"
const GENERATED_REACTIONS_PATH := "res://data/generated/generated_reactions.json"
const GENERATED_NO_REACTION_PATH := "res://data/generated/generated_no_reaction.json"
const REACTION_REGISTRY_PATH := "res://data/reaction_registry_v3.json"
const EQUIPMENT_DIR := "res://data/equipment"
const ELEMENTS_PATH := "res://data/elements/elements.json"
const COMPOUNDS_DIR := "res://data/compounds"
const CONSTANTS_PATH := "res://data/simulation/simulation_constants.json"
const GALVANIC_PATH := "res://data/electrochemistry/galvanic_couples.json"
const LAYOUT_PATH := "res://data/lab/layout.json"
const BINARY_SYSTEMS_PATH := "res://data/materials/binary_systems.json"

var chemicals: Dictionary = {}
var reactions: Dictionary = {}
## Curated "these two do not react" statements (data/no_reaction): [{id, participants, text, explanation, ...}].
var no_reaction_pairs: Array = []
## Reaction ids that came from the generated bundle (registered automatically, enabled by type).
var generated_reaction_ids: Array[String] = []
## Bumped every time the reaction or no-reaction data is (re)built; engine caches compare it.
var content_revision: int = 0
## chemical_id -> reaction ids that list it as a reactant (or solute); lets the engine skip reactions
## whose substances are not in a vessel. Reactions without a reactant list are in `unindexed_reaction_ids`.
var reactant_index: Dictionary = {}
var unindexed_reaction_ids: Array[String] = []
## chemical_id -> indexes into no_reaction_pairs that mention it.
var no_reaction_index: Dictionary = {}
var reaction_registry: ReactionRegistryV3
var equipment: Dictionary = {}
var constants: Dictionary = {}
## Reference data: ElementDefinition by symbol, and by atomic number; CompoundDefinition by id.
var elements: Dictionary = {}
var elements_by_number: Dictionary = {}
var element_catalog: Dictionary = {}
var compounds: Dictionary = {}
var layout: LabLayout = null
## Galvanic cell physics (standard potentials, salts); built from GALVANIC_PATH.
var galvanic: GalvanicCell = null
## ThermalProfile by family root id (one entry per substance family, not per phase id).
var thermal_families: Dictionary = {}
## BinaryMeltSystem list from data/materials/binary_systems.json.
var binary_systems: Array = []
## Human-readable problems found while loading. Empty when everything loaded cleanly.
var errors: PackedStringArray = []

var _dissolution_by_solute: Dictionary = {}


func load_all() -> void:
	errors.clear()
	chemicals.clear()
	reactions.clear()
	no_reaction_pairs.clear()
	equipment.clear()
	_dissolution_by_solute.clear()
	reaction_registry = null
	elements.clear()
	elements_by_number.clear()
	element_catalog.clear()
	compounds.clear()
	thermal_families.clear()
	binary_systems.clear()
	constants = JsonDataLoader.load_dictionary(CONSTANTS_PATH).get("values", {})
	layout = LabLayout.from_dictionary(JsonDataLoader.load_dictionary(LAYOUT_PATH))
	for path in JsonDataLoader.list_json_files(CHEMICALS_DIR):
		var chemical := ChemicalDefinition.from_dictionary(JsonDataLoader.load_dictionary(path))
		_register(chemicals, chemical, path)
	_load_generated_chemicals()
	_load_generated_chemical_series()
	for path in JsonDataLoader.list_json_files(EQUIPMENT_DIR):
		var item := EquipmentDefinition.from_dictionary(JsonDataLoader.load_dictionary(path))
		_register(equipment, item, path)
	for path in JsonDataLoader.list_json_files(REACTIONS_DIR):
		# Older builds briefly stored registry metadata beside reaction definitions. Ignore it:
		# this folder is reserved for actual ReactionDefinition JSON files.
		if path.get_file() == "reaction_registry.json":
			continue
		var reaction := ReactionDefinition.from_dictionary(JsonDataLoader.load_dictionary(path))
		_register(reactions, reaction, path)
	_load_generated_reactions()
	_build_reaction_indexes()
	_load_no_reaction_pairs()
	_load_reference_data()
	_resolve_thermal_profiles()
	_load_binary_systems()
	_load_galvanic()
	for reaction_id in reactions.keys():
		var reaction: ReactionDefinition = reactions[reaction_id]
		if reaction.type == "dissolution":
			_dissolution_by_solute[reaction.solute] = reaction
			if not chemicals.has(reaction.solute):
				errors.append("Reaction '%s' refers to unknown chemical '%s'." % [reaction.id, reaction.solute])
		_validate_reaction_metadata(reaction)

	reaction_registry = ReactionRegistryV3.new()
	var registry_data := JsonDataLoader.load_dictionary(REACTION_REGISTRY_PATH)
	_add_generated_registry_entries(registry_data)
	var registry_errors: PackedStringArray = reaction_registry.load_from_dictionary(registry_data, reactions)
	for registry_error in registry_errors:
		errors.append("Reaction Registry: %s" % registry_error)

	element_catalog = ElementCatalog.build_index(elements_by_number)


## Thermal decomposition / dehydration reactions whose reactant is this chemical. The Inspector uses this
## to tell the student what the material does when heated, straight from the reaction data.
func heating_reactions_for(chemical_id: String) -> Array:
	var found: Array = []
	for reaction_id in reactions.keys():
		var reaction: ReactionDefinition = reactions[reaction_id]
		if reaction.type != "thermal_decomposition":
			continue
		for reactant_value in reaction.reactants:
			if str((reactant_value as Dictionary).get("chemical_id", "")) == chemical_id:
				found.append(reaction)
				break
	return found


## Lowest vessel temperature a reaction needs (from its temperature condition), or NAN.
static func onset_temperature_c(reaction: ReactionDefinition) -> float:
	for condition_value in reaction.conditions:
		var condition: Dictionary = condition_value
		if str(condition.get("type", "")) == "temperature" and condition.has("min"):
			return float(condition["min"])
	return NAN


## Loads the explicit no-reaction statements and refuses any that are malformed, that name an unknown
## chemical, or that contradict an enabled reaction (a pair is a contradiction when every reactant of a
## reaction is among its participants).
func _load_no_reaction_pairs() -> void:
	content_revision += 1
	no_reaction_pairs.clear()
	no_reaction_index.clear()
	var seen := {}
	for path in [NO_REACTION_PATH, GENERATED_NO_REACTION_PATH]:
		var data := JsonDataLoader.load_dictionary(path)
		for entry_value in data.get("entries", []):
			if typeof(entry_value) != TYPE_DICTIONARY:
				errors.append("No-reaction entry is not an object.")
				continue
			var entry: Dictionary = entry_value
			var entry_id := str(entry.get("id", ""))
			var participants: Array = entry.get("participants", [])
			if entry_id.is_empty() or seen.has(entry_id) or participants.size() < 2 \
					or str(entry.get("text", "")).is_empty() or str(entry.get("source", "")).is_empty():
				errors.append("No-reaction entry '%s' is incomplete or duplicated (needs id, 2+ participants, text, source)." % entry_id)
				continue
			seen[entry_id] = true
			var valid := true
			for participant in participants:
				if not chemicals.has(str(participant)):
					errors.append("No-reaction entry '%s' refers to unknown chemical '%s'." % [entry_id, str(participant)])
					valid = false
			if not valid:
				continue
			# A claim of "no reaction" must never cover all reactants of a reaction. Only reactions that
			# mention one of the participants can, so look those up through the index.
			var contradiction := ""
			var checked := {}
			for participant in participants:
				for reaction_id in reactant_index.get(str(participant), []):
					if checked.has(reaction_id):
						continue
					checked[reaction_id] = true
					var reaction: ReactionDefinition = reactions[reaction_id]
					# Electrolysis needs a powered cell, so mixing alone never triggers it.
					var covered := not reaction.reactants.is_empty() and reaction.type != "electrolysis"
					for reactant_value in reaction.reactants:
						var reactant_id := str((reactant_value as Dictionary).get("chemical_id", ""))
						if reactant_id.is_empty() or not participants.has(reactant_id):
							covered = false
							break
					if covered:
						contradiction = reaction_id
						break
				if contradiction != "":
					break
			if contradiction != "":
				errors.append("No-reaction entry '%s' contradicts reaction '%s'." % [entry_id, contradiction])
				continue
			no_reaction_pairs.append(entry)
			for participant in participants:
				var list: Array = no_reaction_index.get(str(participant), [])
				list.append(no_reaction_pairs.size() - 1)
				no_reaction_index[str(participant)] = list


## Generated materials (solutions, products, metals, oxides) the rule-based reactions need. They load before
## the hand-written solution series so the correct 0.1 mol/L definitions (with a concentration) win.
func _load_generated_chemicals() -> void:
	var data := JsonDataLoader.load_dictionary(GENERATED_CHEMICALS_PATH)
	for entry in data.get("chemicals", []):
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var chemical := ChemicalDefinition.from_dictionary(entry)
		_register(chemicals, chemical, GENERATED_CHEMICALS_PATH)


func _load_generated_reactions() -> void:
	generated_reaction_ids.clear()
	var data := JsonDataLoader.load_dictionary(GENERATED_REACTIONS_PATH)
	for entry in data.get("reactions", []):
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var reaction := ReactionDefinition.from_dictionary(entry)
		if reaction == null:
			errors.append("Could not load a generated reaction.")
			continue
		var before := reactions.size()
		_register(reactions, reaction, GENERATED_REACTIONS_PATH)
		if reactions.size() > before:
			generated_reaction_ids.append(reaction.id)


## Generated reactions are registered automatically with the handler for their type.
func _add_generated_registry_entries(registry_data: Dictionary) -> void:
	var handler_for_type := {}
	var handlers: Dictionary = registry_data.get("handlers", {})
	for handler_id in handlers.keys():
		var handler: Dictionary = handlers[handler_id]
		if bool(handler.get("enabled", false)):
			handler_for_type[str(handler.get("reaction_type", ""))] = str(handler_id)
	var entries: Array = registry_data.get("reactions", [])
	for reaction_id in generated_reaction_ids:
		var reaction: ReactionDefinition = reactions[reaction_id]
		if not handler_for_type.has(reaction.type):
			errors.append("Generated reaction '%s' has type '%s' with no enabled handler." % [reaction_id, reaction.type])
			continue
		entries.append({"id": reaction_id, "handler_id": handler_for_type[reaction.type], "enabled": true,
			"safety_scope": "virtual_only_classroom_model", "generated": true})
	registry_data["reactions"] = entries


func _build_reaction_indexes() -> void:
	content_revision += 1
	reactant_index.clear()
	unindexed_reaction_ids.clear()
	for reaction_id in reactions.keys():
		var reaction: ReactionDefinition = reactions[reaction_id]
		var keys: Array[String] = []
		for reactant_value in reaction.reactants:
			if typeof(reactant_value) == TYPE_DICTIONARY:
				var chemical_id := str((reactant_value as Dictionary).get("chemical_id", ""))
				if not chemical_id.is_empty() and not keys.has(chemical_id):
					keys.append(chemical_id)
		if keys.is_empty() and not reaction.solute.is_empty():
			keys.append(reaction.solute)
		if keys.is_empty():
			unindexed_reaction_ids.append(str(reaction_id))
			continue
		for chemical_id in keys:
			var list: Array = reactant_index.get(chemical_id, [])
			list.append(str(reaction_id))
			reactant_index[chemical_id] = list


## Expands a generated bulk JSON series into actual playable chemical definitions.
## The file stays compact, but the loaded content becomes part of the simulation database.
func _load_generated_chemical_series() -> void:
	var series := JsonDataLoader.load_dictionary(GENERATED_CHEMICAL_SERIES_PATH)
	if series.is_empty():
		return
	var bases: Array = series.get("bases", [])
	var concentrations: Array = series.get("concentrations", [])
	if bases.is_empty() or concentrations.is_empty():
		errors.append("Generated chemical series file is missing bases or concentrations.")
		return
	var generated_count := 0
	for base_value in bases:
		if typeof(base_value) != TYPE_DICTIONARY:
			continue
		var base: Dictionary = base_value
		var base_id := str(base.get("id", "")).strip_edges()
		if base_id.is_empty():
			continue
		var base_name := str(base.get("name", base_id))
		var base_formula := str(base.get("formula", ""))
		var base_formula_display := str(base.get("formula_display", base_formula))
		var category := str(base.get("category", "classroom solution series"))
		for concentration_value in concentrations:
			var concentration := float(concentration_value)
			var concentration_token := _concentration_token(concentration)
			var generated_id := "%s_%s" % [base_id, concentration_token]
			if chemicals.has(generated_id):
				continue
			var display_concentration := _format_concentration_label(concentration)
			var payload := {
				"id": generated_id,
				"name": "%s, %s mol/L" % [base_name, display_concentration],
				"short_name": base_name,
				"formula": base_formula,
				"formula_display": base_formula_display,
				"state": "liquid",
				"category": category,
				"color": [0.96, 0.98, 1.0, 0.35],
				"solution_color": [0.85, 0.92, 1.0, 0.48],
				"density_g_ml": {
					"value": 1.0,
					"unit": "g/mL",
					"status": "derived",
					"source": "Generated classroom solution series."
				},
				"is_aqueous_solvent": true,
				"label_lines": [base_name, "%s mol/L" % display_concentration],
				"safety": {
					"status": "unverified_reference",
					"summary": "Generated classroom solution for simulation and catalog breadth.",
					"storage": "Model-only classroom solution series.",
					"source": "Auto-generated educational content."
				},
				"display": {
					"summary": "%s at %s mol/L generated for classroom use." % [base_name, display_concentration]
				},
				"simulation": {
					"enabled": true,
					"role": "classroom_reagent",
					"scope": "generated classroom solution series",
					"library": false
				}
			}
			var chemical := ChemicalDefinition.from_dictionary(payload)
			_register(chemicals, chemical, GENERATED_CHEMICAL_SERIES_PATH + "#" + generated_id)
			generated_count += 1
	if generated_count < bases.size() * concentrations.size():
		errors.append("Generated chemical series produced %d entries, expected %d." % [generated_count, bases.size() * concentrations.size()])


## Validates the forward-compatible participant schema without executing it. A future
## reaction handler must still opt in by type and pass its own condition/safety checks.
func _validate_reaction_metadata(reaction: ReactionDefinition) -> void:
	for participant_group in [
		{"name": "reactants", "entries": reaction.reactants},
		{"name": "products", "entries": reaction.products},
	]:
		var entries: Variant = participant_group["entries"]
		if typeof(entries) != TYPE_ARRAY:
			errors.append("Reaction '%s' has invalid %s metadata." % [reaction.id, participant_group["name"]])
			continue
		for participant_value in entries:
			if typeof(participant_value) != TYPE_DICTIONARY:
				errors.append("Reaction '%s' contains an invalid participant." % reaction.id)
				continue
			var participant: Dictionary = participant_value
			var coefficient: Variant = participant.get("coefficient", 1)
			if (typeof(coefficient) != TYPE_INT and typeof(coefficient) != TYPE_FLOAT) \
					or not is_finite(float(coefficient)) or float(coefficient) <= 0.0:
				errors.append("Reaction '%s' has an invalid participant coefficient." % reaction.id)
			var chemical_id := str(participant.get("chemical_id", ""))
			var element_symbol := str(participant.get("reference_element_symbol", ""))
			if chemical_id.is_empty() and element_symbol.is_empty():
				errors.append("Reaction '%s' participant must name a chemical or reference element." % reaction.id)
			if not chemical_id.is_empty() and get_chemical(chemical_id) == null:
				errors.append("Reaction '%s' refers to unknown chemical '%s'." % [reaction.id, chemical_id])
			elif not chemical_id.is_empty() and str(participant_group["name"]) == "products":
				# The executor refuses (silently) a product whose chemical state does not fit its phase
				# (reactants are exempt: a molten metal is a liquid-phase reactant with a solid chemical):
				# a dissolved solute is held by mass, so its chemical must be a "solid" (D-035).
				var expected_state: String = {"gas": "gas", "liquid": "liquid", "solid": "solid", "dissolved": "solid"}.get(str(participant.get("phase", "")), "")
				var actual_state: String = get_chemical(chemical_id).state
				if not expected_state.is_empty() and actual_state != expected_state:
					errors.append("Reaction '%s' uses '%s' as %s, but that chemical's state is '%s' (expected '%s')." % [reaction.id, chemical_id, str(participant.get("phase", "")), actual_state, expected_state])
			if not element_symbol.is_empty() and get_element(element_symbol) == null:
				errors.append("Reaction '%s' refers to unknown reference element '%s'." % [reaction.id, element_symbol])
	_validate_observable(reaction)
	if reaction.type == "visual_demo" and (not reaction.virtual_only or reaction.safety_status != "virtual_observation_only"):
		errors.append("Visual demo '%s' must be marked virtual-only and observation-only." % reaction.id)


## Observable block rules (docs/OBSERVABLE_EFFECTS.md): known keys only, sources required, the gas and
## precipitate must be real products, and the heat claim must agree with the sign of the enthalpy.
## Missing observables for reactions that need them are reported by tests/run_observable_tests.gd.
func _validate_observable(reaction: ReactionDefinition) -> void:
	var obs := reaction.observable
	if obs.is_empty():
		return
	const KNOWN := ["gas", "precipitate", "colour_change", "heat", "light", "flame", "smoke", "odour", "sources"]
	for key in obs.keys():
		if not KNOWN.has(str(key)):
			errors.append("Reaction '%s' observable has unknown key '%s'." % [reaction.id, key])
	var sources: Variant = obs.get("sources", [])
	if typeof(sources) != TYPE_ARRAY or (sources as Array).is_empty():
		errors.append("Reaction '%s' observable needs a non-empty 'sources' list." % reaction.id)
	var product_ids: Array = []
	for participant in reaction.products:
		if typeof(participant) == TYPE_DICTIONARY:
			product_ids.append(str((participant as Dictionary).get("chemical_id", "")))
	for aspect in ["gas", "precipitate"]:
		if not obs.has(aspect):
			continue
		var block: Variant = obs[aspect]
		if typeof(block) != TYPE_DICTIONARY:
			errors.append("Reaction '%s' observable.%s must be an object." % [reaction.id, aspect])
			continue
		var chemical_id := str((block as Dictionary).get("chemical_id", ""))
		if chemical_id.is_empty() or not product_ids.has(chemical_id):
			errors.append("Reaction '%s' observable.%s chemical '%s' is not one of its products." % [reaction.id, aspect, chemical_id])
		for field in (["name", "formula", "colour", "odour"] if aspect == "gas" else ["colour", "kind"]):
			if str((block as Dictionary).get(field, "")).is_empty():
				errors.append("Reaction '%s' observable.%s needs '%s'." % [reaction.id, aspect, field])
	if obs.has("colour_change"):
		var change: Variant = obs["colour_change"]
		if typeof(change) != TYPE_DICTIONARY or not (change as Dictionary).has("from_name") or not (change as Dictionary).has("to_name") \
				or not (change as Dictionary).has("to_colour"):
			errors.append("Reaction '%s' observable.colour_change needs from_name, to_name and to_colour." % reaction.id)
	if obs.has("odour") and (typeof(obs["odour"]) != TYPE_DICTIONARY or str((obs["odour"] as Dictionary).get("description", "")).is_empty()):
		errors.append("Reaction '%s' observable.odour needs a description." % reaction.id)
	var heat := str(obs.get("heat", ""))
	if not heat.is_empty():
		if not ["exothermic", "endothermic"].has(heat):
			errors.append("Reaction '%s' observable.heat must be exothermic or endothermic." % reaction.id)
		elif heat == "exothermic" and reaction.enthalpy_kj_per_mol > 0.0:
			errors.append("Reaction '%s' claims exothermic but enthalpy is %+.1f kJ/mol." % [reaction.id, reaction.enthalpy_kj_per_mol])
		elif heat == "endothermic" and reaction.enthalpy_kj_per_mol < 0.0:
			errors.append("Reaction '%s' claims endothermic but enthalpy is %+.1f kJ/mol." % [reaction.id, reaction.enthalpy_kj_per_mol])


func _load_reference_data() -> void:
	var element_file := JsonDataLoader.load_dictionary(ELEMENTS_PATH)
	for entry in element_file.get("elements", []):
		var element := ElementDefinition.from_dictionary(entry)
		_register(elements, element, ELEMENTS_PATH)
		if element != null:
			elements_by_number[element.atomic_number] = element
	for path in JsonDataLoader.list_json_files(COMPOUNDS_DIR):
		var compound := CompoundDefinition.from_dictionary(JsonDataLoader.load_dictionary(path))
		_register(compounds, compound, path)
		if compound != null and not compound.simulation_chemical_id.is_empty() and not chemicals.has(compound.simulation_chemical_id):
			errors.append("Compound '%s' refers to unknown chemical '%s'." % [compound.id, compound.simulation_chemical_id])


## Completes thermal profiles after chemicals and compounds are loaded: fills a missing molar
## mass from the compound record, links the phase members of a family (ice, water vapour) to the
## root profile, and indexes the families. Problems are appended to errors.
func _resolve_thermal_profiles() -> void:
	for chemical_id in chemicals.keys():
		var chemical: ChemicalDefinition = chemicals[chemical_id]
		# Members of a family ("ice") only link to the root's profile; they are never roots.
		if chemical.thermal == null or not chemical.thermal_family_id.is_empty():
			continue
		if not is_finite(chemical.thermal.molar_mass_g_mol):
			chemical.thermal.molar_mass_g_mol = molar_mass_g_mol(str(chemical_id))
		thermal_families[chemical.id] = chemical.thermal
		for member_id in chemical.thermal.member_ids():
			var member := get_chemical(str(member_id))
			if member == null:
				errors.append("Thermal profile of '%s' names unknown phase chemical '%s'." % [chemical.id, member_id])
			elif member.id != chemical.id:
				if member.thermal_family_id != chemical.id:
					errors.append("Chemical '%s' is a phase of '%s' but does not declare thermal.family." % [member.id, chemical.id])
				member.thermal = chemical.thermal
	for chemical_id in chemicals.keys():
		var chemical: ChemicalDefinition = chemicals[chemical_id]
		if not chemical.thermal_family_id.is_empty() and not thermal_families.has(chemical.thermal_family_id):
			errors.append("Chemical '%s' declares thermal family '%s', which has no thermal profile." % [chemical.id, chemical.thermal_family_id])


func _load_galvanic() -> void:
	galvanic = GalvanicCell.new(self, JsonDataLoader.load_dictionary(GALVANIC_PATH))
	for problem in galvanic.validate():
		errors.append(problem)


func _load_binary_systems() -> void:
	var file := JsonDataLoader.load_dictionary(BINARY_SYSTEMS_PATH)
	for entry in file.get("systems", []):
		if typeof(entry) != TYPE_DICTIONARY:
			errors.append("Binary systems file contains a non-dictionary entry.")
			continue
		var problems: Array = []
		var system := BinaryMeltSystem.from_dictionary(entry, self, problems)
		for problem in problems:
			errors.append("Binary systems: %s" % str(problem))
		if system != null:
			binary_systems.append(system)


## Molar mass in g/mol of a chemical: its own value, else its compound record, else NAN.
func molar_mass_g_mol(chemical_id: String) -> float:
	var chemical := get_chemical(chemical_id)
	if chemical != null and is_finite(chemical.molar_mass_g_mol) and chemical.molar_mass_g_mol > 0.0:
		return chemical.molar_mass_g_mol
	var compound := get_compound(chemical_id)
	if compound != null and is_finite(compound.molar_mass_g_mol) and compound.molar_mass_g_mol > 0.0:
		return compound.molar_mass_g_mol
	return NAN


## Density (g/mL) used to convert between the millilitres of a liquid ledger entry and grams.
## A substance whose molten phase differs from its solid (metals) names it in its thermal profile.
func liquid_density_g_ml(chemical_id: String) -> float:
	var chemical := get_chemical(chemical_id)
	if chemical == null:
		return 1.0
	if chemical.thermal != null and is_finite(chemical.thermal.density_liquid_g_ml) and chemical.thermal.density_liquid_g_ml > 0.0 \
			and chemical.thermal.id_for_phase("liquid") == chemical.id:
		return chemical.thermal.density_liquid_g_ml
	return chemical.density_g_ml


func get_element(symbol: String) -> ElementDefinition:
	return elements.get(symbol) as ElementDefinition


func get_element_by_number(atomic_number: int) -> ElementDefinition:
	return elements_by_number.get(atomic_number) as ElementDefinition


func get_element_card(symbol: String) -> Dictionary:
	return (element_catalog.get("by_symbol", {}) as Dictionary).get(symbol, {}) as Dictionary


func get_element_card_by_number(atomic_number: int) -> Dictionary:
	return (element_catalog.get("by_number", {}) as Dictionary).get(atomic_number, {}) as Dictionary


func get_element_cards() -> Array:
	return element_catalog.get("list", []) as Array


func get_compound(compound_id: String) -> CompoundDefinition:
	return compounds.get(compound_id) as CompoundDefinition


func get_chemical(chemical_id: String) -> ChemicalDefinition:
	return chemicals.get(chemical_id) as ChemicalDefinition


## Ids of the substances the Library offers, in a stable order (category, then name).
func library_reagents() -> Array:
	return _reagents_in_tier("core")


## Reagents that are usable but not listed by default (the rule-generated solutions): found by search.
func extended_library_reagents() -> Array:
	return _reagents_in_tier("extended")


func _reagents_in_tier(tier: String) -> Array:
	var result: Array = []
	for chemical_id in chemicals.keys():
		var chemical := chemicals[chemical_id] as ChemicalDefinition
		if chemical != null and chemical.is_library_reagent() and chemical.library_tier == tier:
			result.append(chemical)
	result.sort_custom(func(a: ChemicalDefinition, b: ChemicalDefinition) -> bool:
		if a.category != b.category:
			return a.category < b.category
		return a.display_name < b.display_name)
	return result


func is_library_reagent(chemical_id: String) -> bool:
	var chemical := get_chemical(chemical_id)
	return chemical != null and chemical.is_library_reagent()


func get_equipment(equipment_id: String) -> EquipmentDefinition:
	return equipment.get(equipment_id) as EquipmentDefinition


## The dissolution reaction for a solid substance, or null when none is defined.
func find_dissolution(solute_id: String) -> ReactionDefinition:
	var reaction := _dissolution_by_solute.get(solute_id) as ReactionDefinition
	if reaction == null:
		return null
	if reaction_registry != null and reaction_registry.has_reaction(reaction.id) and not reaction_registry.is_enabled(reaction.id):
		return null
	return reaction


## The first reaction of a type (for example "neutralisation"), or null.
func first_reaction_of_type(type: String) -> ReactionDefinition:
	for reaction_id in reactions.keys():
		var reaction: ReactionDefinition = reactions[reaction_id]
		if reaction.type == type:
			return reaction
	return null


## The first enabled reaction of a type (for example "boiling"), or null.
func first_enabled_reaction_of_type(type: String) -> ReactionDefinition:
	var reaction_ids := enabled_reaction_ids_of_type(type)
	if reaction_ids.is_empty():
		return null
	return reactions.get(reaction_ids[0]) as ReactionDefinition


## All reaction ids of a specific type, sorted by id for deterministic lookup.
func reaction_ids_of_type(type: String) -> Array[String]:
	var result: Array[String] = []
	for reaction_id_value in reactions.keys():
		var reaction_id := str(reaction_id_value)
		var reaction: ReactionDefinition = reactions[reaction_id]
		if reaction != null and reaction.type == type:
			result.append(reaction_id)
	result.sort()
	return result


## Enabled reaction ids of a specific type, sorted by id for deterministic lookup.
func enabled_reaction_ids_of_type(type: String) -> Array[String]:
	if reaction_registry != null:
		return reaction_registry.get_enabled_reaction_ids_by_type(type)
	var result: Array[String] = []
	for reaction_id in reaction_ids_of_type(type):
		result.append(reaction_id)
	return result


func constant(key: String, fallback: float) -> float:
	return float(constants.get(key, fallback))


func _register(target: Dictionary, item: Object, path: String) -> void:
	if item == null:
		errors.append("Could not load %s" % path)
		return
	var item_id: String = item.id
	if target.has(item_id):
		errors.append("Duplicate id '%s' in %s" % [item_id, path])
		return
	target[item_id] = item


static func _concentration_token(concentration: float) -> String:
	var token := "%0.3f" % concentration
	while token.ends_with("0"):
		token = token.substr(0, token.length() - 1)
	if token.ends_with("."):
		token = token.substr(0, token.length() - 1)
	return token.replace(".", "_")


static func _format_concentration_label(concentration: float) -> String:
	var label := "%0.3f" % concentration
	while label.ends_with("0"):
		label = label.substr(0, label.length() - 1)
	if label.ends_with("."):
		label = label.substr(0, label.length() - 1)
	return label