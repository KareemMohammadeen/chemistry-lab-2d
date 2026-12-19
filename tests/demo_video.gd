extends Node
## Scripted demo walkthrough of the real application (not a test): it drives the main scene with real input events
## and the Library drop path, shows a caption bar and a cursor, and is meant to be recorded with Godot's movie maker:
##   xvfb-run -s "-screen 0 1920x1080x24" godot --path . --rendering-driver vulkan --resolution 1280x720 \
##       --write-movie demo.avi --fixed-fps 30 res://tests/demo_video.tscn

var _out_dir := "/tmp/input"
var _failures := 0
var _main: Node
var _iface: LabInterface
var _workspace: LabWorkspace
var _controller: InteractionController
var _host: SimulationHost
var _last_mouse := Vector2.ZERO


var _caption: Label
var _cursor: Control
var _cursor_label: Label
var _shown_pointer := Vector2(960.0, 540.0)


func _ready() -> void:
	_main = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(_main)
	var layer := CanvasLayer.new()
	layer.layer = 100
	add_child(layer)
	_build_overlay(layer)
	await _frames(8)
	EventBus.feedback_message_requested.connect(func(message: String, severity: StringName) -> void: print("   toast[%s]: %s" % [severity, message]))
	await _run_demo()
	get_tree().quit(0)


func _build_overlay(layer: CanvasLayer) -> void:
	var bar := PanelContainer.new()
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.07, 0.11, 0.88)
	style.set_corner_radius_all(10)
	style.content_margin_left = 24.0
	style.content_margin_right = 24.0
	style.content_margin_top = 10.0
	style.content_margin_bottom = 12.0
	style.border_color = Color(0.2, 0.75, 0.8, 0.9)
	style.set_border_width_all(2)
	bar.add_theme_stylebox_override("panel", style)
	bar.anchor_left = 0.5
	bar.anchor_right = 0.5
	bar.anchor_top = 1.0
	bar.anchor_bottom = 1.0
	bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bar.offset_top = -28.0
	bar.offset_bottom = -28.0
	_caption = Label.new()
	_caption.add_theme_font_size_override("font_size", 30)
	_caption.add_theme_color_override("font_color", Color(0.93, 0.97, 1.0))
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_caption.custom_minimum_size = Vector2(1100.0, 0.0)
	_caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bar.add_child(_caption)
	bar.visible = false
	layer.add_child(bar)
	_caption.set_meta("bar", bar)
	_cursor = Control.new()
	_cursor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cursor.draw.connect(func() -> void:
		var tip := Vector2.ZERO
		_cursor.draw_colored_polygon(PackedVector2Array([tip, tip + Vector2(0, 30), tip + Vector2(8, 23), tip + Vector2(15, 36), tip + Vector2(21, 33), tip + Vector2(14, 21), tip + Vector2(24, 21)]), Color(1, 1, 1, 0.97))
		_cursor.draw_polyline(PackedVector2Array([tip, tip + Vector2(0, 30), tip + Vector2(8, 23), tip + Vector2(15, 36), tip + Vector2(21, 33), tip + Vector2(14, 21), tip + Vector2(24, 21), tip]), Color(0, 0, 0, 0.9), 2.0))
	layer.add_child(_cursor)
	_cursor_label = Label.new()
	_cursor_label.add_theme_font_size_override("font_size", 22)
	_cursor_label.add_theme_color_override("font_color", Color(1, 0.95, 0.6))
	_cursor_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_cursor_label.add_theme_constant_override("outline_size", 6)
	_cursor_label.position = Vector2(26.0, 30.0)
	_cursor.add_child(_cursor_label)


func _process(_delta: float) -> void:
	if _cursor != null:
		_cursor.position = _pointer
		_cursor.queue_redraw()


## Shows `text` in the caption bar; an empty string hides it.
func _say(text: String) -> void:
	var bar := _caption.get_meta("bar") as Control
	bar.visible = text != ""
	_caption.text = text


## Lets the scene run for `seconds` of recorded time; each frame also advances the simulation by `extra_sim` s.
func _hold(seconds: float, extra_sim: float = 0.0) -> void:
	for _i in range(int(seconds * 30.0)):
		if extra_sim > 0.0:
			_host.simulation.step(extra_sim)
		await get_tree().process_frame


## Moves the visible cursor (and the real pointer) in a smooth line.
func _glide(to: Vector2, frames: int = 24) -> void:
	var from := _pointer
	for i in range(1, frames + 1):
		var t := float(i) / float(frames)
		t = t * t * (3.0 - 2.0 * t)
		_pointer = from.lerp(to, t)
		await get_tree().process_frame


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


# ---------------------------------------------------------------- the walkthrough
func _run_demo() -> void:
	# 1. Welcome screen
	_pointer = Vector2(960.0, 700.0)
	_say("Chemistry Lab - a virtual chemistry laboratory for school students and teachers")
	await _hold(5.0 if OS.get_cmdline_user_args().is_empty() else 0.5)
	_main.call("_on_welcome_mode_selected", "student")
	await _frames(6)
	_iface = _main.get("lab_interface") as LabInterface
	_workspace = _main.get("workspace") as LabWorkspace
	_controller = _main.get("_controller")
	_host = _main.get("_host")
	_iface.library.visible = true
	await _frames(6)
	var only := OS.get_cmdline_user_args()  # optional scene names, for re-recording one scene
	for entry in [["interface", _scene_interface], ["heating", _scene_heating_cooling], ["reactions1", _scene_reactions_1], ["reactions2", _scene_reactions_2],
			["magnesium", _scene_magnesium], ["galvanic", _scene_galvanic], ["titration", _scene_titration_electrolysis]]:
		if only.is_empty() or only.has(entry[0]):
			await (entry[1] as Callable).call()
	_pointer = Vector2(960.0, 540.0)
	_say("Chemistry Lab - every reaction is data-driven, sourced and balanced. Work in progress.")
	await _hold(5.0)


func _reset() -> void:
	_controller.call("_on_reset_requested")
	_workspace.reset_view()
	await _frames(6)


func _scene_interface() -> void:
	await _reset()
	_say("Library of chemicals and equipment on the left, an infinite lab bench in the middle, Inspector on the right")
	await _glide(_stage_point(0.5, 0.45), 30)
	await _hold(6.0)
	_say("Drag glassware, instruments and chemicals from the Library onto the bench")
	await _hold(3.0)


## Drags a Library card to `target` with a visible cursor, then drops it with the real drop path.
func _drag_card(kind: String, key: String, target: Vector2) -> bool:
	var card := _card(kind, key)
	var searched := false
	if card == null and kind == "reagent":
		# Not in the classroom list: find it with the Library search box, like a student would.
		var chemical := _host.database.get_chemical(key)
		if chemical != null:
			var query := String(chemical.display_name).strip_edges()
			var edit := _iface.library.get("_search_edit") as LineEdit
			edit.text = query
			_iface.library.call("_on_search_changed", query)
			await _frames(6)
			card = _card(kind, key)
			searched = card != null
	if card == null:
		print("   no card for ", kind, " ", key)
		return false
	var from: Vector2 = await _card_point(card)
	await _glide(from, 14)
	_cursor_label.text = key.replace("_", " ").replace(" 0 1m", " 0.1 M")
	await _hold(0.25)
	await _glide(target, 22)
	var ok := await _drop_card(kind, key, target)
	_cursor_label.text = ""
	if searched:
		(_iface.library.get("_search_edit") as LineEdit).text = ""
		_iface.library.call("_on_search_changed", "")
		await _frames(4)
	await _hold(0.35)
	return ok


func _place_beaker(fx: float, fy: float) -> LabObject:
	await _drag_card("equipment", "beaker_250ml", _stage_point(fx, fy))
	return _newest("beaker_250ml")


## Picks `item` up with the real mouse and puts it down on `support` (a plate or burner).
func _stand_on(item: LabObject, support: LabObject) -> bool:
	var tops := [150.0, 130.0, 170.0, 110.0] if support.equipment_id == "bunsen_burner" else [60.0, 80.0, 45.0, 100.0]
	for top in tops:
		var grab := -1.0
		for candidate in [20.0, 30.0, 12.0, 40.0, 6.0, 50.0]:
			var point := _screen_of(item.id, candidate)
			if _workspace.object_id_at(_workspace.screen_to_workspace(point)) == item.id:
				grab = candidate
				break
		if grab < 0.0:
			break
		var from := _screen_of(item.id, grab)
		await _glide(from, 18)
		await _mouse_drag_to(from, _screen_of(support.id, top + grab), MOUSE_BUTTON_LEFT, 26)
		await _hold(0.3)
		print("   stand attempt top=", top, " grab=", grab, " supported_by='", item.supported_by, "' pos=", item.position)
		if item.supported_by == support.id:
			return true
	print("   could not stand ", item.id, " on ", support.id)
	return false


func _select(item: LabObject) -> void:
	_controller.call("_select", item.id)
	await _frames(3)


func _heater(item: LabObject, target_c: float) -> void:
	await _select(item)
	_controller.call("_on_action_requested", &"set_heater", {"power": "on", "target_c": target_c})
	await _frames(2)


func _scene_heating_cooling() -> void:
	await _reset()
	_say("Heating and cooling: a hot plate and a cooling plate")
	await _drag_card("equipment", "hot_plate_basic", _stage_point(0.22, 0.74))
	await _drag_card("equipment", "cold_plate_basic", _stage_point(0.74, 0.74))
	var hot := _newest("hot_plate_basic")
	var cold := _newest("cold_plate_basic")
	var b1 := await _place_beaker(0.22, 0.30)
	var b2 := await _place_beaker(0.74, 0.30)
	_say("Stand a beaker on each plate with the mouse, then add water")
	await _stand_on(b1, hot)
	await _stand_on(b2, cold)
	await _drag_card("reagent", "water", _screen_of(b1.id, 40.0))
	await _drag_card("reagent", "water", _screen_of(b2.id, 40.0))
	_say("Switch the hot plate to 110 C and the cooling plate to -10 C")
	await _heater(hot, 110.0)
	await _heater(cold, -10.0)
	await _select(b1)
	_say("Time-lapse: the water on the hot plate warms, then boils and steams")
	await _hold(14.0, 0.5)
	_say("Boiling at about 100 C (the thermometer reading follows the real temperature)")
	await _hold(5.0, 0.5)
	await _select(b2)
	_say("The water on the cooling plate cools below 0 C and freezes to ice")
	await _hold(13.0, 0.5)
	await _hold(3.0, 0.5)


func _add(item: LabObject, key: String) -> void:
	await _drag_card("reagent", key, _screen_of(item.id, 40.0))


func _scene_reactions_1() -> void:
	await _reset()
	_say("Reactions with visible effects (1): gas release, precipitate, colour")
	var gas := await _place_beaker(0.22, 0.62)
	var cu := await _place_beaker(0.5, 0.62)
	var fe := await _place_beaker(0.78, 0.62)
	_say("Gas: hydrochloric acid + baking soda releases carbon dioxide (fizzing)")
	await _add(gas, "hydrochloric_acid_0_1m")
	await _add(gas, "sodium_bicarbonate")
	await _select(gas)
	await _hold(7.0, 0.1)
	_say("Precipitate: copper(II) sulfate + sodium hydroxide gives blue copper(II) hydroxide")
	await _add(cu, "copper_ii_sulfate_0_1m")
	await _add(cu, "sodium_hydroxide_0_1m")
	await _select(cu)
	await _hold(7.0, 0.1)
	_say("Precipitate: iron(III) chloride + sodium hydroxide gives red-brown iron(III) hydroxide")
	await _add(fe, "iron_iii_chloride_0_1m")
	await _add(fe, "sodium_hydroxide_0_1m")
	await _select(fe)
	await _hold(7.0, 0.1)
	_say("Every beaker keeps a 'What happened' log that explains the reaction")
	await _hold(4.0)


func _scene_reactions_2() -> void:
	await _reset()
	_say("Reactions with visible effects (2): yellow precipitate and indicator colour change")
	var pb := await _place_beaker(0.25, 0.62)
	var ind := await _place_beaker(0.7, 0.62)
	_say("Lead(II) nitrate + potassium iodide gives a bright yellow lead(II) iodide precipitate")
	await _add(pb, "lead_ii_nitrate_0_1m")
	await _add(pb, "potassium_iodide_0_1m")
	await _select(pb)
	await _hold(7.0, 0.1)
	_say("Acid-base indicator: phenolphthalein is colourless in acid and turns pink in base")
	await _add(ind, "hydrochloric_acid_0_1m")
	await _add(ind, "phenolphthalein_indicator")
	await _hold(3.0, 0.1)
	await _add(ind, "sodium_hydroxide_0_1m")
	await _add(ind, "sodium_hydroxide_0_1m")
	await _select(ind)
	await _hold(7.0, 0.1)


func _scene_magnesium() -> void:
	await _reset()
	_say("Bunsen burner and magnesium: burning magnesium in a porcelain dish")
	await _drag_card("equipment", "bunsen_burner", _stage_point(0.6, 0.8))
	await _drag_card("equipment", "evaporating_dish_porcelain", _stage_point(0.3, 0.5))
	var burner := _newest("bunsen_burner")
	var dish := _newest("evaporating_dish_porcelain")
	await _stand_on(dish, burner)
	await _drag_card("reagent", "magnesium", _screen_of(dish.id, 20.0))
	await _select(dish)
	await _hold(3.0)
	_say("Light the burner: magnesium ignites at about 650 C with a brilliant white flame")
	await _heater(burner, 1649.0)
	await _hold(9.0, 0.5)
	await _select(dish)
	_say("The product is magnesium oxide, a white ash (2 Mg + O2 -> 2 MgO)")
	await _hold(9.0, 0.5)


func _scene_galvanic() -> void:
	await _reset()
	_say("Galvanic (Daniell) cell: zinc and copper half-cells, a salt bridge and a voltmeter")
	var zn := await _place_beaker(0.2, 0.62)
	var cu := await _place_beaker(0.52, 0.62)
	await _drag_card("reagent", "zinc_sulfate_0_1m", _screen_of(zn.id, 40.0))
	await _drag_card("reagent", "copper_ii_sulfate_0_1m", _screen_of(cu.id, 40.0))
	await _drag_card("reagent", "zinc", _screen_of(zn.id, 40.0))
	await _drag_card("reagent", "copper", _screen_of(cu.id, 40.0))
	await _drag_card("equipment", "salt_bridge", _stage_point(0.36, 0.25))
	await _drag_card("equipment", "galvanic_meter", _stage_point(0.8, 0.3))
	var bridge := _newest("salt_bridge")
	var meter := _newest("galvanic_meter")
	bridge.vessel.add_liquid("potassium_nitrate_0_1m", 15.0)
	_say("Connect the bridge and the meter to both beakers by clicking them")
	for part in [bridge, meter]:
		await _select(part)
		_controller.call("_on_action_requested", &"connect", {})
		await _frames(2)
		for beaker in [zn, cu]:
			await _glide(_screen_of(beaker.id, 60.0), 18)
			await _click_at(_screen_of(beaker.id, 60.0))
	await _hold(2.0)
	await _select(meter)
	_say("The meter shows the cell voltage (about 1.10 V) from sourced standard potentials")
	await _hold(5.0)
	_controller.call("_on_action_requested", &"power", {})
	_say("Close the circuit: zinc dissolves, copper plates out, and the cell discharges")
	await _hold(12.0, 1.0)
	_say("Undo and redo work at any moment, even in the middle of an experiment")
	await _hold(1.5)
	_host.undo()
	await _hold(2.0)
	_host.redo()
	await _hold(2.0)


func _scene_titration_electrolysis() -> void:
	await _reset()
	_say("Titration and electrolysis")
	await _drag_card("equipment", "electrolysis_cell", _stage_point(0.22, 0.6))
	await _drag_card("equipment", "burette_stand", _stage_point(0.62, 0.62))
	await _drag_card("equipment", "burette_50ml", _stage_point(0.62, 0.3))
	await _drag_card("equipment", "erlenmeyer_flask_250ml", _stage_point(0.82, 0.62))
	var cell := _newest("electrolysis_cell")
	var burette := _newest("burette_50ml")
	var flask := _newest("erlenmeyer_flask_250ml")
	cell.vessel.add_liquid("copper_ii_sulfate_0_1m", 80.0)
	burette.vessel.add_liquid("sodium_hydroxide_0_1m", 40.0)
	flask.vessel.add_liquid("hydrochloric_acid_0_1m", 40.0)
	flask.vessel.add_liquid("phenolphthalein_indicator", 0.3)
	await _select(cell)
	_say("Electrolysis of copper(II) sulfate: copper plates on the cathode while the power is on")
	_controller.call("_on_action_requested", &"power", {})
	await _hold(10.0, 1.0)
	await _select(flask)
	_say("Titration: sodium hydroxide from the burette neutralises the acid; phenolphthalein turns pink at the end point")
	flask.vessel.add_liquid("sodium_hydroxide_0_1m", 42.0)
	await _hold(8.0, 0.2)


func _click_at(point: Vector2) -> void:
	await _warp(point)
	await _press(point)
	await _frames(2)
	await _release()
	await _frames(2)
