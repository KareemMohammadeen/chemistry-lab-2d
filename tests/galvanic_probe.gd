extends Node
## Visual/behaviour probe for the galvanic cell in the real main scene (needs a display, see ui_probe.gd).
## Drops two beakers, a salt bridge and the meter from the Library path, fills them, wires them with the real
## Connect action and clicks, closes the load and writes screenshots.
##   xvfb-run -s "-screen 0 1920x1080x24" godot --path . --rendering-driver vulkan res://tests/galvanic_probe.tscn -- <outdir>

var _out_dir := "/tmp/probe"
var _failures := 0
var _main: Node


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
	await _run()
	print("PROBE DONE failures=%d" % _failures)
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


func _click(position: Vector2) -> void:
	Input.warp_mouse(get_viewport().get_final_transform() * position)
	await _frames(3)
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	event.position = get_viewport().get_final_transform() * get_viewport().get_mouse_position()
	event.global_position = event.position
	get_viewport().push_input(event)
	await _frames(2)
	event.pressed = false
	event.button_mask = 0
	get_viewport().push_input(event)
	await _frames(2)


func _screen_point(workspace: LabWorkspace, object_id: String, local: Vector2) -> Vector2:
	var view := workspace.get("_views")[object_id] as EquipmentView
	return view.get_global_transform_with_canvas() * local


func _run() -> void:
	var iface := _main.get("lab_interface") as LabInterface
	var workspace := _main.get("workspace") as LabWorkspace
	var controller: InteractionController = _main.get("_controller")
	var host: SimulationHost = _main.get("_host")
	var window := get_window()
	window.mode = Window.MODE_WINDOWED
	window.size = Vector2i(1600, 900)
	await _frames(6)
	var stage := iface.get_stage_rect()
	var centre := stage.get_center()
	var before := host.simulation.state.objects.size()
	for entry in [["beaker_250ml", Vector2(-330.0, 40.0)], ["beaker_250ml", Vector2(330.0, 40.0)], ["salt_bridge", Vector2(0.0, 140.0)], ["galvanic_meter", Vector2(0.0, -80.0)]]:
		controller.on_library_item_dropped({"kind": "equipment", "id": entry[0]}, centre + (entry[1] as Vector2))
		await _frames(3)
	_check(host.simulation.state.objects.size() == before + 4, "four items are created from the Library path")
	var created: Array = host.simulation.state.objects.values().slice(before)
	var zinc_cell: LabObject = created[0]
	var copper_cell: LabObject = created[1]
	var bridge: LabObject = created[2]
	var meter: LabObject = created[3]
	_check(bridge.equipment_id == "salt_bridge" and meter.equipment_id == "galvanic_meter", "bridge and meter are the equipment dropped")
	zinc_cell.vessel.add_liquid("zinc_sulfate_0_1m", 100.0)
	zinc_cell.vessel.add_solid("zinc", 6.0)
	copper_cell.vessel.add_liquid("copper_ii_sulfate_0_1m", 100.0)
	copper_cell.vessel.add_solid("copper", 6.0)
	bridge.vessel.add_liquid("potassium_nitrate_0_1m", 15.0)
	await _frames(20)
	await _shot("galvanic_1_unwired")
	# Wire the bridge with the real action and real clicks.
	controller.call("_select", bridge.id)
	controller.call("_on_action_requested", &"connect", {})
	await _frames(2)
	await _click(_screen_point(workspace, zinc_cell.id, Vector2(0.0, -60.0)))
	await _click(_screen_point(workspace, copper_cell.id, Vector2(0.0, -60.0)))
	_check(bridge.links.size() == 2, "clicking the two beakers wires the bridge (%s)" % str(bridge.links))
	controller.call("_select", meter.id)
	controller.call("_on_action_requested", &"connect", {})
	await _click(_screen_point(workspace, zinc_cell.id, Vector2(0.0, -60.0)))
	await _click(_screen_point(workspace, copper_cell.id, Vector2(0.0, -60.0)))
	_check(meter.links.size() == 2, "clicking the two beakers wires the meter")
	await _frames(10)
	var status := host.simulation.galvanic_status(meter.id)
	_check(bool(status["complete"]), "the circuit is complete (%s)" % status["reason"])
	_check(absf(float((status["analysis"] as Dictionary)["e_cell_v"]) - 1.1018) < 0.01, "the meter reads about 1.10 V")
	await _shot("galvanic_2_wired")
	# The wired bridge is still clickable where it is drawn.
	var bridge_view := workspace.get("_views")[bridge.id] as EquipmentView
	var tip_a: Vector2 = bridge_view.link_tips[0]
	var tip_b: Vector2 = bridge_view.link_tips[1]
	var arch_local := Vector2((tip_a.x + tip_b.x) * 0.5, minf(tip_a.y, tip_b.y) - 40.0)
	var picked := workspace.object_id_at(bridge_view.get_transform() * arch_local)
	_check(picked == bridge.id, "the drawn salt bridge arch picks the bridge (picked %s)" % picked)
	var zinc_view := workspace.get("_views")[zinc_cell.id] as EquipmentView
	var on_leg := workspace.object_id_at(zinc_view.get_transform() * Vector2(14.0, -60.0))
	_check(on_leg == zinc_cell.id, "a point on the bridge leg inside the beaker still picks the beaker (picked %s)" % on_leg)
	controller.call("_select", meter.id)
	controller.call("_on_action_requested", &"power", {})
	await _frames(4)
	_check(meter.power_on, "the load switch closes from the Inspector action")
	host.simulation.step(0.1)
	for _i in range(300):
		host.simulation.step(1.0)
	await _frames(10)
	await _shot("galvanic_3_discharging")
	_check(float(zinc_cell.vessel.solids["zinc"]) < 6.0 and float(copper_cell.vessel.solids["copper"]) > 6.0, "the electrodes changed during discharge")
	# Dragging a beaker keeps the bridge attached to it.
	host.simulation.move_object(copper_cell.id, copper_cell.position + Vector2(60.0, 0.0))
	await _frames(6)
	_check(bridge.links.size() == 2, "moving a beaker keeps the bridge wired")
	await _shot("galvanic_4_moved")
	# Undo restores the earlier state.
	_check(host.undo().is_success, "undo works with a circuit")
	await _frames(6)
	await _shot("galvanic_5_after_undo")


