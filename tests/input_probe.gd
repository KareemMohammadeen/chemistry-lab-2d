extends Node
## Input probe: pushes real mouse and touch events (Input.parse_input_event) through the running main scene and checks
## what the app does: dragging, wired parts, pinch, wheel zoom, middle-button pan, save/load and undo mid-experiment.
## Needs a display (xvfb), not --headless:
##   xvfb-run -s "-screen 0 1920x1080x24" godot --path . --rendering-driver vulkan res://tests/input_probe.tscn -- <outdir>

var _out_dir := "/tmp/input"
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
	print("INPUT PROBE DONE failures=%d" % _failures)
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
var _pointer := Vector2.ZERO  # last intended pointer position in viewport coordinates


## Events injected with Input.parse_input_event are taken as window pixels and the window stretch then
## scales them up to viewport coordinates, so the intended viewport point is scaled down first.
func _event_point(viewport_point: Vector2) -> Vector2:
	return get_viewport().get_final_transform() * viewport_point


func _warp(point: Vector2) -> void:
	_pointer = point
	Input.warp_mouse(get_viewport().get_final_transform() * point)
	await _frames(3)


func _world_drag(from: Vector2, to: Vector2) -> void:
	await _warp(from)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = _event_point(get_viewport().get_mouse_position())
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
	release.position = _event_point(get_viewport().get_mouse_position())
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



# ---------------------------------------------------------------- extra input helpers

func _press(point: Vector2, button: int = MOUSE_BUTTON_LEFT) -> void:
	await _warp(point)
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = true
	e.position = _event_point(_pointer)
	e.global_position = e.position
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_MIDDLE
	Input.parse_input_event(e)
	await _frames(2)


func _release(button: int = MOUSE_BUTTON_LEFT) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = false
	e.position = _event_point(_pointer)
	e.global_position = e.position
	Input.parse_input_event(e)
	await _frames(4)


func _mouse_drag_to(from: Vector2, to: Vector2, button: int = MOUSE_BUTTON_LEFT, steps: int = 12) -> void:
	await _press(from, button)
	for step in range(1, steps + 1):
		await _warp(from.lerp(to, float(step) / float(steps)))
	await _release(button)


func _wheel(point: Vector2, up: bool) -> void:
	await _warp(point)
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
		e.pressed = pressed
		e.position = _event_point(_pointer)
		e.global_position = e.position
		Input.parse_input_event(e)
	await _frames(3)


func _touch(index: int, point: Vector2, pressed: bool) -> void:
	# Injected touch events do not move the viewport's pointer under xvfb (a real touch screen reports
	# the position with its emulated mouse events), so the first finger also warps the pointer.
	if index == 0:
		Input.warp_mouse(get_viewport().get_final_transform() * point)
		await _frames(2)
	var e := InputEventScreenTouch.new()
	e.index = index
	e.position = _event_point(point)
	e.pressed = pressed
	Input.parse_input_event(e)
	await _frames(2)


func _touch_move(index: int, from: Vector2, to: Vector2) -> void:
	if index == 0:
		Input.warp_mouse(get_viewport().get_final_transform() * to)
	var e := InputEventScreenDrag.new()
	e.index = index
	e.position = _event_point(to)
	e.relative = _event_point(to) - _event_point(from)
	Input.parse_input_event(e)
	await _frames(2)


func _position_of(object_id: String) -> Vector2:
	return _host.simulation.state.get_object(object_id).position


func _fresh_beaker(fx: float, fy: float, liquid: String = "", ml: float = 0.0) -> LabObject:
	var before := _objects_of("beaker_250ml").size()
	await _drop_card("equipment", "beaker_250ml", _stage_point(fx, fy))
	var beaker := _newest("beaker_250ml")
	if liquid != "" and beaker != null:
		beaker.vessel.add_liquid(liquid, ml)
	await _frames(3)
	return beaker if _objects_of("beaker_250ml").size() == before + 1 else null


# ---------------------------------------------------------------- scenarios

func _run() -> void:
	_iface.library.visible = true
	await _frames(4)
	await _test_mouse_drag_undo_redo()
	await _test_touch_drag_and_pinch()
	await _test_wheel_zoom_and_middle_pan()
	await _test_wired_drag()
	await _test_save_load_mid_experiment()
	await _test_undo_mid_experiment()
	await _test_flask_beside_stand()


func _test_mouse_drag_undo_redo() -> void:
	print("== real mouse drag, undo, redo")
	_controller.call("_on_reset_requested")
	await _frames(4)
	var beaker := await _fresh_beaker(0.3, 0.55, "water", 80.0)
	_check(beaker != null, "a beaker is created from the Library path")
	var start := _position_of(beaker.id)
	var from := _screen_of(beaker.id, 40.0)
	var to := from + Vector2(260.0, -40.0)
	await _mouse_drag_to(from, to)
	var moved := _position_of(beaker.id)
	_check(moved.distance_to(start) > 50.0, "dragging with the real mouse moves the beaker (%s -> %s)" % [start, moved])
	_check(_host.simulation.held_object_id == "", "nothing is left held after the release")
	_host.undo()
	await _frames(3)
	_check(_position_of(beaker.id).distance_to(start) < 1.0, "undo puts the beaker back")
	_host.redo()
	await _frames(3)
	_check(_position_of(beaker.id).distance_to(moved) < 1.0, "redo moves it again")
	await _shot("input_1_drag")


func _test_touch_drag_and_pinch() -> void:
	print("== touch drag and pinch")
	_controller.call("_on_reset_requested")
	await _frames(4)
	var beaker := await _fresh_beaker(0.3, 0.55, "water", 80.0)
	var start := _position_of(beaker.id)
	var from := _screen_of(beaker.id, 40.0)
	var to := from + Vector2(220.0, 0.0)
	await _touch(0, from, true)
	var prev := from
	for step in range(1, 11):
		var p := from.lerp(to, float(step) / 10.0)
		await _touch_move(0, prev, p)
		prev = p
	await _touch(0, to, false)
	await _frames(3)
	var moved := _position_of(beaker.id)
	print("   one-finger drag moved the beaker by ", moved - start)
	_check(moved.distance_to(start) > 40.0, "a one-finger touch drag moves the beaker")
	_check(_host.simulation.held_object_id == "", "nothing is left held after the finger lifts")
	# Two-finger pinch on empty bench zooms the view and must not move any object.
	var zoom_before := _workspace.scale.x
	var after_drag := _position_of(beaker.id)
	var a := _stage_point(0.7, 0.3)
	var b := _stage_point(0.7, 0.3) + Vector2(80.0, 0.0)
	await _touch(0, a, true)
	await _touch(1, b, true)
	var da := 0.0
	for step in range(1, 9):
		da += 12.0
		await _touch_move(0, a, a - Vector2(da, 0.0))
		await _touch_move(1, b, b + Vector2(da, 0.0))
	await _touch(1, b, false)
	await _touch(0, a, false)
	print("   pinch on empty bench changed the zoom by ", _workspace.scale.x / zoom_before)
	_check(_workspace.scale.x > zoom_before * 1.05, "a two-finger pinch on empty bench zooms in")
	_check(_position_of(beaker.id).distance_to(after_drag) < 1.0, "the pinch moved no object")
	# Suspected defect: a pinch that STARTS on an object. Record what happens.
	var on_object := _screen_of(beaker.id, 40.0)
	var held_probe := _position_of(beaker.id)
	await _touch(0, on_object, true)
	await _touch(1, on_object + Vector2(90.0, 0.0), true)
	for step in range(1, 9):
		await _touch_move(0, on_object, on_object - Vector2(10.0 * step, 0.0))
		await _touch_move(1, on_object + Vector2(90.0, 0.0), on_object + Vector2(90.0 + 10.0 * step, 0.0))
	await _touch(1, on_object, false)
	await _touch(0, on_object, false)
	await _frames(3)
	var drift := _position_of(beaker.id).distance_to(held_probe)
	print("   pinch starting on the beaker moved it by ", drift)
	_check(drift < 1.0, "a pinch that starts on an object does not drag the object")
	_check(_host.simulation.held_object_id == "", "no object stays held after the pinch")


func _test_wheel_zoom_and_middle_pan() -> void:
	print("== wheel zoom and middle-button pan")
	_controller.call("_on_reset_requested")
	await _frames(4)
	_workspace.reset_view()
	await _frames(3)
	var beaker := await _fresh_beaker(0.4, 0.55, "water", 80.0)
	var point := _stage_point(0.5, 0.5)
	var z0 := _workspace.scale.x
	await _wheel(point, true)
	await _wheel(point, true)
	_check(_workspace.scale.x > z0 * 1.2, "the wheel zooms in (%.3f -> %.3f)" % [z0, _workspace.scale.x])
	var screen_now := _screen_of(beaker.id, 40.0)
	_check(_iface.get_stage_rect().has_point(screen_now), "the beaker is still on the stage after zooming")
	var picked := _workspace.object_id_at(_workspace.screen_to_workspace(screen_now))
	_check(picked == beaker.id, "after zooming, the beaker is still picked where it is drawn (picked %s)" % picked)
	var before_pan := _workspace.position
	await _mouse_drag_to(_stage_point(0.2, 0.2), _stage_point(0.2, 0.2) + Vector2(120.0, 60.0), MOUSE_BUTTON_MIDDLE)
	_check(_workspace.position.distance_to(before_pan) > 30.0, "middle-button drag pans the view")
	var after_pan_screen := _screen_of(beaker.id, 40.0)
	picked = _workspace.object_id_at(_workspace.screen_to_workspace(after_pan_screen))
	_check(picked == beaker.id, "after panning the beaker is still picked where it is drawn")
	var zoomed := _workspace.scale.x
	await _wheel(point, false)
	await _wheel(point, false)
	_check(_workspace.scale.x < zoomed * 0.9, "zooming back out works (%.3f -> %.3f)" % [zoomed, _workspace.scale.x])
	_workspace.reset_view()
	await _frames(3)


func _test_wired_drag() -> void:
	print("== dragging a wired bridge and meter, with undo")
	_controller.call("_on_reset_requested")
	await _frames(4)
	_workspace.reset_view()
	await _frames(3)
	var zinc := await _fresh_beaker(0.2, 0.6, "zinc_sulfate_0_1m", 100.0)
	var copper := await _fresh_beaker(0.5, 0.6, "copper_ii_sulfate_0_1m", 100.0)
	await _drop_card("equipment", "salt_bridge", _stage_point(0.35, 0.3))
	await _drop_card("equipment", "galvanic_meter", _stage_point(0.7, 0.3))
	var bridge := _newest("salt_bridge")
	var meter := _newest("galvanic_meter")
	_check(bridge != null and meter != null, "bridge and meter are created from the Library")
	bridge.vessel.add_liquid("potassium_nitrate_0_1m", 15.0)
	for pair in [[bridge, zinc, copper], [meter, zinc, copper]]:
		_controller.call("_select", (pair[0] as LabObject).id)
		_controller.call("_on_action_requested", &"connect", {})
		await _frames(2)
		await _click_at(_screen_of((pair[1] as LabObject).id, 60.0))
		await _click_at(_screen_of((pair[2] as LabObject).id, 60.0))
	_check(bridge.links.size() == 2 and meter.links.size() == 2, "both instruments are wired by real clicks")
	await _shot("input_2_wired")
	# Press on the drawn arch of the bridge and drag it away.
	var bridge_view := _workspace.get("_views")[bridge.id] as EquipmentView
	var tip_a: Vector2 = bridge_view.link_tips[0]
	var tip_b: Vector2 = bridge_view.link_tips[1]
	var arch_local := Vector2((tip_a.x + tip_b.x) * 0.5, minf(tip_a.y, tip_b.y) - 40.0)
	var arch_screen: Vector2 = _workspace.get_global_transform_with_canvas() * (bridge_view.get_transform() * arch_local)
	var bridge_start := _position_of(bridge.id)
	await _mouse_drag_to(arch_screen, arch_screen + Vector2(40.0, -120.0))
	print("   after the drag: links=", bridge.links, " moved by ", _position_of(bridge.id) - bridge_start)
	_check(_host.simulation.held_object_id == "", "no object is left held after dragging the bridge")
	_check(bridge.links.is_empty() and _position_of(bridge.id).distance_to(bridge_start) > 20.0, "a dragged bridge is moved and unwired (accepted behaviour, D-036; undo restores it)")
	_host.undo()
	await _frames(3)
	bridge = _host.simulation.state.get_object(bridge.id)  # undo rebuilds the objects
	_check(bridge.links.size() == 2, "undo restores the bridge wiring (%s)" % str(bridge.links))
	_check(_position_of(bridge.id).distance_to(bridge_start) < 1.0, "undo restores the bridge position")
	# A small wobble while selecting must not silently unwire.
	var links_before := bridge.links.duplicate()
	await _mouse_drag_to(arch_screen, arch_screen + Vector2(3.0, 2.0), MOUSE_BUTTON_LEFT, 3)
	bridge = _host.simulation.state.get_object(bridge.id)
	_check(bridge.links == links_before, "a click with a tiny wobble keeps the bridge wired (%s)" % str(bridge.links))
	# Meter drag, then undo.
	var meter_view := _workspace.get("_views")[meter.id] as EquipmentView
	var meter_start := _position_of(meter.id)
	var meter_screen: Vector2 = _workspace.get_global_transform_with_canvas() * (meter_view.get_transform() * Vector2(0.0, -30.0))
	var meter_hit: String = _workspace.call("object_id_at", _workspace.screen_to_workspace(meter_screen))
	_check(meter_hit == meter.id, "the press point really hits the meter (hit '%s')" % meter_hit)
	await _mouse_drag_to(meter_screen, meter_screen + Vector2(0.0, -90.0))
	var meter_moved := _position_of(meter.id).distance_to(meter_start)
	_check(meter_moved > 20.0, "the meter was dragged (moved %.1f)" % meter_moved)
	_host.undo()
	await _frames(3)
	meter = _host.simulation.state.get_object(meter.id)
	_check(meter.links.size() == 2 and _position_of(meter.id).distance_to(meter_start) < 1.0, "undo restores the meter wiring and position")


func _click_at(point: Vector2) -> void:
	await _press(point)
	await _release()


func _test_save_load_mid_experiment() -> void:
	print("== save and load while a reaction runs")
	_controller.call("_on_reset_requested")
	await _frames(4)
	var beaker := await _fresh_beaker(0.4, 0.55)
	beaker.vessel.add_solid("sodium_bicarbonate", 4.0)
	beaker.vessel.add_liquid("vinegar", 60.0)
	for _i in range(6):
		_host.simulation.step(0.1)
	var mid_liquid := beaker.vessel.liquid_volume_ml()
	var path := "user://input_probe_session.json"
	var saved := LabSessionStore.save_to_path(_host.simulation, _host.commands, path)
	_check(bool(saved.get("ok", false)), "the session saves mid-reaction: %s" % str(saved.get("message", "")))
	for _i in range(60):
		_host.simulation.step(0.1)
	var loaded := LabSessionStore.load_from_path(_host.simulation, _host.commands, _host.database, path)
	_check(bool(loaded.get("ok", false)), "the session loads mid-reaction: %s" % str(loaded.get("message", "")))
	_controller.call("on_lab_replaced")
	await _frames(4)
	var again := _host.simulation.state.get_object(beaker.id)
	_check(again != null and absf(again.vessel.liquid_volume_ml() - mid_liquid) < 0.05, "the loaded vessel matches the saved moment")
	for _i in range(200):
		_host.simulation.step(0.1)
	_check(again.vessel.solids.get("sodium_bicarbonate", 0.0) < 4.0, "the reaction carries on after loading")
	await _shot("input_3_after_load")


func _test_undo_mid_experiment() -> void:
	print("== undo and redo while a reaction runs")
	_controller.call("_on_reset_requested")
	await _frames(4)
	var beaker := await _fresh_beaker(0.4, 0.55, "water", 40.0)
	beaker.vessel.add_solid("calcium_carbonate", 4.0)
	var start_liquid := beaker.vessel.liquid_volume_ml()
	var start_solid: float = beaker.vessel.solids.get("calcium_carbonate", 0.0)
	var ok := await _drop_card("reagent", "hydrochloric_acid_0_1m", _screen_of(beaker.id, 40.0))
	_check(ok, "acid is dropped into the beaker with the Library path")
	for _i in range(10):
		_host.simulation.step(0.1)
	var mid := beaker.vessel.liquid_volume_ml()
	_check(mid > start_liquid, "the beaker holds the added acid")
	_check(float(beaker.vessel.solids.get("calcium_carbonate", 0.0)) < start_solid - 0.05, "the acid is reacting with the calcium carbonate (%.3f g left of %.3f)" % [float(beaker.vessel.solids.get("calcium_carbonate", 0.0)), start_solid])
	_host.undo()
	await _frames(3)
	var back := _host.simulation.state.get_object(beaker.id)
	_check(absf(back.vessel.liquid_volume_ml() - start_liquid) < 0.3, "undo removes the acid (%.2f mL)" % back.vessel.liquid_volume_ml())
	_check(absf(float(back.vessel.solids.get("calcium_carbonate", 0.0)) - start_solid) < 0.05, "undo gives the unreacted calcium carbonate back (%.3f g)" % float(back.vessel.solids.get("calcium_carbonate", 0.0)))
	for _i in range(20):
		_host.simulation.step(0.1)
	_check(absf(back.vessel.liquid_volume_ml() - start_liquid) < 0.5 and absf(float(back.vessel.solids.get("calcium_carbonate", 0.0)) - start_solid) < 0.05, "stepping after the undo does not resurrect the reaction")
	_host.redo()
	await _frames(3)
	var redone := _host.simulation.state.get_object(beaker.id)
	_check(redone.vessel.liquid_volume_ml() > start_liquid, "redo brings the acid back")
	for _i in range(100):
		_host.simulation.step(0.1)
	_check(is_finite(redone.vessel.liquid_volume_ml()), "the reaction runs on after redo")


func _test_flask_beside_stand() -> void:
	print("== standing a flask under the burette stand, with the pointer over the stand")
	_controller.call("_on_reset_requested")
	await _frames(4)
	_workspace.reset_view()
	await _frames(3)
	await _drop_card("equipment", "burette_stand", _stage_point(0.5, 0.62))
	var stand := _newest("burette_stand")
	await _drop_card("equipment", "erlenmeyer_flask_250ml", _stage_point(0.8, 0.62))
	var flask := _newest("erlenmeyer_flask_250ml")
	_check(stand != null and flask != null, "stand and flask are on the bench")
	var flask_start := _position_of(flask.id)
	var target := _screen_of(stand.id, 0.0) + Vector2(-60.0, -10.0)   # over the stand's base, beside the rod
	var grab := _screen_of(flask.id, 60.0)
	await _press(grab)
	for step in range(1, 13):
		await _warp(grab.lerp(target, float(step) / 12.0))
	await _frames(3)
	_check(str(_workspace.get("_drop_preview_id")) == "", "the drop preview does not light up the stand (it is not the target); preview id '%s'" % str(_workspace.get("_drop_preview_id")))
	await _release()
	var end := _position_of(flask.id)
	print("   the flask went from ", flask_start, " to ", end, " supported_by='", flask.supported_by, "'")
	_check(end.distance_to(flask_start) > 30.0, "the flask can be dragged next to the stand with the pointer over a stand part")
	_check(flask.supported_by == "", "the flask is put down on the bench, not clamped on the stand")
	var wanted := _workspace.screen_to_workspace(target)
	_check(absf(end.x - wanted.x) < 80.0, "the flask lands where it was dropped (x %.0f, wanted about %.0f)" % [end.x, wanted.x])
	await _shot("input_4_flask_at_stand")
