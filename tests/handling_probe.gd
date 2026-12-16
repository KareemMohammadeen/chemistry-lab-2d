extends Node
## Visual probe for the burette stand and tongs in the real main scene (needs a display, see ui_probe.gd).
## Drops two beakers, a salt bridge and the meter from the Library path, fills them, wires them with the real
## Connect action and clicks, closes the load and writes screenshots.
##   xvfb-run -s "-screen 0 1920x1080x24" godot --path . --rendering-driver vulkan res://tests/handling_probe.tscn -- <outdir>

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
	var centre := iface.get_stage_rect().get_center()
	var before := host.simulation.state.objects.size()
	for entry in [["burette_stand", Vector2(-200.0, 60.0)], ["erlenmeyer_flask_250ml", Vector2(-200.0, 60.0)], ["tongs", Vector2(150.0, 60.0)], ["burette_50ml", Vector2(0.0, 60.0)]]:
		controller.on_library_item_dropped({"kind": "equipment", "id": entry[0]}, centre + (entry[1] as Vector2))
		await _frames(3)
	_check(host.simulation.state.objects.size() == before + 4, "four items are created from the Library path")
	var created: Array = host.simulation.state.objects.values().slice(before)
	var stand: LabObject = created[0]
	var flask: LabObject = created[1]
	var burette: LabObject = created[3]
	burette.vessel.add_liquid("sodium_hydroxide_0_1m", 40.0)
	flask.vessel.add_liquid("hydrochloric_acid_0_1m", 25.0)
	await _frames(5)
	# Drop the burette on the stand with the real drop path.
	var stand_view := workspace.get("_views")[stand.id] as EquipmentView
	var place := PlaceCommand.new()
	place.context = InteractionContext.create(&"place", burette.id, stand.id, {"device": "test"}, {"mode": PlaceCommand.MODE_SUPPORT}, host.simulation.state.time_s)
	var result := host.submit(place)
	await _frames(5)
	var clamped := result.is_success and burette.supported_by == stand.id
	_check(clamped, "a burette placed on the stand is clamped by it")
	_check(workspace.object_id_at(stand_view.get_global_transform_with_canvas() * Vector2(0.0, -60.0)) != stand.id, "the empty air between rod and flask does not belong to the stand")
	await _frames(10)
	await _shot("handling_1_stand")
	# The Library cards for the equipment added this session need real icons.
	var library := iface.library
	await _frames(2)
	for node in library.find_children("*", "ScrollContainer", true, false):
		var holder := node as ScrollContainer
		for card in library.get("_cards"):
			if str(card.get("key")) == "burette_stand":
				holder.ensure_control_visible(card)
	await _frames(6)
	await _shot("handling_2_library_equipment")
