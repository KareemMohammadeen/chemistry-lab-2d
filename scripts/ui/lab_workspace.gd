class_name LabWorkspace
extends Node2D
## The fixed front view of the laboratory: draws the wall, shelves and bench, keeps one
## EquipmentView per simulated object, and answers "what is under the pointer?" for the
## interaction controller. It displays the simulation and never changes it.

## Depth layering inside the workspace. The workspace lives inside the clipped stage slot of the UI
## tree, so its z values are compared with every other canvas item. The backdrop is drawn at z 0
## (above the stage frame's panel, which is drawn earlier in the tree); equipment sits in
## [VIEW_Z_BASE - VIEW_Z_SPAN, VIEW_Z_BASE + VIEW_Z_SPAN] so it is always above the backdrop,
## however far from the origin it is; drag/reference/effects stay above that. The y-to-z
## mapping is clamped because Godot rejects z_index values outside +-4096.
const VIEW_Z_BASE := 1000
const VIEW_Z_SPAN := 800
const SPECIMEN_Z := 1850
const SPECIMEN_DRAG_Z := 1940
const DRAG_Z := 1950
## Longest support/insertion chain followed when ordering views (a beaker on a plate is depth 1).
const MAX_RELATION_DEPTH := 8
const WALL_TILE_PX := 110.0
const BENCH_GRID_SPACING := 80.0
const SHELF_THICKNESS := 14.0
const SHELF_OVERHANG := 46.0
const SHELF_LABEL_SIZE := 13
## The backdrop is painted far beyond the laboratory canvas so a wide or tall window never shows bare edges.
const STAGE_EXTENT_X := 3000.0
const STAGE_EXTENT_UP := 700.0
const STAGE_EXTENT_DOWN := 700.0
const LIGHT_LAYERS := 7
const ELLIPSE_STEPS := 40
const BENCH_APRON_PX := 14.0
const DROP_BAND_HALF_HEIGHT := 6.0
const SUPPORT_REACH_ABOVE := 70.0
const SUPPORT_REACH_BELOW := 50.0
const BENCH_EDGE_THICKNESS := 6.0
const BENCH_SHADOW_PX := 46.0
const EMPTY_PAN_THRESHOLD_PX := 10.0
const KEY_PAN_STEP_PX := 60.0
const KEY_ZOOM_FACTOR := 1.15
const SHELF_SHADOW_PX := 40.0

@export var view_scene: PackedScene
@export var views_root: Node2D
@export var stream_overlay: StreamOverlay

var _host: SimulationHost
var _views: Dictionary = {}
var _selected_id: String = ""
var _hovered_id: String = ""
var _drag_id: String = ""
var _drag_anchor: Vector2 = Vector2.ZERO
var _drag_tilt_target: float = 0.0
var _drop_preview_id: String = ""
var _drop_preview_valid: bool = false
var _drop_preview_surface_id: String = ""
signal view_changed(zoom_percent: int)

var _stage_rect: Rect2 = Rect2()
var _base_zoom: float = 1.0
var _zoom_factor: float = 1.0
var _pan_active: bool = false
## One-finger / left-button pan that starts on empty bench and only engages after a small move,
## so a plain click still deselects. Touch screens emulate the left button, so this is also
## the single-finger pan on tablets and phones.
var _empty_pan_candidate: bool = false
var _empty_pan_origin: Vector2 = Vector2.ZERO
var _empty_pan_active: bool = false
## Active touch points (index -> screen position) for two-finger pinch zoom and pan.
var _touches: Dictionary = {}
var _pinch_distance: float = 0.0
var _flash_overlay: ColorRect
var _flash_left_s: float = 0.0
## Holds the reference-only periodic-table samples dropped on the bench. They are not part of the
## simulation (and not saved), so they live in their own node and are removed whenever the lab is
## replaced (Reset, Open experiment); otherwise they would stay behind as ghosts of the old lab.
var _samples_root: Node2D


func bind(host: SimulationHost) -> void:
	_host = host
	EventBus.object_selected.connect(_on_object_selected)
	_host.simulation.observation_added.connect(_on_observation_added)
	# The views must follow the simulation the moment its state is replaced (Open experiment, Reset,
	# Undo/Redo), not on the next frame, so a click can never reach the view of an object that is gone.
	_host.simulation.state_restored.connect(_on_state_restored)
	_samples_root = Node2D.new()
	_samples_root.name = "ReferenceSamples"
	add_child(_samples_root)
	_flash_overlay = ColorRect.new()
	_flash_overlay.name = "VirtualDemoFlash"
	_flash_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flash_overlay.color = Color(1.0, 1.0, 1.0, 0.0)
	_flash_overlay.z_index = 3000
	_flash_overlay.visible = false
	add_child(_flash_overlay)
	queue_redraw()


func _process(delta: float) -> void:
	if _flash_left_s > 0.0:
		_flash_left_s = maxf(_flash_left_s - delta, 0.0)
		_update_flash_overlay()
	elif _flash_overlay != null and _flash_overlay.visible:
		_flash_overlay.visible = false
	if _host == null or _host.simulation == null:
		return
	var sim := _host.simulation
	_sync_view_set(sim)
	_apply_view_transforms(sim)


## Pushes anchor, depth and transform from the simulation into every view. Also run right after the
## state is replaced, so a rebuilt view is hit-testable at once instead of one frame later.
func _apply_view_transforms(sim: LabSimulation) -> void:
	for object_id in _views.keys():
		var view: EquipmentView = _views[object_id]
		var item := sim.state.get_object(str(object_id))
		view.anchor = _anchor_for(sim, item)
		view.link_tips = _link_tips_for(sim, item, view)
		view.z_index = _z_for(sim, item)
		view.is_being_dragged = str(object_id) == _drag_id
		view.is_drop_target = str(object_id) == _drop_preview_id
		view.drop_target_valid = _drop_preview_valid
		view.drag_tilt_target = _drag_tilt_target if str(object_id) == _drag_id else 0.0
		var inherited_lift := Vector2.ZERO
		if _drag_id != "" and item.inserted_in == _drag_id:
			var dragged_view := _views.get(_drag_id) as EquipmentView
			if dragged_view != null:
				inherited_lift = dragged_view.drag_lift_offset()
		view.position = view.anchor + view.visual_offset + view.drag_lift_offset() + inherited_lift
		view.rotation = view.visual_tilt + view.drag_rotation_offset()
		view.is_selected = str(object_id) == _selected_id
		view.is_hovered = str(object_id) == _hovered_id


## Makes the set of views match the simulation exactly: one view per object, built for that object's
## equipment. An object id is NOT a stable identity: opening a session, resetting the bench or an
## undo/redo that crosses a spawn replaces the whole state, and ids such as "obj_12" are then reused
## by different equipment. A view only caches the geometry of what it was bound to, so a view whose
## id survived but whose equipment did not would draw, and be hit-tested as, an object that is gone.
func _sync_view_set(sim: LabSimulation) -> void:
	for object_id in _views.keys():
		var stored: Variant = _views[object_id]
		var view: EquipmentView = null
		if is_instance_valid(stored):
			view = stored as EquipmentView
		var item := sim.state.get_object(str(object_id))
		if view == null or item == null or view.bound_equipment_id != item.equipment_id:
			_discard_view(object_id)
	for object_id in sim.state.objects.keys():
		if not _views.has(object_id):
			var view := view_scene.instantiate() as EquipmentView
			views_root.add_child(view)
			view.bind(sim, str(object_id))
			_views[object_id] = view


## Removes a view from the registry and from the scene tree at once. Leaving it in the tree until
## queue_free() runs would keep a drawn (and, for a moment, pickable) copy of a dead object around.
func _discard_view(object_id: Variant) -> void:
	var stored: Variant = _views.get(object_id)
	_views.erase(object_id)
	if not is_instance_valid(stored):
		return
	var view := stored as EquipmentView
	if view == null:
		return
	if view.get_parent() != null:
		view.get_parent().remove_child(view)
	view.queue_free()


## The state was replaced (setup loaded, session opened, undo, redo). Reconcile the views right away
## and drop every piece of transient view state that referred to objects which no longer exist.
func _on_state_restored() -> void:
	if _host == null or _host.simulation == null or view_scene == null or views_root == null:
		return
	var state := _host.simulation.state
	_sync_view_set(_host.simulation)
	_apply_view_transforms(_host.simulation)
	if _drag_id != "" and state.get_object(_drag_id) == null:
		_drag_id = ""
		_drag_tilt_target = 0.0
	if _drop_preview_id != "" and state.get_object(_drop_preview_id) == null:
		_drop_preview_id = ""
		_drop_preview_valid = false
		_drop_preview_surface_id = ""
	if _selected_id != "" and state.get_object(_selected_id) == null:
		_selected_id = ""
	if _hovered_id != "" and state.get_object(_hovered_id) == null:
		_hovered_id = ""
	queue_redraw()


func _anchor_for(sim: LabSimulation, item: LabObject) -> Vector2:
	if item.id == _drag_id:
		return _drag_anchor
	if item.links.size() == 2:
		# A wired object stands midway between its two beakers, following them while one is dragged.
		var first := sim.state.get_object(str(item.links[0]))
		var second := sim.state.get_object(str(item.links[1]))
		if first != null and second != null and first.links.is_empty() and second.links.is_empty():
			var first_anchor := _anchor_for(sim, first)
			var second_anchor := _anchor_for(sim, second)
			return Vector2((first_anchor.x + second_anchor.x) * 0.5, maxf(first_anchor.y, second_anchor.y))
	if _drag_id != "" and item.inserted_in == _drag_id:
		return _drag_anchor + sim.insert_offset(item)
	return item.position


## Where the legs of a wired salt bridge, or the leads of a wired meter, end, in the view's own coordinates:
## inside each beaker, on the side facing the other beaker (bridge) or away from it (leads).
func _link_tips_for(sim: LabSimulation, item: LabObject, view: EquipmentView) -> Array:
	var tips: Array = []
	if item.links.size() != 2:
		return tips
	var equipment := view.equipment_definition()
	var anchors: Array = []
	var heights: Array = []
	for linked_id in item.links:
		var linked := sim.state.get_object(str(linked_id))
		var linked_view := _views.get(str(linked_id)) as EquipmentView
		if linked == null or linked_view == null:
			return []
		anchors.append(_anchor_for(sim, linked))
		heights.append(linked_view.visual_height())
	for index in range(2):
		var here: Vector2 = anchors[index]
		var there: Vector2 = anchors[1 - index]
		var direction := 1.0 if there.x >= here.x else -1.0
		var height := float(heights[index])
		var tip := Vector2(here.x + direction * 14.0, here.y - height * 0.55) if equipment.is_salt_bridge() \
			else Vector2(here.x - direction * 14.0, here.y - height * 0.22)
		tips.append(tip - view.anchor)
	return tips


## `depth` stops a circular support/insertion chain (only possible in a hand-edited session file) from
## recursing forever; saved sessions with such a cycle are also refused by the session loader.
func _z_for(sim: LabSimulation, item: LabObject, depth: int = 0) -> int:
	if item.id == _drag_id:
		return DRAG_Z
	if _drag_id != "" and item.inserted_in == _drag_id:
		return DRAG_Z + 1
	var host_id := item.supported_by if item.supported_by != "" else item.inserted_in
	if host_id != "" and depth < MAX_RELATION_DEPTH:
		var host_item := sim.state.get_object(host_id)
		if host_item != null:
			return _z_for(sim, host_item, depth + 1) + 1
	return VIEW_Z_BASE + clampi(int(item.position.y), -VIEW_Z_SPAN, VIEW_Z_SPAN)


# ---------------------------------------------------------------- queries

## The top-most object under a point in laboratory pixels, or "". When `exclude_id` is set
## the caller is looking for a drop target: inserted items (a thermometer in a beaker) are
## skipped so that the vessel itself can be targeted.
func object_id_at(point: Vector2, exclude_id: String = "") -> String:
	if _host == null or _host.simulation == null or not is_point_on_stage(point):
		return ""
	var state := _host.simulation.state
	var hits: Array = []
	for object_id in _views.keys():
		var view: EquipmentView = _views[object_id]
		if str(object_id) == exclude_id or str(object_id) == _drag_id:
			continue
		# A view whose object no longer exists is a leftover and must never answer a pick.
		if state.get_object(str(object_id)) == null:
			continue
		if view.contains_point(point):
			hits.append(view)
	if hits.is_empty():
		return ""
	hits.sort_custom(_is_drawn_above)
	# A wired bridge or meter passes in front of the beakers it joins; a point on a beaker still belongs to the
	# beaker, so the legs never steal its clicks or drops.
	var plain: Array = []
	for candidate in hits:
		var hit_item := state.get_object((candidate as EquipmentView).object_id)
		var hit_equipment := _host.simulation.database.get_equipment(hit_item.equipment_id) if hit_item != null else null
		if hit_equipment == null or not hit_equipment.is_galvanic_link():
			plain.append(candidate)
	if not plain.is_empty() and plain.size() < hits.size():
		hits = plain
	if exclude_id != "":
		for candidate in hits:
			var item := _host.simulation.state.get_object((candidate as EquipmentView).object_id)
			if item != null and item.inserted_in == "":
				return (candidate as EquipmentView).object_id
	return (hits[0] as EquipmentView).object_id


## Ordering used for picking: higher z is painted on top; equal z falls back to sibling order (a later
## sibling is painted on top). A pick therefore always agrees with what is on screen, instead of
## depending on the arbitrary order sort_custom() gives to equal elements.
func _is_drawn_above(a: EquipmentView, b: EquipmentView) -> bool:
	if a.z_index != b.z_index:
		return a.z_index > b.z_index
	return a.get_index() > b.get_index()


## The visible stage in screen (canvas) coordinates. The workspace is a child of the clipped stage slot,
## so the slot's own rectangle is exactly what is painted. It is read live from the slot, not from a copy
## pushed in by Main once per layout change, so a hit test can never use a stale rectangle.
func visible_stage_rect() -> Rect2:
	var slot := get_parent() as Control
	if slot != null and slot.is_inside_tree():
		var slot_transform := slot.get_global_transform_with_canvas()
		return Rect2(slot_transform.origin, slot_transform.basis_xform(slot.size))
	return _stage_rect


## True when a laboratory-pixel point is inside the visible stage. Anything outside it (under a
## panel, behind the header, scrolled off screen) is not clickable, whatever its visibility.
func is_point_on_stage(point: Vector2) -> bool:
	return is_screen_point_on_stage(get_global_transform_with_canvas() * point)


## True when a screen (viewport) position is inside the visible stage.
func is_screen_point_on_stage(screen_point: Vector2) -> bool:
	if not is_visible_in_tree():
		return false
	var stage := visible_stage_rect()
	return stage.size.x > 0.0 and stage.size.y > 0.0 and stage.has_point(screen_point)


## The appliance (hot plate) whose top the dragged object's base point is over, or "".
func support_target_at(source_id: String, base_point: Vector2) -> String:
	var sim := _host.simulation
	var source := sim.state.get_object(source_id)
	var source_equipment := sim.database.get_equipment(source.equipment_id)
	if not bool(source_equipment.placement.get("support", false)):
		return ""
	# Several appliances can overlap sideways (a burner beside a hot plate): the nearest top wins.
	var best_id := ""
	var best_distance := INF
	for object_id in sim.state.objects.keys():
		var candidate: LabObject = sim.state.objects[object_id]
		if candidate.id == source_id:
			continue
		var candidate_equipment := sim.database.get_equipment(candidate.equipment_id)
		if candidate_equipment.support.is_empty():
			continue
		if not candidate_equipment.can_support(source_equipment):
			continue
		var top := candidate.position.y + float(candidate_equipment.support.get("top_offset_y", 0.0))
		var half := float(candidate_equipment.support.get("half_width", 0.0))
		if absf(base_point.x - candidate.position.x) <= half \
				and base_point.y >= top - SUPPORT_REACH_ABOVE and base_point.y <= top + SUPPORT_REACH_BELOW:
			var distance := Vector2(base_point.x - candidate.position.x, base_point.y - top).length_squared()
			if distance < best_distance:
				best_distance = distance
				best_id = candidate.id
	return best_id


## Fits the starting lab coordinate area into the stage once, then the operator can pan/zoom
## freely. The original canvas only defines the starting camera view, not a placement boundary.
## `rect` is the visible stage in SCREEN (canvas) coordinates. The workspace is a child of the stage
## slot, so its own `position` is relative to the slot's top-left corner.
func fit_to_rect(rect: Rect2) -> void:
	if _host == null or _host.database == null or rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return
	_stage_rect = rect
	var canvas := _host.database.layout.canvas_size
	_base_zoom = maxf(minf(rect.size.x / canvas.x, rect.size.y / canvas.y), 0.01)
	_zoom_factor = 1.0
	scale = Vector2.ONE * _base_zoom
	position = (rect.size - canvas * _base_zoom) * 0.5
	view_changed.emit(100)
	queue_redraw()


func screen_to_workspace(screen_position: Vector2) -> Vector2:
	return get_global_transform_with_canvas().affine_inverse() * screen_position


## Called whenever the stage moves or is resized. Moving the slot already moves the workspace (it is
## its child), so only the screen-space rect used for clipping, hit tests and drawing is refreshed.
func update_stage_rect(rect: Rect2) -> void:
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return
	_stage_rect = rect
	queue_redraw()


func zoom_by(factor: float) -> void:
	if _stage_rect.size.x > 0.0 and is_finite(factor) and factor > 0.0:
		zoom_at_screen(_stage_rect.get_center(), factor)


func zoom_at_screen(screen_position: Vector2, factor: float) -> void:
	if not is_finite(factor) or factor <= 0.0:
		return
	var anchor := screen_to_workspace(screen_position)
	var wanted := clampf(scale.x * factor, _base_zoom * 0.30, _base_zoom * 4.0)
	if is_equal_approx(wanted, scale.x):
		return
	scale = Vector2.ONE * wanted
	var after_screen := get_global_transform_with_canvas() * anchor
	var screen_delta := screen_position - after_screen
	position += get_viewport().get_canvas_transform().basis_xform_inv(screen_delta)
	_zoom_factor = wanted / _base_zoom
	view_changed.emit(roundi(_zoom_factor * 100.0))
	queue_redraw()


func reset_view() -> void:
	if _stage_rect.size.x > 0.0:
		fit_to_rect(_stage_rect)


func _unhandled_input(event: InputEvent) -> void:
	if _stage_rect.size.x <= 0.0:
		return
	if event is InputEventMouseButton:
		_handle_mouse_button(event as InputEventMouseButton)
	elif event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		if _pan_active:
			pan_by_screen(motion.relative)
			get_viewport().set_input_as_handled()
		elif _empty_pan_candidate:
			_update_empty_pan(motion)
	elif event is InputEventScreenTouch:
		_handle_screen_touch(event as InputEventScreenTouch)
	elif event is InputEventScreenDrag:
		_handle_screen_drag(event as InputEventScreenDrag)
	elif event is InputEventMagnifyGesture:
		var magnify := event as InputEventMagnifyGesture
		if is_screen_point_on_stage(magnify.position) and _drag_id == "":
			zoom_at_screen(magnify.position, magnify.factor)
			get_viewport().set_input_as_handled()
	elif event is InputEventPanGesture:
		var pan_gesture := event as InputEventPanGesture
		if _drag_id == "":
			pan_by_screen(-pan_gesture.delta * 8.0)
			get_viewport().set_input_as_handled()
	elif event.is_action_pressed(InputActions.VIEW_RESET):
		reset_view()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(InputActions.VIEW_ZOOM_IN, true):
		zoom_by(KEY_ZOOM_FACTOR)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(InputActions.VIEW_ZOOM_OUT, true):
		zoom_by(1.0 / KEY_ZOOM_FACTOR)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(InputActions.VIEW_PAN_LEFT, true):
		_pan_with_key(Vector2(KEY_PAN_STEP_PX, 0.0))
	elif event.is_action_pressed(InputActions.VIEW_PAN_RIGHT, true):
		_pan_with_key(Vector2(-KEY_PAN_STEP_PX, 0.0))
	elif event.is_action_pressed(InputActions.VIEW_PAN_UP, true):
		_pan_with_key(Vector2(0.0, KEY_PAN_STEP_PX))
	elif event.is_action_pressed(InputActions.VIEW_PAN_DOWN, true):
		_pan_with_key(Vector2(0.0, -KEY_PAN_STEP_PX))


## A lost focus can swallow touch-release events; forget stale fingers so panning never sticks.
func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_touches.clear()
		_pinch_distance = 0.0
		_empty_pan_candidate = false
		_empty_pan_active = false
		_pan_active = false


## Moves the view by a screen-space delta (pixels), independent of the current zoom.
func pan_by_screen(screen_delta: Vector2) -> void:
	position += get_viewport().get_canvas_transform().basis_xform_inv(screen_delta)
	queue_redraw()


func _pan_with_key(screen_delta: Vector2) -> void:
	pan_by_screen(screen_delta)
	get_viewport().set_input_as_handled()


func _handle_mouse_button(mouse_event: InputEventMouseButton) -> void:
	if mouse_event.button_index == MOUSE_BUTTON_MIDDLE:
		if mouse_event.pressed and is_screen_point_on_stage(mouse_event.position):
			_pan_active = true
			Input.set_default_cursor_shape(Input.CURSOR_MOVE)
		elif not mouse_event.pressed:
			_pan_active = false
			Input.set_default_cursor_shape(Input.CURSOR_ARROW)
			get_viewport().set_input_as_handled()
		if _pan_active:
			get_viewport().set_input_as_handled()
		return
	if mouse_event.button_index == MOUSE_BUTTON_LEFT:
		if mouse_event.pressed:
			# Unhandled, so the press did not land on a panel. Empty bench starts a pan candidate;
			# the event is not consumed, so the controller still deselects on a plain click.
			_empty_pan_candidate = _touches.size() < 2 and is_screen_point_on_stage(mouse_event.position) \
				and _host != null and _host.simulation != null \
				and object_id_at(get_local_mouse_position()) == ""
			_empty_pan_origin = mouse_event.position
			_empty_pan_active = false
		else:
			var was_panning := _empty_pan_active
			_empty_pan_candidate = false
			_empty_pan_active = false
			if was_panning:
				Input.set_default_cursor_shape(Input.CURSOR_ARROW)
				get_viewport().set_input_as_handled()
		return
	if mouse_event.pressed and is_screen_point_on_stage(mouse_event.position):
		if mouse_event.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_at_screen(mouse_event.position, 1.12)
			get_viewport().set_input_as_handled()
		elif mouse_event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_at_screen(mouse_event.position, 1.0 / 1.12)
			get_viewport().set_input_as_handled()


func _update_empty_pan(motion: InputEventMouseMotion) -> void:
	if _touches.size() >= 2 or _drag_id != "":
		_empty_pan_candidate = false
		_empty_pan_active = false
		return
	if not _empty_pan_active:
		if motion.position.distance_to(_empty_pan_origin) < EMPTY_PAN_THRESHOLD_PX:
			return
		_empty_pan_active = true
		Input.set_default_cursor_shape(Input.CURSOR_MOVE)
	pan_by_screen(motion.relative)
	get_viewport().set_input_as_handled()


func _handle_screen_touch(touch: InputEventScreenTouch) -> void:
	if touch.pressed:
		_touches[touch.index] = touch.position
	else:
		_touches.erase(touch.index)
	_pinch_distance = _touch_distance()
	if _touches.size() >= 2:
		# A second finger turns the gesture into pinch/pan; drop any one-finger pan state.
		_empty_pan_candidate = false
		_empty_pan_active = false


func _handle_screen_drag(drag: InputEventScreenDrag) -> void:
	if not _touches.has(drag.index):
		return
	_touches[drag.index] = drag.position
	if _touches.size() != 2 or _drag_id != "":
		return
	var distance := _touch_distance()
	var center := _touch_center()
	if _pinch_distance > 1.0 and distance > 1.0:
		zoom_at_screen(center, distance / _pinch_distance)
	pan_by_screen(drag.relative * 0.5)
	_pinch_distance = distance
	get_viewport().set_input_as_handled()


func _touch_distance() -> float:
	if _touches.size() < 2:
		return 0.0
	var points: Array = _touches.values()
	return (points[0] as Vector2).distance_to(points[1] as Vector2)


func _touch_center() -> Vector2:
	var points: Array = _touches.values()
	return ((points[0] as Vector2) + (points[1] as Vector2)) * 0.5


## Adds a compact read-only element specimen under the workbench transform so it pans and zooms with the lab.
func add_reference_sample(payload: Dictionary, screen_position: Vector2) -> void:
	if payload.is_empty() or _samples_root == null:
		return
	var specimen := ElementSpecimen.new()
	specimen.setup(payload)
	_samples_root.add_child(specimen)
	specimen.position = screen_to_workspace(screen_position) - specimen.size * 0.5
	specimen.z_index = SPECIMEN_Z


## Removes every reference sample. Samples are not simulation state and are not saved, so they must not
## survive the lab being replaced (Reset, Open experiment) as draggable leftovers of the old bench.
func clear_reference_samples() -> void:
	if _samples_root == null:
		return
	for sample in _samples_root.get_children():
		_samples_root.remove_child(sample)
		sample.queue_free()


func reference_sample_count() -> int:
	return 0 if _samples_root == null else _samples_root.get_child_count()


## Cross-checks the view registry against the simulation and the scene tree. Returns one line per
## inconsistency and an empty array when everything agrees. Used by the probe and by the pointer
## diagnostic; a non-empty result means a view could draw, or answer a click for, the wrong object.
func audit_views() -> PackedStringArray:
	var problems := PackedStringArray()
	if _host == null or _host.simulation == null or views_root == null:
		return problems
	var state := _host.simulation.state
	var in_tree: Dictionary = {}
	for child in views_root.get_children():
		var node_view := child as EquipmentView
		if node_view == null or node_view.is_queued_for_deletion():
			continue
		if in_tree.has(node_view.object_id):
			problems.append("two view nodes exist for %s" % node_view.object_id)
		in_tree[node_view.object_id] = node_view
	for object_id in state.objects.keys():
		var item := state.get_object(str(object_id))
		if not _views.has(object_id):
			problems.append("%s has no view" % object_id)
			continue
		var view := _views[object_id] as EquipmentView
		if view.bound_equipment_id != item.equipment_id:
			problems.append("%s is a %s but its view was built for %s" % [object_id, item.equipment_id, view.bound_equipment_id])
		if in_tree.get(object_id) != view:
			problems.append("the view of %s is not the node in the scene tree" % object_id)
	for object_id in _views.keys():
		if state.get_object(str(object_id)) == null:
			problems.append("a view exists for %s, which is not in the simulation" % object_id)
	for object_id in in_tree.keys():
		if not _views.has(object_id):
			problems.append("a view node for %s is in the scene tree but not in the registry" % object_id)
	return problems


## Everything that decides what a click at a screen position would do, for bug reports and tests.
func describe_pick(screen_position: Vector2) -> Dictionary:
	var point := screen_to_workspace(screen_position)
	var candidates: Array = []
	if _host != null and _host.simulation != null:
		for object_id in _views.keys():
			var view := _views[object_id] as EquipmentView
			if view != null and view.contains_point(point):
				var item := _host.simulation.state.get_object(str(object_id))
				candidates.append({
					"id": str(object_id),
					"equipment": "(object missing)" if item == null else item.equipment_id,
					"bound_equipment": view.bound_equipment_id,
					"z": view.z_index,
				})
	return {
		"screen_position": screen_position,
		"workspace_position": point,
		"stage_rect": visible_stage_rect(),
		"on_stage": is_screen_point_on_stage(screen_position),
		"picked": object_id_at(point),
		"candidates_under_point": candidates,
		"view_count": _views.size(),
		"object_count": 0 if _host == null else _host.simulation.state.objects.size(),
		"reference_samples": reference_sample_count(),
		"audit": audit_views(),
	}


func _on_observation_added(_object_id: String, entry: Dictionary) -> void:
	if str(entry.get("effect_id", "")) == "white_flash":
		_flash_left_s = 0.18
		_update_flash_overlay()


func _update_flash_overlay() -> void:
	if _flash_overlay == null or _stage_rect.size.x <= 0.0:
		return
	var top_left := screen_to_workspace(_stage_rect.position)
	var bottom_right := screen_to_workspace(_stage_rect.end)
	_flash_overlay.position = top_left
	_flash_overlay.size = bottom_right - top_left
	_flash_overlay.color = Color(1.0, 1.0, 1.0, 0.42 * clampf(_flash_left_s / 0.18, 0.0, 1.0))
	_flash_overlay.visible = _flash_left_s > 0.0


func get_view_position(object_id: String) -> Vector2:
	var view := _views.get(object_id) as EquipmentView
	return Vector2.ZERO if view == null else view.anchor


# ---------------------------------------------------------------- feedback from the controller

func set_hovered(object_id: String) -> void:
	_hovered_id = object_id


func begin_drag(object_id: String) -> void:
	_drag_id = object_id
	_drag_anchor = get_view_position(object_id)
	_drag_tilt_target = 0.0
	set_drop_preview("", false)
	queue_redraw()


func set_drag_position(object_id: String, base_point: Vector2) -> void:
	if object_id == _drag_id:
		var horizontal_motion := base_point.x - _drag_anchor.x
		_drag_anchor = base_point
		_drag_tilt_target = clampf(-horizontal_motion * 0.0035, -0.07, 0.07)
		queue_redraw()


func set_drop_preview(target_id: String, target_valid: bool, surface_id: String = "") -> void:
	if target_id == _drop_preview_id and target_valid == _drop_preview_valid \
			and surface_id == _drop_preview_surface_id:
		return
	_drop_preview_id = target_id
	_drop_preview_valid = target_valid
	_drop_preview_surface_id = surface_id
	queue_redraw()


func end_drag(object_id: String) -> void:
	if object_id == _drag_id:
		_drag_id = ""
		_drag_tilt_target = 0.0
		set_drop_preview("", false)
		queue_redraw()


## Animates a pour. kind is "liquid" or "solid".
func play_pour(source_id: String, target_id: String, kind: String) -> void:
	var source := _views.get(source_id) as EquipmentView
	var target := _views.get(target_id) as EquipmentView
	if source != null and target != null:
		stream_overlay.start(source, target, kind)


func _on_object_selected(object_id: String) -> void:
	_selected_id = object_id


# ---------------------------------------------------------------- background

func _draw() -> void:
	if _host == null or _host.database == null:
		return
	var layout := _host.database.layout
	if layout.infinite_workbench:
		_draw_infinite_workbench()
	else:
		_draw_wall(layout)
		_draw_wall_light(layout)
		for surface in layout.surfaces:
			if str(surface["kind"]) == "shelf":
				_draw_shelf(surface)
			_draw_bench(layout)
	if _drag_id != "":
		_draw_drop_zones(layout)
		_draw_drag_shadow()


## Draws only the visible portion of a limitless dark-resin work surface.
func _draw_infinite_workbench() -> void:
	if _stage_rect.size.x <= 0.0:
		return
	var inverse := get_global_transform_with_canvas().affine_inverse()
	var p1 := inverse * _stage_rect.position
	var p2 := inverse * Vector2(_stage_rect.end.x, _stage_rect.position.y)
	var p3 := inverse * Vector2(_stage_rect.position.x, _stage_rect.end.y)
	var p4 := inverse * _stage_rect.end
	var left := minf(minf(p1.x, p2.x), minf(p3.x, p4.x))
	var right := maxf(maxf(p1.x, p2.x), maxf(p3.x, p4.x))
	var top := minf(minf(p1.y, p2.y), minf(p3.y, p4.y))
	var bottom := maxf(maxf(p1.y, p2.y), maxf(p3.y, p4.y))
	var bounds := Rect2(Vector2(left, top), Vector2(right - left, bottom - top)).grow(160.0)
	draw_rect(bounds, LabColors.BENCH_TOP.darkened(0.26))
	var step := 80.0
	var x := floorf(bounds.position.x / step) * step
	while x <= bounds.end.x:
		var major_x := int(round(x / (step * 5.0))) % 2 == 0
		var grid_tint_x := LabColors.BENCH_GRID
		grid_tint_x.a = 0.24 if major_x else 0.11
		draw_line(Vector2(x, bounds.position.y), Vector2(x, bounds.end.y),
			grid_tint_x, 1.0 if major_x else 0.7)
		x += step
	var y := floorf(bounds.position.y / step) * step
	while y <= bounds.end.y:
		var major_y := int(round(y / (step * 5.0))) % 2 == 0
		var grid_tint_y := LabColors.BENCH_GRID
		grid_tint_y.a = 0.24 if major_y else 0.11
		draw_line(Vector2(bounds.position.x, y), Vector2(bounds.end.x, y),
			grid_tint_y, 1.0 if major_y else 0.7)
		y += step
	var mark_x := floorf(bounds.position.x / 400.0) * 400.0
	while mark_x <= bounds.end.x:
		var mark_y := floorf(bounds.position.y / 400.0) * 400.0
		while mark_y <= bounds.end.y:
			draw_circle(Vector2(mark_x, mark_y), 2.0, Color(LabColors.ACCENT, 0.26))
			mark_y += 400.0
		mark_x += 400.0


static func _ellipse(center: Vector2, radius_x: float, radius_y: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	for index in range(ELLIPSE_STEPS):
		var angle := TAU * float(index) / float(ELLIPSE_STEPS)
		points.append(center + Vector2(cos(angle) * radius_x, sin(angle) * radius_y))
	return points


func _draw_wall(layout: LabLayout) -> void:
	var left := -STAGE_EXTENT_X
	var right := layout.canvas_size.x + STAGE_EXTENT_X
	var top := -STAGE_EXTENT_UP
	var bottom := layout.wall_bottom_y
	draw_polygon(PackedVector2Array([Vector2(left, top), Vector2(right, top), Vector2(right, bottom), Vector2(left, bottom)]),
		PackedColorArray([LabColors.WALL_TOP, LabColors.WALL_TOP, LabColors.WALL_BOTTOM, LabColors.WALL_BOTTOM]))
	# Back-splash tiles: a quiet grid that gives the wall scale without competing with the glassware.
	var x := -WALL_TILE_PX * 12.0
	while x < layout.canvas_size.x + WALL_TILE_PX * 12.0:
		draw_line(Vector2(x, 0.0), Vector2(x, bottom), LabColors.WALL_LINE, 1.0)
		x += WALL_TILE_PX
	var y := bottom - WALL_TILE_PX
	while y > 0.0:
		draw_line(Vector2(-WALL_TILE_PX * 12.0, y), Vector2(layout.canvas_size.x + WALL_TILE_PX * 12.0, y), LabColors.WALL_LINE, 1.0)
		y -= WALL_TILE_PX
	# Shadow where the wall meets the bench.
	draw_polygon(PackedVector2Array([Vector2(left, bottom - BENCH_SHADOW_PX), Vector2(right, bottom - BENCH_SHADOW_PX), Vector2(right, bottom), Vector2(left, bottom)]),
		PackedColorArray([Color(0.0, 0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0, 0.3), Color(0.0, 0.0, 0.0, 0.3)]))


## A soft pool of light behind the shelves: stacked translucent ellipses, drawn once.
func _draw_wall_light(layout: LabLayout) -> void:
	var center := Vector2(layout.canvas_size.x * 0.5, layout.wall_bottom_y * 0.55)
	for layer in range(LIGHT_LAYERS):
		var fraction := 1.0 - float(layer) / float(LIGHT_LAYERS)
		draw_colored_polygon(_ellipse(center, 300.0 + 700.0 * fraction, 120.0 + 330.0 * fraction),
			Color(LabColors.WALL_LIGHT, 0.028))


func _draw_shelf(surface: Dictionary) -> void:
	var left := float(surface["x_min"]) - SHELF_OVERHANG
	var right := float(surface["x_max"]) + SHELF_OVERHANG
	var y := float(surface["y_min"])
	# Shadow cast on the wall below the board.
	draw_polygon(PackedVector2Array([Vector2(left, y + SHELF_THICKNESS), Vector2(right, y + SHELF_THICKNESS),
		Vector2(right, y + SHELF_THICKNESS + SHELF_SHADOW_PX), Vector2(left, y + SHELF_THICKNESS + SHELF_SHADOW_PX)]),
		PackedColorArray([Color(0.0, 0.0, 0.0, 0.34), Color(0.0, 0.0, 0.0, 0.34), Color(0.0, 0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0, 0.0)]))
	# Board: lit top edge, darker front face.
	draw_polygon(PackedVector2Array([Vector2(left, y), Vector2(right, y), Vector2(right, y + SHELF_THICKNESS), Vector2(left, y + SHELF_THICKNESS)]),
		PackedColorArray([LabColors.SHELF_BOARD.lightened(0.25), LabColors.SHELF_BOARD.lightened(0.25), LabColors.SHELF_BOARD.darkened(0.25), LabColors.SHELF_BOARD.darkened(0.25)]))
	draw_line(Vector2(left, y + 0.5), Vector2(right, y + 0.5), Color(1.0, 1.0, 1.0, 0.45), 1.5)
	draw_line(Vector2(left, y + SHELF_THICKNESS), Vector2(right, y + SHELF_THICKNESS), Color(0.0, 0.0, 0.0, 0.4), 1.5)
	for bracket_x in [left + 36.0, right - 36.0]:
		var x := float(bracket_x)
		draw_colored_polygon(PackedVector2Array([Vector2(x - 5.0, y + SHELF_THICKNESS), Vector2(x + 5.0, y + SHELF_THICKNESS),
			Vector2(x + 5.0, y + SHELF_THICKNESS + 30.0)]), LabColors.SHELF_BOARD.darkened(0.35))
	draw_string(ThemeDB.fallback_font, Vector2(left + 6.0, y + SHELF_THICKNESS + 22.0), str(surface["label"]),
		HORIZONTAL_ALIGNMENT_LEFT, -1, SHELF_LABEL_SIZE, LabColors.TEXT_MUTED)


func _draw_bench(layout: LabLayout) -> void:
	var left := -STAGE_EXTENT_X
	var right := layout.canvas_size.x + STAGE_EXTENT_X
	var top := layout.bench_top_y
	var front := layout.bench_front_y
	# Work surface: darker at the back, lighter toward the viewer, like a resin top under a ceiling light.
	draw_polygon(PackedVector2Array([Vector2(left, top), Vector2(right, top), Vector2(right, front), Vector2(left, front)]),
		PackedColorArray([LabColors.BENCH_TOP.darkened(0.3), LabColors.BENCH_TOP.darkened(0.3), LabColors.BENCH_TOP.lightened(0.04), LabColors.BENCH_TOP.lightened(0.04)]))
	# A broad soft reflection of the light above.
	draw_colored_polygon(_ellipse(Vector2(layout.canvas_size.x * 0.5, top + (front - top) * 0.42), 620.0, 90.0), Color(1.0, 1.0, 1.0, 0.035))
	draw_colored_polygon(_ellipse(Vector2(layout.canvas_size.x * 0.5, top + (front - top) * 0.42), 380.0, 55.0), Color(1.0, 1.0, 1.0, 0.035))
	var x := 0.0
	while x <= layout.canvas_size.x:
		draw_line(Vector2(x, top), Vector2(x, front), LabColors.BENCH_GRID, 1.0)
		x += BENCH_GRID_SPACING
	var y := top
	while y < front:
		draw_line(Vector2(left, y), Vector2(right, y), LabColors.BENCH_GRID, 1.0)
		y += BENCH_GRID_SPACING
	draw_line(Vector2(left, top), Vector2(right, top), Color(0.0, 0.0, 0.0, 0.4), 2.0)
	# Front edge with a highlight, then the dark apron under the work surface.
	draw_rect(Rect2(left, front, right - left, BENCH_APRON_PX), LabColors.BENCH_EDGE.darkened(0.15))
	draw_line(Vector2(left, front + 1.0), Vector2(right, front + 1.0), Color(1.0, 1.0, 1.0, 0.55), 1.5)
	var apron_top := front + BENCH_APRON_PX
	var apron_bottom := layout.canvas_size.y + STAGE_EXTENT_DOWN
	draw_polygon(PackedVector2Array([Vector2(left, apron_top), Vector2(right, apron_top), Vector2(right, apron_bottom), Vector2(left, apron_bottom)]),
		PackedColorArray([LabColors.BENCH_APRON.lightened(0.05), LabColors.BENCH_APRON.lightened(0.05), LabColors.BENCH_APRON.darkened(0.3), LabColors.BENCH_APRON.darkened(0.3)]))
	for surface in layout.surfaces:
		if str(surface["kind"]) != "bench":
			continue
		var area := Rect2(float(surface["x_min"]), float(surface["y_min"]) - 14.0,
			float(surface["x_max"]) - float(surface["x_min"]), float(surface["y_max"]) - float(surface["y_min"]) + 28.0)
		draw_rect(area, Color(1.0, 1.0, 1.0, 0.045), false, 1.5)
		draw_string(ThemeDB.fallback_font, Vector2(area.position.x + 10.0, area.position.y + 18.0), str(surface["label"]),
			HORIZONTAL_ALIGNMENT_LEFT, -1, SHELF_LABEL_SIZE, LabColors.TEXT_MUTED)


func _draw_drag_shadow() -> void:
	var view := _views.get(_drag_id) as EquipmentView
	if view == null:
		return
	var progress := view.drag_visual_progress()
	if progress <= 0.01:
		return
	var width := view.half_width()
	for layer in range(4):
		var spread := float(layer) * 4.0 + progress * 5.0
		var alpha := (0.10 - float(layer) * 0.018) * progress
		draw_colored_polygon(_ellipse(_drag_anchor + Vector2(0.0, 4.0 + float(layer)), width * 0.82 + spread,
				4.0 + spread * 0.22), Color(0.0, 0.0, 0.0, alpha))


func _draw_drop_zones(layout: LabLayout) -> void:
	if layout.infinite_workbench:
		draw_circle(_drag_anchor, 20.0, Color(LabColors.ACCENT, 0.18), false, 2.0)
		draw_line(_drag_anchor + Vector2(-30.0, 0.0), _drag_anchor + Vector2(30.0, 0.0), Color(LabColors.ACCENT, 0.48), 1.0)
		draw_line(_drag_anchor + Vector2(0.0, -30.0), _drag_anchor + Vector2(0.0, 30.0), Color(LabColors.ACCENT, 0.48), 1.0)
		return
	for surface in layout.surfaces:
		var margin := float(surface["accept_margin"])
		var rect := Rect2(float(surface["x_min"]) - margin, float(surface["y_min"]) - DROP_BAND_HALF_HEIGHT - margin * 0.5,
			float(surface["x_max"]) - float(surface["x_min"]) + margin * 2.0,
			float(surface["y_max"]) - float(surface["y_min"]) + DROP_BAND_HALF_HEIGHT * 2.0 + margin)
		var surface_id := str(surface.get("id", ""))
		var is_preview := surface_id != "" and surface_id == _drop_preview_surface_id
		var zone_color: Color = LabColors.ACCENT
		if is_preview:
			zone_color = LabColors.SUCCESS if _drop_preview_valid else LabColors.DANGER
		var fill_alpha := 0.15 if is_preview else 0.045
		var border_alpha := 0.82 if is_preview else 0.28
		draw_rect(rect, Color(zone_color, fill_alpha))
		draw_rect(rect, Color(zone_color, border_alpha), false, 2.5 if is_preview else 1.0)
		var corner_length := 20.0 if is_preview else 10.0
		var corner_alpha := 0.95 if is_preview else 0.32
		var corners := [rect.position, Vector2(rect.end.x, rect.position.y),
			Vector2(rect.position.x, rect.end.y), rect.end]
		for corner in corners:
			var point: Vector2 = corner
			var dx := corner_length if point.x == rect.position.x else -corner_length
			var dy := corner_length if point.y == rect.position.y else -corner_length
			draw_line(point, point + Vector2(dx, 0.0), Color(zone_color, corner_alpha), 3.0, true)
			draw_line(point, point + Vector2(0.0, dy), Color(zone_color, corner_alpha), 3.0, true)
		if is_preview:
			var hint := "DROP HERE" if _drop_preview_valid else "NOT A VALID SURFACE"
			var font := ThemeDB.fallback_font
			var hint_width := font.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
			draw_string(font, Vector2(rect.end.x - hint_width - 14.0, rect.position.y + 20.0), hint,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 12, zone_color)
