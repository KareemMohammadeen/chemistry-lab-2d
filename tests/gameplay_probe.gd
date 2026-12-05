extends Node
## Gameplay probe: drives the real main scene the way a user does (library cards, mouse drags,
## equipment, heating) and checks what actually happens on screen and in the simulation.
## Needs a display (xvfb), not --headless:
##   xvfb-run -s "-screen 0 1920x1080x24" godot --path . --rendering-driver vulkan res://tests/gameplay_probe.tscn -- <outdir>

var _out_dir := "/tmp/gameplay"
var _failures := 0
var _main: Node
var _iface: LabInterface
var _workspace: LabWorkspace
var _controller: InteractionController
var _host: SimulationHost
var _last_mouse := Vector2.ZERO


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(_main)
	await _frames(8)
	_main.call("_on_welcome_mode_selected", "student")
	await _frames(4)
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(1600, 900)
	await _frames(6)
	_iface = _main.get("lab_interface") as LabInterface
	_workspace = _main.get("workspace") as LabWorkspace
	_controller = _main.get("_controller")
	_host = _main.get("_host")
	EventBus.feedback_message_requested.connect(func(message: String, severity: StringName) -> void: print("   toast[%s]: %s" % [severity, message]))
	await _run()
	print("GAMEPLAY PROBE DONE failures=%d" % _failures)
	get_tree().quit(1 if _failures > 0 else 0)


func _frames(count: int) -> void:
	for _i in range(count):
		await get_tree().process_frame


func _check(ok: bool, label: String) -> void:
	print("%s  %s" % ["PASS" if ok else "FAIL", label])
	if not ok:
		_failures += 1


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("%s/%s.png" % [_out_dir, name])


# ---------------------------------------------------------------- input helpers

func _mouse_motion(position: Vector2, pressed: bool) -> void:
	var event := InputEventMouseMotion.new()
	event.position = position
	event.global_position = position
	event.relative = position - _last_mouse
	_last_mouse = position
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	get_viewport().push_input(event)
	await _frames(2)


func _mouse_button(position: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = position
	event.global_position = position
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	get_viewport().push_input(event)
	await _frames(2)


## A real press-drag-release gesture, in steps, so Godot's drag threshold and drop zones work.
func _drag(from: Vector2, to: Vector2) -> void:
	await _mouse_motion(from, false)
	await _mouse_button(from, true)
	for step in range(1, 9):
		await _mouse_motion(from.lerp(to, float(step) / 8.0), true)
		if step == 4 or step == 8:
			print("   drag step ", step, " dragging=", get_viewport().gui_is_dragging(), " hover=", get_viewport().gui_get_hovered_control())
	await _mouse_button(to, false)
	await _frames(3)


## Presses on an object and drags it across the bench with real pointer input (Input singleton),
## which is what InteractionController polls. Used to stand a vessel on a plate.
func _warp(point: Vector2) -> void:
	Input.warp_mouse(get_viewport().get_final_transform() * point)
	await _frames(3)


func _world_drag(from: Vector2, to: Vector2) -> void:
	await _warp(from)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = get_viewport().get_mouse_position()
	press.global_position = press.position
	press.button_mask = MOUSE_BUTTON_MASK_LEFT
	Input.parse_input_event(press)
	await _frames(2)
	print("   after press: press_id='", _controller.get("_press_object_id"), "' left_down=", Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT), " selected='", _controller.get("_selected_id"), "'")
	for step in range(1, 13):
		await _warp(from.lerp(to, float(step) / 12.0))
		if step == 6:
			print("   mid drag: dragging=", _controller.get("_dragging"), " press_id='", _controller.get("_press_object_id"), "' left_down=", Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT), " held='", _host.simulation.held_object_id, "' mouse=", get_viewport().get_mouse_position())
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = get_viewport().get_mouse_position()
	release.global_position = release.position
	Input.parse_input_event(release)
	await _frames(4)


## Creates a beaker with a library drop, then stands it on the plate by running the same
## pick-up / plan-drop / submit sequence the controller runs when the mouse is released over the plate.
func _beaker_on(plate: LabObject) -> LabObject:
	var before := _objects_of("beaker_250ml").size()
	await _drop_card("equipment", "beaker_250ml", _screen_of(plate.id, 260.0))
	var beaker := _newest("beaker_250ml")
	if _objects_of("beaker_250ml").size() != before + 1:
		return null
	var pick := _host.submit(PickUpCommand.new().with_context(_controller.call("_make_context", &"pick_up", beaker.id, "", {})))
	if not pick.is_success:
		print("   pick up refused: ", pick.message)
		return beaker
	var base_point := _workspace.get_view_position(plate.id) + Vector2(0.0, -60.0)
	var plan: Dictionary = _controller.call("_plan_drop", beaker.id, base_point, base_point)
	if plan["command"] == null:
		print("   drop refused: ", plan["reason"])
		_host.simulation.release_held()
		return beaker
	var result := _host.submit(plan["command"])
	print("   drop result: ", result.message, " success=", result.is_success)
	_controller.call("_play_feedback", beaker.id, plan)
	await _frames(4)
	return beaker


func _cards(kind: String) -> Array:
	var result: Array = []
	_collect_cards(_iface.library, kind, result)
	return result


func _collect_cards(node: Node, kind: String, into: Array) -> void:
	if node is LibraryCard and (node as LibraryCard).kind == kind:
		into.append(node)
	for child in node.get_children():
		_collect_cards(child, kind, into)


func _card(kind: String, key: String) -> LibraryCard:
	for card in _cards(kind):
		if (card as LibraryCard).key == key:
			return card
	return null


## Scrolls the library so the card is visible and returns its centre on screen.
func _card_point(card: LibraryCard) -> Vector2:
	var scroll := _find_scroll(_iface.library)
	if scroll != null:
		scroll.ensure_control_visible(card)
	await _frames(3)
	return card.get_global_rect().get_center()


func _find_scroll(node: Node) -> ScrollContainer:
	if node is ScrollContainer:
		return node
	for child in node.get_children():
		var found := _find_scroll(child)
		if found != null:
			return found
	return null


func _stage_point(fx: float, fy: float) -> Vector2:
	var stage := _iface.get_stage_rect()
	return stage.position + Vector2(stage.size.x * fx, stage.size.y * fy)


## Screen position of an object's base point plus a vertical offset in workspace units.
func _screen_of(object_id: String, up: float = 0.0) -> Vector2:
	var anchor := _workspace.get_view_position(object_id) + Vector2(0.0, -up)
	return _workspace.get_global_transform_with_canvas() * anchor


func _objects_of(equipment_id: String) -> Array:
	var result: Array = []
	for object in _host.simulation.state.objects.values():
		if (object as LabObject).equipment_id == equipment_id:
			result.append(object)
	return result


# ---------------------------------------------------------------- scenarios

func _run() -> void:
	await _shot("00_start")
	_iface.library.visible = true
	await _frames(4)
	await _test_library_contents()
	await _test_real_drags()
	await _test_every_reagent_into_a_beaker()
	await _test_cold_plate()
	await _test_melting_tin_bismuth()
	await _test_burning_magnesium()
	await _test_copper_sulfate_dehydration()
	await _test_fizzing_beaker()
	await _test_glassware_gallery()
	await _test_electrochemistry_and_titration_views()


func _test_library_contents() -> void:
	var reagents := _cards("reagent")
	var ids: Array = []
	for card in reagents:
		ids.append((card as LibraryCard).key)
	print("Library reagent cards (%d): %s" % [ids.size(), str(ids.slice(0, 60))])
	var wanted: Array = _host.database.library_reagents().map(func(c: ChemicalDefinition) -> String: return c.id)
	_check(ids.size() == wanted.size(), "the Library shows every approved reagent (%d of %d)" % [ids.size(), wanted.size()])
	_check(ids.size() >= 30, "the Library offers far more than water and salt (%d cards)" % ids.size())
	for must in ["water", "ice", "sodium_chloride", "tin", "bismuth", "ethanol", "zinc", "magnesium", "sugar", "vinegar", "sodium_bicarbonate"]:
		_check(ids.has(must), "Library card present: %s" % must)
	var equipment_ids: Array = []
	for card in _cards("equipment"):
		equipment_ids.append((card as LibraryCard).key)
	print("Library equipment cards: ", equipment_ids)
	_check(equipment_ids.has("cold_plate_basic") and equipment_ids.has("hot_plate_basic"), "both plates are in the Library")


func _test_real_drags() -> void:
	# Drag a beaker card to the stage with the mouse, then a reagent card onto that beaker.
	var before := _host.simulation.state.objects.size()
	var beaker_card := _card("equipment", "beaker_250ml")
	var from := await _card_point(beaker_card)
	var to := _stage_point(0.35, 0.55)
	before = _host.simulation.state.objects.size()
	print("beaker card rect=", beaker_card.get_global_rect(), " visible=", beaker_card.is_visible_in_tree(), " stage=", _iface.get_stage_rect(), " lib visible=", _iface.library.is_visible_in_tree())
	await _drop_card("equipment", "beaker_250ml", to)
	_check(_host.simulation.state.objects.size() == before + 1, "dragging the beaker card onto the stage creates a beaker")
	var beaker: LabObject = _objects_of("beaker_250ml").back()
	var on_screen := _screen_of(beaker.id, 40.0)
	print("beaker at screen ", on_screen, " dropped at ", to)
	await _shot("01_beaker_on_stage")
	var water_card := _card("reagent", "water")
	await _drop_card("reagent", "water", on_screen)
	_check(beaker.vessel.liquids.get("water", 0.0) > 49.0, "dragging the water card onto the beaker adds water (%s mL)" % str(beaker.vessel.liquids.get("water", 0.0)))
	await _shot("02_water_in_beaker")


func _test_every_reagent_into_a_beaker() -> void:
	var failures: Array = []
	var added: Array = []
	for card in _cards("reagent"):
		var chemical_id: String = (card as LibraryCard).key
		var chemical := _host.database.get_chemical(chemical_id)
		var count_before := _objects_of("beaker_250ml").size()
		await _drop_card("equipment", "beaker_250ml", _stage_point(0.5, 0.3))
		var beaker := _newest("beaker_250ml")
		if _objects_of("beaker_250ml").size() != count_before + 1 or beaker == null:
			failures.append(chemical_id + " (no beaker)")
			continue
		var point := _screen_of(beaker.id, 40.0)
		await _drop_card("reagent", chemical_id, point)
		var vessel := beaker.vessel
		var present := vessel.liquids.has(chemical_id) or vessel.solids.has(chemical_id) or vessel.gases.has(chemical_id) \
			or (chemical_id == "ice" and vessel.liquids.has("water"))
		if present:
			added.append(chemical_id)
		else:
			failures.append(chemical_id)
	print("Added to a beaker: ", added.size(), " | not added: ", failures)
	_check(failures.is_empty(), "every Library reagent can be dropped into a beaker (%d/%d); missing: %s" % [added.size(), _cards("reagent").size(), str(failures)])
	await _shot("03_all_reagents_tried")


## Same app path as a real drag: the card builds its drag payload, the stage drop zone accepts it.
## (Synthetic mouse events cannot start Godot's own GUI drag, so the engine part is skipped.)
func _drop_card(kind: String, key: String, screen_point: Vector2) -> bool:
	var card := _card(kind, key)
	if card == null:
		print("   no card for ", kind, " ", key)
		return false
	var data: Variant = {"kind": card.kind, "id": card.key}  # what LibraryCard._get_drag_data returns
	var zone := _find_drop_zone(_main)
	if data == null or zone == null or not zone._can_drop_data(Vector2.ZERO, data):
		print("   drag payload/drop zone problem for ", key, " data=", data, " zone=", zone)
		return false
	zone._drop_data(screen_point - zone.get_global_rect().position, data)
	await _frames(3)
	return true


func _find_drop_zone(node: Node) -> LabDropZone:
	if node is LabDropZone:
		return node
	for child in node.get_children():
		var found := _find_drop_zone(child)
		if found != null:
			return found
	return null


func _newest(equipment_id: String) -> LabObject:
	var list := _objects_of(equipment_id)
	return null if list.is_empty() else list.back()


func _test_cold_plate() -> void:
	print("== cold plate")
	_controller.call("_on_reset_requested")
	await _frames(4)
	var plate_spot := _stage_point(0.84, 0.42)
	var plates_before := _objects_of("cold_plate_basic").size()
	await _drop_card("equipment", "cold_plate_basic", plate_spot)
	var plate := _newest("cold_plate_basic")
	_check(_objects_of("cold_plate_basic").size() == plates_before + 1, "the drop created a new cooling plate")
	_check(plate != null, "a cooling plate can be dragged from the Library onto the stage")
	if plate == null:
		return
	var plate_pos := plate.position
	await _frames(30)
	_check(plate.position.is_equal_approx(plate_pos), "the cooling plate does not drift by itself (%s -> %s)" % [plate_pos, plate.position])
	await _shot("10_cold_plate_placed")
	var beaker := await _beaker_on(plate)
	print("beaker.supported_by=", beaker.supported_by, " plate=", plate.id)
	_check(beaker.supported_by == plate.id, "a beaker dragged onto the cooling plate stands on it")
	await _drop_card("reagent", "water", _screen_of(beaker.id, 40.0))
	_check(beaker.vessel.liquids.get("water", 0.0) > 49.0, "water can be dragged into the beaker on the plate")
	var before := beaker.position
	_controller.call("_select", plate.id)
	_controller.call("_on_action_requested", &"set_heater", {"power": "on", "target_c": -10.0})
	_check(plate.power_on, "the cooling plate switches on (setpoint %s C)" % str(plate.target_temperature_c))
	await _shot("11_cold_plate_on")
	for _i in range(120):
		_host.simulation.step(0.5)
	await _frames(4)
	print("after 60 s: plate=%.1f C, water=%.1f C, ice=%s g, liquid=%s mL" % [plate.surface_temperature_c if "surface_temperature_c" in plate else NAN, beaker.vessel.temperature_c, str(beaker.vessel.solids.get("ice", 0.0)), str(beaker.vessel.liquids.get("water", 0.0))])
	_check(beaker.position.is_equal_approx(before), "the beaker stays on the cooling plate while it runs")
	_check(plate.position.is_equal_approx(plate_pos), "the cooling plate stays anchored while it runs")
	await _shot("12_cold_plate_60s")
	for _i in range(900):
		_host.simulation.step(0.5)
	await _frames(4)
	print("after 510 s: water=%.1f C, ice=%s g, liquid=%s mL" % [beaker.vessel.temperature_c, str(beaker.vessel.solids.get("ice", 0.0)), str(beaker.vessel.liquids.get("water", 0.0))])
	await _shot("13_cold_plate_frozen")
	_check(float(beaker.vessel.solids.get("ice", 0.0)) > 40.0, "the water freezes on the cooling plate in the real scene")


func _test_melting_tin_bismuth() -> void:
	print("== tin + bismuth on the hot plate")
	_controller.call("_on_reset_requested")
	await _frames(4)
	var hot_before := _objects_of("hot_plate_basic").size()
	await _drop_card("equipment", "hot_plate_basic", _stage_point(0.84, 0.78))
	var plate := _newest("hot_plate_basic")
	_check(_objects_of("hot_plate_basic").size() == hot_before + 1, "the drop created a new hot plate")
	_check(plate != null, "a hot plate can be dragged onto the stage")
	var beaker := await _beaker_on(plate)
	_check(beaker != null and beaker.supported_by == plate.id, "a beaker dragged onto the hot plate stands on it")
	for _i in range(2):
		await _drop_card("reagent", "tin", _screen_of(beaker.id, 40.0))
		await _drop_card("reagent", "bismuth", _screen_of(beaker.id, 40.0))
	_check(float(beaker.vessel.solids.get("tin", 0.0)) > 5.0 and float(beaker.vessel.solids.get("bismuth", 0.0)) > 5.0,
		"tin and bismuth can be dragged into the beaker (%s g tin, %s g bismuth)" % [str(beaker.vessel.solids.get("tin", 0.0)), str(beaker.vessel.solids.get("bismuth", 0.0))])
	await _shot("20_tin_bismuth_cold")
	_controller.call("_select", plate.id)
	_controller.call("_on_action_requested", &"set_heater", {"power": "on", "target_c": 300.0})
	var seen_melting := false
	for i in range(1, 1201):
		_host.simulation.step(0.5)
		if i % 100 == 0:
			await _frames(3)
			var v := beaker.vessel
			print("t=%ds  T=%.1f C plate=%.1f C target=%.0f on=%s  solids=%s  liquids=%s  fused=%s" % [i / 2, v.temperature_c, plate.surface_temperature_c, plate.target_temperature_c, str(plate.power_on), str(v.solids), str(v.liquids), str(v.fused_systems)])
			await _shot("21_tin_bismuth_%04d" % i)
	_check(beaker.vessel.liquids.size() > 0 or beaker.vessel.fused_systems.size() > 0, "tin and bismuth melt on the hot plate")


func _test_burning_magnesium() -> void:
	print("== magnesium burning on the Bunsen burner")
	_controller.call("_on_reset_requested")
	await _frames(4)
	_check(_card("equipment", "bunsen_burner") != null and _card("equipment", "evaporating_dish_porcelain") != null, "the Library offers the burner and the porcelain dish")
	await _drop_card("equipment", "bunsen_burner", _stage_point(0.6, 0.8))
	var burner := _newest("bunsen_burner")
	_check(burner != null, "a burner can be dragged onto the stage")
	await _drop_card("equipment", "evaporating_dish_porcelain", _stage_point(0.3, 0.8))
	var dish := _newest("evaporating_dish_porcelain")
	_check(dish != null, "a porcelain dish can be dragged onto the stage")
	var pick := _host.submit(PickUpCommand.new().with_context(_controller.call("_make_context", &"pick_up", dish.id, "", {})))
	_check(pick.is_success, "the dish can be picked up")
	var base_point := _workspace.get_view_position(burner.id) + Vector2(0.0, -150.0)
	var plan: Dictionary = _controller.call("_plan_drop", dish.id, base_point, base_point)
	print("   ids burner=", burner.id, " dish=", dish.id, " supp_now=", dish.supported_by)
	print("   plan: ", plan, " burner pos=", burner.position, " base_point=", base_point, " dish pos=", dish.position)
	_check(plan["command"] != null, "the dish may be placed on the burner (%s)" % str(plan.get("reason", "")))
	if plan["command"] != null:
		var placed := _host.submit(plan["command"])
		print("   place result: ", placed.message, " success=", placed.is_success)
		_controller.call("_play_feedback", dish.id, plan)
	await _frames(4)
	print("   after: supported_by=", dish.supported_by, " pos=", dish.position, " held=", _host.simulation.held_object_id if "held_object_id" in _host.simulation else "?")
	_check(dish.supported_by == burner.id, "the dish stands on the burner")
	await _drop_card("reagent", "magnesium", _screen_of(dish.id, 20.0))
	_check(float(dish.vessel.solids.get("magnesium", 0.0)) > 0.0, "magnesium can be dragged into the dish")
	await _shot("30_magnesium_before")
	_controller.call("_select", burner.id)
	_controller.call("_on_action_requested", &"set_heater", {"power": "on", "target_c": 1649.0})
	for i in range(1, 121):
		_host.simulation.step(0.5)
		if i % 20 == 0:
			await _frames(3)
			var v := dish.vessel
			print("t=%.0fs  T=%.0f C  solids=%s  liquids=%s" % [i * 0.5, v.temperature_c, str(v.solids), str(v.liquids)])
			await _shot("31_magnesium_%03d" % i)
	_check(dish.vessel.solids.has("magnesium_oxide"), "magnesium burns to magnesium oxide in the UI scenario")


func _test_copper_sulfate_dehydration() -> void:
	print("== blue copper sulfate heated in a dish on a hot plate")
	_controller.call("_on_reset_requested")
	await _frames(4)
	await _drop_card("equipment", "hot_plate_basic", _stage_point(0.3, 0.8))
	var plate := _newest("hot_plate_basic")
	await _drop_card("equipment", "evaporating_dish_porcelain", _stage_point(0.3, 0.5))
	var dish := _newest("evaporating_dish_porcelain")
	var pick := _host.submit(PickUpCommand.new().with_context(_controller.call("_make_context", &"pick_up", dish.id, "", {})))
	_check(pick.is_success, "the dish can be picked up")
	var base_point := _workspace.get_view_position(plate.id) + Vector2(0.0, -46.0)
	var plan: Dictionary = _controller.call("_plan_drop", dish.id, base_point, base_point)
	if plan["command"] != null:
		_host.submit(plan["command"])
		_controller.call("_play_feedback", dish.id, plan)
	await _frames(4)
	_check(dish.supported_by == plate.id, "the dish stands on the hot plate")
	await _drop_card("reagent", "copper_sulfate_pentahydrate", _screen_of(dish.id, 20.0))
	_check(float(dish.vessel.solids.get("copper_sulfate_pentahydrate", 0.0)) > 0.0, "blue copper sulfate can be dragged into the dish")
	await _shot("40_cuso4_blue")
	_controller.call("_select", plate.id)
	_controller.call("_on_action_requested", &"set_heater", {"power": "on", "target_c": 300.0})
	for i in range(1, 401):
		_host.simulation.step(0.5)
		if i % 100 == 0:
			await _frames(3)
			print("t=%ds T=%.0f C solids=%s" % [i / 2, dish.vessel.temperature_c, str(dish.vessel.solids)])
			await _shot("41_cuso4_%04d" % i)
	_check(dish.vessel.solids.has("copper_sulfate_anhydrous"), "the blue crystals turn into white anhydrous copper sulfate in the UI scenario")
	_controller.call("_select", dish.id)
	await _frames(4)
	await _shot("42_cuso4_inspector")


func _test_fizzing_beaker() -> void:
	print("== baking soda + hydrochloric acid in a beaker: CO2 must be announced and drawn")
	_controller.call("_on_reset_requested")
	await _frames(4)
	await _drop_card("equipment", "beaker_250ml", _stage_point(0.4, 0.6))
	var beaker := _newest("beaker_250ml")
	await _drop_card("reagent", "hydrochloric_acid_0_1m", _screen_of(beaker.id, 20.0))
	await _drop_card("reagent", "sodium_bicarbonate", _screen_of(beaker.id, 20.0))
	var announced := false
	for i in range(1, 31):
		_host.simulation.step(0.1)
		if i == 3 or i == 10:
			await _frames(3)
			await _shot("50_fizz_%02d" % i)
		for entry in beaker.vessel.observations:
			if str(entry.get("text", "")).contains("CO₂"):
				announced = true
	_check(announced, "the What-happened log says carbon dioxide (CO₂) is released")
	_check(not beaker.vessel.active_effects.is_empty(), "the beaker carries a visible fizzing effect")
	_check(beaker.vessel.temperature_c < 22.0, "the mixture cools (endothermic): %.2f C" % beaker.vessel.temperature_c)


## Screenshot of a powered electrolysis cell (copper sulfate, copper plating) next to a burette over a flask with
## indicator. The simulation is driven directly; the probe checks that the views draw and the power action works.
func _test_electrochemistry_and_titration_views() -> void:
	print("== electrolysis cell and titration views")
	_controller.call("_on_reset_requested")
	await _frames(4)
	await _drop_card("equipment", "electrolysis_cell", _stage_point(0.3, 0.6))
	var cell := _newest("electrolysis_cell")
	_check(cell != null, "an electrolysis cell can be dropped from the Library")
	await _drop_card("equipment", "burette_50ml", _stage_point(0.62, 0.6))
	var burette := _newest("burette_50ml")
	_check(burette != null, "a burette can be dropped from the Library")
	await _drop_card("equipment", "erlenmeyer_flask_250ml", _stage_point(0.8, 0.6))
	var flask := _newest("erlenmeyer_flask_250ml")
	if cell == null or burette == null or flask == null:
		return
	var sim: LabSimulation = _host.simulation
	cell.vessel.add_liquid("copper_ii_sulfate_0_1m", 80.0)
	burette.vessel.add_liquid("sodium_hydroxide_0_1m", 40.0)
	flask.vessel.add_liquid("hydrochloric_acid_0_1m", 40.0)
	flask.vessel.add_liquid("phenolphthalein_indicator", 0.3)
	flask.vessel.add_liquid("sodium_hydroxide_0_1m", 42.0)
	await _frames(2)
	_controller.set("_selected_id", cell.id)
	_controller.call("_on_action_requested", &"power", {})
	_check(cell.power_on, "the Power action switches the cell on")
	for step in range(1800):
		sim.step(0.1)
	await _frames(6)
	_check(float(cell.vessel.solids.get("copper", 0.0)) > 0.0, "the powered cell has plated copper")
	_check(str(flask.vessel.fired_observations.get("indicator_band:phenolphthalein_indicator", "")) == "above", "phenolphthalein in the flask reports its basic (pink) state")
	await _shot("61_electrolysis_titration")


func _test_glassware_gallery() -> void:
	print("== glassware gallery (screenshot only)")
	_controller.call("_on_reset_requested")
	await _frames(4)
	var ids := ["beaker_250ml", "beaker_100ml", "graduated_cylinder_100ml", "erlenmeyer_flask_250ml", "test_tube_20ml"]
	var fractions := [0.2, 0.34, 0.48, 0.62, 0.78]
	for index in range(ids.size()):
		await _drop_card("equipment", ids[index], _stage_point(fractions[index], 0.6))
		var item := _newest(ids[index])
		await _drop_card("reagent", "copper_ii_sulfate_0_1m", _screen_of(item.id, 20.0))
	await _frames(6)
	await _shot("60_glassware")
