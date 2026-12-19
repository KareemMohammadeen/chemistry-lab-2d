extends Node
## Headless tests for the rule-generated reaction bundle (tools/generate_reactions.py): classic school
## experiments run end to end through the engine, explicit no-reaction notes, the extended Library
## shelf, and the per-step cost of having ~800 reactions loaded.
## Run: godot --headless --path . res://tests/run_generated_reaction_tests.tscn

var _db: ContentDatabase
var _checks := 0
var _failures := 0


func _ready() -> void:
	var started := Time.get_ticks_msec()
	_db = ContentDatabase.new()
	_db.load_all()
	var load_ms := Time.get_ticks_msec() - started
	print("content load: %d ms, %d reactions (%d generated), %d no-reaction pairs" % [load_ms, _db.reactions.size(), _db.generated_reaction_ids.size(), _db.no_reaction_pairs.size()])
	_check(_db.errors.is_empty(), "content loads without errors: %s" % str(_db.errors.slice(0, 5)))
	_check(_db.generated_reaction_ids.size() >= 650, "at least 650 generated reactions are loaded (700 before the final review removed impossible 0.1 M Ca(OH)2 and AgOAc solutions) (%d)" % _db.generated_reaction_ids.size())
	_check(_db.no_reaction_pairs.size() >= 1400, "at least 1400 explicit no-reaction pairs are loaded (1500 before that review) (%d)" % _db.no_reaction_pairs.size())
	_check(load_ms < 8000, "loading all content stays under 8 s (%d ms)" % load_ms)
	_test_classic_experiments()
	_test_curated_gap_reactions()
	_test_amphoteric_hydroxides()
	_test_gas_smoke()
	_test_halogen_displacement()
	_test_copper_ammonia()
	_test_presence_cache()
	_test_starch_iodine()
	_test_halogen_chain()
	_test_redox()
	_test_no_reaction_notes()
	_test_library_shelves()
	_test_step_cost()
	print("%d check(s), %d failure(s)" % [_checks, _failures])
	get_tree().quit(1 if _failures > 0 else 0)


func _vessel(liquids: Dictionary, solids: Dictionary = {}, temperature_c: float = 22.0) -> VesselState:
	var vessel := VesselState.new()
	vessel.capacity_ml = 250.0
	vessel.temperature_c = temperature_c
	for id in liquids.keys():
		vessel.add_liquid(id, float(liquids[id]))
	for id in solids.keys():
		vessel.add_solid(id, float(solids[id]))
	return vessel


func _run(vessel: VesselState, seconds: float, sim: LabSimulation) -> String:
	var text := ""
	var steps := int(seconds / 0.5)
	for i in range(steps):
		for event in sim.engine.step_vessel(vessel, 0.5, 30.0):
			text += str(event.get("text", "")) + " | " + str(event.get("explanation", "")) + "\n"
	return text


func _test_classic_experiments() -> void:
	print("-- classic school experiments")
	var sim := LabSimulation.new(_db)
	var cases := [
		["silver nitrate + sodium chloride", {"silver_nitrate_0_1m": 20.0, "sodium_chloride_0_1m": 20.0}, {}, "white precipitate", "silver_chloride"],
		["lead nitrate + potassium iodide", {"lead_ii_nitrate_0_1m": 20.0, "potassium_iodide_0_1m": 40.0}, {}, "yellow", "lead_ii_iodide"],
		["barium chloride + sodium sulfate", {"barium_chloride_0_1m": 20.0, "sodium_sulfate_0_1m": 20.0}, {}, "white precipitate", "barium_sulfate"],
		["iron(III) chloride + sodium hydroxide", {"iron_iii_chloride_0_1m": 20.0, "sodium_hydroxide_0_1m": 60.0}, {}, "red-brown", "iron_iii_hydroxide"],
		["copper sulfate solution + sodium hydroxide", {"copper_ii_sulfate_0_1m": 20.0, "sodium_hydroxide_0_1m": 40.0}, {}, "light blue", "copper_ii_hydroxide"]]
	for case in cases:
		var vessel := _vessel(case[1])
		var text := _run(vessel, 20.0, sim)
		_check(text.contains(str(case[3])), "%s: the log says '%s'" % [case[0], case[3]])
		_check(float(vessel.solids.get(str(case[4]), 0.0)) > 0.0, "%s: solid %s has formed" % [case[0], case[4]])
	# zinc in copper sulfate: copper deposit, solution warms, ledger conserves the metals
	var zinc_vessel := _vessel({"copper_ii_sulfate_0_1m": 50.0}, {"zinc": 0.5})
	var before := zinc_vessel.temperature_c
	var zinc_text := _run(zinc_vessel, 300.0, sim)
	_check(float(zinc_vessel.solids.get("copper", 0.0)) > 0.0, "zinc displaces copper: copper metal forms")
	_check(zinc_vessel.temperature_c > before, "the displacement releases heat (%.2f C -> %.2f C)" % [before, zinc_vessel.temperature_c])
	_check(zinc_text.contains("reddish-brown"), "the reddish-brown copper deposit is announced")
	# ammonium chloride + sodium hydroxide: ammonia only when warmed
	var cold := _vessel({"ammonium_chloride_0_1m": 20.0, "sodium_hydroxide_0_1m": 20.0})
	var cold_text := _run(cold, 10.0, sim)
	_check(not cold_text.contains("Ammonia"), "no ammonia is announced at room temperature")
	var warm := _vessel({"ammonium_chloride_0_1m": 20.0, "sodium_hydroxide_0_1m": 20.0}, {}, 60.0)
	var warm_text := _run(warm, 20.0, sim)
	_check(warm_text.contains("Ammonia") and warm_text.contains("litmus"), "warming releases ammonia, with its damp-litmus test")
	_check(warm_text.contains("never sniff"), "the ammonia odour note warns never to sniff")
	# oxide + acid needs warming
	var oxide_cold := _vessel({"sulfuric_acid_0_1m": 30.0}, {"copper_ii_oxide": 0.2})
	_run(oxide_cold, 20.0, sim)
	_check(float(oxide_cold.solids.get("copper_ii_oxide", 0.0)) > 0.19, "copper(II) oxide does not dissolve in cold dilute sulfuric acid")
	var oxide_hot := _vessel({"sulfuric_acid_0_1m": 30.0}, {"copper_ii_oxide": 0.2}, 70.0)
	var oxide_text := _run(oxide_hot, 120.0, sim)
	_check(float(oxide_hot.solids.get("copper_ii_oxide", 0.0)) < 0.19 and oxide_text.contains("blue solution"), "warm acid dissolves copper(II) oxide to a blue solution")


func _test_curated_gap_reactions() -> void:
	print("-- curated gap-filling reactions (citric acid, tin, KCl)")
	var sim := LabSimulation.new(_db)
	# citric acid + baking soda: nothing while dry, fizz and CO2 once water is added
	var dry := _vessel({}, {"citric_acid": 1.92, "sodium_bicarbonate": 2.52})
	_run(dry, 10.0, sim)
	_check(float(dry.solids.get("citric_acid", 0.0)) > 1.9, "dry citric acid and baking soda do not react")
	var wet := _vessel({"water": 50.0}, {"citric_acid": 1.92, "sodium_bicarbonate": 2.52})
	var wet_text := _run(wet, 20.0, sim)
	_check(wet_text.to_lower().contains("carbon dioxide gas"), "citric acid + baking soda in water announces carbon dioxide")
	_check(float(wet.solids.get("citric_acid", 0.0)) < 1.0, "citric acid is consumed once water is present")
	_check(float(wet.dissolved.get("sodium_citrate", 0.0)) > 0.0, "sodium citrate forms")
	# tin + hydrochloric acid: slow, so it needs warming
	var tin_cold := _vessel({"hydrochloric_acid_0_1m": 50.0}, {"tin": 2.0})
	_run(tin_cold, 20.0, sim)
	_check(float(tin_cold.solids.get("tin", 0.0)) > 1.99, "tin does not react with cold dilute acid")
	var tin_warm := _vessel({"hydrochloric_acid_0_1m": 50.0}, {"tin": 2.0}, 70.0)
	var tin_text := _run(tin_warm, 60.0, sim)
	_check(float(tin_warm.dissolved.get("tin_ii_chloride", 0.0)) > 0.0 and tin_text.contains("Hydrogen"), "warm acid dissolves tin and announces hydrogen")
	# potassium chloride dissolves endothermically
	var kcl := _vessel({"water": 100.0}, {"potassium_chloride": 5.0})
	var kcl_before := kcl.temperature_c
	_run(kcl, 40.0, sim)
	_check(float(kcl.dissolved.get("potassium_chloride", 0.0)) > 4.9, "potassium chloride dissolves")
	_check(kcl.temperature_c < kcl_before - 1.0, "dissolving KCl cools the solution (%.2f C -> %.2f C)" % [kcl_before, kcl.temperature_c])


func _test_amphoteric_hydroxides() -> void:
	print("-- amphoteric hydroxides: precipitate with a little NaOH, dissolve in excess")
	var sim := LabSimulation.new(_db)
	for pair in [["aluminium_sulfate_0_1m", "aluminium_hydroxide", "sodium_tetrahydroxoaluminate", 3.0], ["zinc_sulfate_0_1m", "zinc_hydroxide", "sodium_tetrahydroxozincate", 2.0], ["lead_ii_nitrate_0_1m", "lead_ii_hydroxide", "sodium_tetrahydroxoplumbate", 2.0]]:
		var little := _vessel({pair[0]: 20.0, "sodium_hydroxide_0_1m": 20.0})
		_run(little, 60.0, sim)
		_check(float(little.solids.get(pair[1], 0.0)) > 0.0, "%s: a little NaOH leaves the hydroxide precipitate" % pair[1])
		var excess := _vessel({pair[0]: 20.0, "sodium_hydroxide_0_1m": 200.0})
		_run(excess, 240.0, sim)
		_check(float(excess.solids.get(pair[1], 0.0)) < float(little.solids.get(pair[1], 0.0)) * 0.1 and float(excess.dissolved.get(pair[2], 0.0)) > 0.0, "%s: excess NaOH redissolves it as the complex" % pair[1])


func _test_gas_smoke() -> void:
	print("-- NH3 gas + HCl gas: white smoke (solid NH4Cl)")
	var sim := LabSimulation.new(_db)
	var vessel := _vessel({})
	vessel.add_gas("ammonia", 0.002)
	vessel.add_gas("hydrogen_chloride_gas", 0.001)
	var text := _run(vessel, 120.0, sim)
	_check(float(vessel.solids.get("ammonium_chloride", 0.0)) > 0.0, "ammonium chloride solid forms")
	var nh4cl_mol := float(vessel.solids.get("ammonium_chloride", 0.0)) / sim.engine._molar_mass_g_mol("ammonium_chloride")
	_check(absf(nh4cl_mol - 0.001) < 1e-5, "1 mmol HCl gives 1 mmol NH4Cl (1 %% tolerance; got %.6f mol)" % nh4cl_mol)
	_check(float(vessel.gases.get("hydrogen_chloride_gas", 0.0)) < 1e-6, "the limiting HCl gas is used up")
	_check(absf(float(vessel.gases.get("ammonia", 0.0)) - 0.001) < 1e-5, "the excess ammonia remains (1 mmol, 1 % tolerance)")
	_check(text.to_lower().contains("smoke"), "the log mentions the white smoke")
	var alone := _vessel({})
	alone.add_gas("hydrogen_chloride_gas", 0.001)
	_run(alone, 10.0, sim)
	_check(alone.solids.is_empty(), "HCl gas alone does not make a solid")


func _test_halogen_displacement() -> void:
	_check(_db.get_chemical("bromine").state == "liquid" and absf(_db.get_chemical("bromine").boiling_point_c - 58.8) < 1e-6, "bromine is a liquid with boiling point 58.8 C, and still works as a dissolved product")
	print("-- halogen displacement: more reactive halogen displaces the less reactive one")
	var sim := LabSimulation.new(_db)
	# [halogen water, halide solution, free halogen made, mmol of the limiting reagent]
	for case in [["chlorine_water", "potassium_bromide_0_1m", "bromine"], ["chlorine_water", "potassium_iodide_0_1m", "iodine"], ["bromine_water", "potassium_iodide_0_1m", "iodine"]]:
		var vessel := _vessel({case[0]: 20.0, case[1]: 20.0})
		_run(vessel, 120.0, sim)
		var made := float(vessel.dissolved.get(case[2], 0.0)) / (_db.get_chemical(case[2]) as ChemicalDefinition).molar_mass_g_mol
		var halogen_mol := float((_db.get_chemical(case[0]) as ChemicalDefinition).concentration_mol_per_l) * 0.020
		var halide_mol := 0.1 * 0.020
		var expected := minf(halogen_mol, halide_mol / 2.0)
		_check(absf(made - expected) < expected * 0.02, "%s + %s makes %s in the right amount (%.5f vs %.5f mol)" % [case[0], case[1], case[2], made, expected])
		_check(float(vessel.liquids.get(case[0], 0.0)) < 0.5, "%s: the halogen water is used up" % case[0])
	# Non-stoichiometric mixes: either reagent can limit. Expected amounts come from the equation, not the engine.
	for mix in [["chlorine_water", 20.0, "potassium_bromide_0_1m", 40.0, "bromine", 0.001], ["chlorine_water", 40.0, "potassium_bromide_0_1m", 20.0, "bromine", 0.001]]:
		var limited := _vessel({mix[0]: mix[1], mix[2]: mix[3]})
		_run(limited, 200.0, sim)
		var made_mol := float(limited.dissolved.get(mix[4], 0.0)) / (_db.get_chemical(mix[4]) as ChemicalDefinition).molar_mass_g_mol
		_check(absf(made_mol - float(mix[5])) < 1e-5, "%.0f mL %s + %.0f mL %s makes %.4f mol %s (equation: %.4f)" % [mix[1], mix[0], mix[3], mix[2], made_mol, mix[4], mix[5]])
	for case in [["bromine_water", "potassium_chloride_0_1m"], ["chlorine_water", "potassium_chloride_0_1m"], ["bromine_water", "potassium_bromide_0_1m"]]:
		var vessel := _vessel({case[0]: 20.0, case[1]: 20.0})
		var text := _run(vessel, 60.0, sim)
		_check(vessel.dissolved.get("bromine", 0.0) == 0.0 and vessel.dissolved.get("iodine", 0.0) == 0.0, "%s + %s: no halogen is displaced" % case)
		_check(text.contains("No reaction"), "%s + %s: reported as no reaction" % case)


func _test_copper_ammonia() -> void:
	print("-- copper(II) + ammonia: pale blue precipitate, dark blue complex in excess")
	var sim := LabSimulation.new(_db)
	var little := _vessel({"copper_ii_sulfate_0_1m": 20.0, "ammonia_solution": 10.0})
	_run(little, 120.0, sim)
	var ppt := float(little.solids.get("copper_ii_hydroxide", 0.0))
	var made := ppt / (_db.get_chemical("copper_ii_hydroxide") as ChemicalDefinition).molar_mass_g_mol
	_check(absf(made - 0.0005) < 0.0005 * 0.05, "1 mmol NH3 precipitates 0.5 mmol Cu(OH)2 (%.5f mol)" % made)
	_check(float(little.dissolved.get("tetraamminecopper_ii_hydroxide", 0.0)) < 0.05 * ppt, "a little ammonia leaves the precipitate (almost no complex)")
	var excess := _vessel({"copper_ii_sulfate_0_1m": 20.0, "ammonia_solution": 200.0})
	_run(excess, 900.0, sim)
	_check(float(excess.dissolved.get("tetraamminecopper_ii_hydroxide", 0.0)) > 0.0, "excess ammonia makes the complex")
	_check(float(excess.solids.get("copper_ii_hydroxide", 0.0)) < ppt * 0.1, "the precipitate redissolves in excess ammonia")
	var acid := _vessel({"ammonia_solution": 20.0, "hydrochloric_acid_0_1m": 20.0})
	_run(acid, 60.0, sim)
	var ph := AcidBase.compute_ph(acid, _db)
	_check(not is_nan(ph) and ph > 6.5 and ph < 7.5, "equal moles of ammonia and HCl neutralise (pH %.2f)" % ph)
	var alone := _vessel({"ammonia_solution": 20.0})
	var alone_ph := AcidBase.compute_ph(alone, _db)
	_check(alone_ph > 10.8 and alone_ph < 11.4, "0.1 mol/L ammonia is a weak base, pH about 11.1 (%.2f)" % alone_ph)


func _test_presence_cache() -> void:
	print("-- the presence-keyed candidate cache follows the vessel contents")
	var sim := LabSimulation.new(_db)
	var vessel := _vessel({"hydrochloric_acid_0_1m": 20.0})
	_run(vessel, 5.0, sim)  # fills the cache for the 'acid only' presence set
	var before := AcidBase.compute_ph(vessel, _db)
	vessel.add_liquid("sodium_hydroxide_0_1m", 20.0)  # new presence set: the neutralisation must now be found
	_run(vessel, 30.0, sim)
	var after := AcidBase.compute_ph(vessel, _db)
	_check(before < 2.0 and after > 6.5 and after < 7.5, "adding the base after the cache was warm still neutralises (pH %.2f -> %.2f)" % [before, after])
	var cold := _vessel({"hydrochloric_acid_0_1m": 20.0, "sodium_hydroxide_0_1m": 20.0})
	_run(cold, 30.0, LabSimulation.new(_db))  # a NEW engine: its cache is empty
	_check(absf(AcidBase.compute_ph(cold, _db) - after) < 0.05, "a warm cache and an empty cache give the same result")
	var engine := sim.engine
	_check(not engine._candidate_cache.is_empty() and not engine._no_reaction_cache.is_empty(), "the caches are filled after stepping")
	_db.content_revision += 1  # what a content rebuild does
	engine._presence_key(vessel)
	_check(engine._candidate_cache.is_empty() and engine._no_reaction_cache.is_empty(), "a content revision change clears both caches")
	var ids: Array = engine._candidate_reaction_ids(vessel)
	_check(not ids.is_empty() and engine._candidate_cache.size() == 1, "the candidate list is rebuilt and cached again")


func _test_starch_iodine() -> void:
	print("-- iodine test for starch")
	var sim := LabSimulation.new(_db)
	var vessel := _vessel({"iodine_solution": 20.0}, {"starch": 0.5})
	var before := SolutionAppearance.liquid_color(vessel, _db)
	var text := _run(vessel, 60.0, sim)
	var after := SolutionAppearance.liquid_color(vessel, _db)
	_check(float(vessel.dissolved.get("starch_iodine_complex", 0.0)) > 0.0, "starch and iodine make the complex")
	_check(after.b > after.r and after.get_luminance() < before.get_luminance(), "the liquid turns dark blue (before %s, after %s)" % [before, after])
	_check(text.to_lower().contains("blue"), "the log mentions the blue-black colour")
	var alone := _vessel({"iodine_solution": 20.0})
	_run(alone, 30.0, sim)
	_check(alone.dissolved.is_empty(), "iodine alone stays iodine")


func _test_halogen_chain() -> void:
	print("-- halogen products feed the next test (chlorine water + KI + starch; bromine + KI)")
	var sim := LabSimulation.new(_db)
	var vessel := _vessel({"chlorine_water": 20.0, "potassium_iodide_0_1m": 20.0}, {"starch": 0.5})
	_run(vessel, 200.0, sim)
	_check(float(vessel.dissolved.get("starch_iodine_complex", 0.0)) > 0.0, "iodine made from chlorine water + KI turns starch blue-black")
	var bromine_chain := _vessel({"chlorine_water": 20.0, "potassium_bromide_0_1m": 20.0, "potassium_iodide_0_1m": 40.0})
	_run(bromine_chain, 300.0, sim)
	_check(float(bromine_chain.dissolved.get("iodine", 0.0)) > 0.0, "bromine made from chlorine water + KBr goes on to displace iodine from KI")


func _test_redox() -> void:
	print("-- redox between solutions (OpenStax E0 values; amounts checked against the equations, not the engine)")
	var sim := LabSimulation.new(_db)
	var redox_ids := 0
	for id in _db.generated_reaction_ids:
		if _db.reactions[id].type == "redox":
			redox_ids += 1
	_check(redox_ids >= 30, "at least 30 generated redox reactions are loaded (%d)" % redox_ids)
	# 2 Fe3+ + 2 I- -> 2 Fe2+ + I2: 20 mL of each 0.1 M reagent is 2 mmol of each ion, so 1 mmol I2.
	var fe := _vessel({"iron_iii_chloride_0_1m": 20.0, "potassium_iodide_0_1m": 20.0})
	var text := _run(fe, 120.0, sim)
	var iodine_mol := float(fe.dissolved.get("iodine", 0.0)) / (_db.get_chemical("iodine") as ChemicalDefinition).molar_mass_g_mol
	_check(absf(iodine_mol - 0.001) < 2e-5, "FeCl3 + KI makes 1.00 mmol I2 (%.6f mol)" % iodine_mol)
	_check(float(fe.dissolved.get("iron_ii_chloride", 0.0)) > 0.0, "FeCl3 + KI makes iron(II) chloride")
	# Copper metal is oxidised by iron(III): Cu + 2 Fe3+ -> Cu2+ + 2 Fe2+ (iron(III) limits: 2 mmol -> 1 mmol Cu2+).
	var cu := _vessel({"iron_iii_chloride_0_1m": 20.0}, {"copper": 1.0})
	_run(cu, 300.0, sim)
	var cu_used := 1.0 - float(cu.solids.get("copper", 0.0))
	var cu_expected := 0.001 * (_db.get_chemical("copper") as ChemicalDefinition).molar_mass_g_mol
	_check(absf(cu_used - cu_expected) < cu_expected * 0.03, "Cu + FeCl3 consumes 1.00 mmol copper (%.4f g vs %.4f g)" % [cu_used, cu_expected])
	# Acidified permanganate with iron(II): 5 Fe2+ per MnO4-. MnO4- limits: 5 mL x c, Fe2(SO4)3 = 2.5 x n(MnO4-).
	var mn_c := float((_db.get_chemical("potassium_permanganate_0_1m") as ChemicalDefinition).concentration_mol_per_l)
	var mn := _vessel({"potassium_permanganate_0_1m": 5.0, "iron_ii_sulfate_0_1m": 40.0, "sulfuric_acid_0_1m": 40.0})
	_run(mn, 300.0, sim)
	var mn_mol := mn_c * 0.005
	var fe2so43 := float(mn.dissolved.get("iron_iii_sulfate", 0.0)) / (_db.get_chemical("iron_iii_sulfate") as ChemicalDefinition).molar_mass_g_mol
	_check(absf(fe2so43 - 2.5 * mn_mol) < 2.5 * mn_mol * 0.03, "KMnO4 + FeSO4 + H2SO4 makes Fe2(SO4)3 in the 5:1 ratio (%.6f vs %.6f mol)" % [fe2so43, 2.5 * mn_mol])
	_check(float(mn.dissolved.get("manganese_ii_sulfate", 0.0)) > 0.0, "permanganate is reduced to manganese(II) sulfate")
	# No sulfuric acid, no permanganate reduction by iron(II): the acid is a reactant.
	var no_acid := _vessel({"potassium_permanganate_0_1m": 5.0, "iron_ii_sulfate_0_1m": 40.0})
	_run(no_acid, 120.0, sim)
	_check(float(no_acid.dissolved.get("manganese_ii_sulfate", 0.0)) == 0.0, "no acid: permanganate is not reduced to manganese(II) here (the model needs H2SO4)")
	# Iron(III) does not oxidise chloride: 'not_modelled' in the redox table, so no redox reaction exists for it.
	var fecl := _vessel({"iron_iii_chloride_0_1m": 20.0, "potassium_chloride_0_1m": 20.0})
	_run(fecl, 60.0, sim)
	_check(float(fecl.dissolved.get("chlorine", 0.0)) == 0.0, "FeCl3 + KCl: no chlorine is made")


func _test_no_reaction_notes() -> void:
	print("-- explicit no-reaction statements")
	var sim := LabSimulation.new(_db)
	var cases := [
		["sodium chloride + potassium nitrate", _vessel({"sodium_chloride_0_1m": 20.0, "potassium_nitrate_0_1m": 20.0}), "No reaction"],
		["copper + hydrochloric acid", _vessel({"hydrochloric_acid_0_1m": 30.0}, {"copper": 1.0}), "No reaction"],
		["copper + zinc sulfate", _vessel({"zinc_sulfate_0_1m": 30.0}, {"copper": 1.0}), "No reaction"]]
	for case in cases:
		var vessel: VesselState = case[1]
		var text := _run(vessel, 2.0, sim)
		_check(text.contains(str(case[2])), "%s is reported as no reaction" % case[0])
	var inert := _vessel({"sodium_chloride_0_1m": 20.0, "potassium_nitrate_0_1m": 20.0})
	_run(inert, 20.0, sim)
	_check(inert.solids.is_empty() and inert.gases.is_empty(), "nothing precipitates or bubbles in an unreactive mixture")


func _test_library_shelves() -> void:
	print("-- Library shelves")
	var core := _db.library_reagents().size()
	var extended := _db.extended_library_reagents().size()
	_check(core >= 40 and core <= 80, "the default Library stays a few dozen cards (%d)" % core)
	_check(extended >= 50, "extra reagent solutions are available by search (%d)" % extended)
	_check(_db.is_library_reagent("lead_ii_nitrate_0_1m"), "an extended reagent can still be dropped on a vessel")
	for chemical in _db.extended_library_reagents():
		_check((chemical as ChemicalDefinition).state == "liquid", "%s: extended shelf holds solutions only" % (chemical as ChemicalDefinition).id)
		break


func _test_step_cost() -> void:
	print("-- per-step cost with all reactions loaded")
	var sim := LabSimulation.new(_db)
	var vessel := _vessel({"water": 100.0, "sodium_chloride_0_1m": 20.0, "hydrochloric_acid_0_1m": 20.0}, {"magnesium": 0.1})
	var started := Time.get_ticks_usec()
	for i in range(200):
		sim.engine.step_vessel(vessel, 0.05, 30.0)
	var per_step_us := float(Time.get_ticks_usec() - started) / 200.0
	var plain := _vessel({"water": 100.0})
	var plain_started := Time.get_ticks_usec()
	for i in range(200):
		sim.engine.step_vessel(plain, 0.05, 30.0)
	print("  plain water vessel: %.0f microseconds per step; candidates in the busy vessel: %d" % [float(Time.get_ticks_usec() - plain_started) / 200.0, sim.engine._candidate_reaction_ids(vessel).size()])
	print("  %.0f microseconds per vessel step" % per_step_us)
	_check(per_step_us < 4000.0, "a vessel step costs under 4 ms with ~800 reactions loaded (%.0f us)" % per_step_us)


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("  PASS  ", message)
	else:
		_failures += 1
		print("  FAIL  ", message)
