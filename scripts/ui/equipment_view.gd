class_name EquipmentView
extends Node2D
## Draws one piece of equipment in the front view. It only displays the simulation state:
## it reads the object and its vessel every frame and never changes them. Liquid level and
## colour ease toward the true values so changes look calm instead of jumping.

## Speed (per second) at which the drawn liquid level approaches the true level.
const LEVEL_SMOOTHING := 5.0
const COLOR_SMOOTHING := 4.0
const READING_SMOOTHING := 4.0
const HIT_PADDING := 10.0
const THIN_HIT_PADDING := 16.0
const SHADOW_HEIGHT := 7.0
const CORNER_LENGTH := 16.0
const MIN_VISIBLE_ML := 0.01
const BUBBLE_COUNT := 6
const FONT_SIZE_SMALL := 14
const FONT_SIZE_LABEL := 13
const GRADUATION_MAJOR_EVERY := 2
const CAP_HEIGHT := 14.0
const SELECTION_GLOW_PAD := 26.0
const SELECTION_GLOW_HEIGHT := 11.0
const LABEL_HALF_WIDTH := 52.0
const LABEL_TOP := 98.0
const LABEL_HEIGHT := 74.0
const LABEL_BAND_HEIGHT := 9.0
const LABEL_PADDING := 5.0
const LABEL_NAME_SIZE := 17
const LABEL_FORMULA_SIZE := 15
const LABEL_MIN_SIZE := 12
const THERMOMETER_BULB_RADIUS := 8.0
const THERMOMETER_STEM_HALF_WIDTH := 4.0
const THERMOMETER_TICK_EVERY_C := 20.0
const RIM_HEIGHT := 5.0
const BRIDGE_ARCH_PX := 40.0
const BRIDGE_GLASS_PX := 13.0
const BRIDGE_FILL_PX := 8.0
const LEAD_PX := 3.0
const LINK_HIT_PX := 12.0
const HEAT_START_C := 45.0
const HEAT_FULL_C := 95.0
const STEAM_START_C := 70.0
const STEAM_WISP_COUNT := 4
const CONVECTION_PARTICLES := 10
const SPECKLE_COUNT := 12
## Horizontal offset of a burette stand's rod from its centre (the burette hangs at the centre).
const STAND_ROD_X := 70.0
const ELLIPSE_STEPS := 28
## A small amount of liquid or solid is drawn at least this tall (fraction of the vessel) so 20 g of
## molten metal does not shrink to one pixel. Display only: graduations and amounts come from VesselState.
const MIN_DISPLAY_LEVEL := 0.07
## Display-only: a solid bed is at least this tall in pixels (never more than 45 % of the vessel), so a
## colour change in a shallow dish stays visible. Amounts always come from VesselState.
const MIN_SOLID_BED_PX := 8.0
const MOLTEN_WARM := Color("#FFB45A")
const MOLTEN_GLOW_START_C := 100.0
const MOLTEN_GLOW_FULL_C := 300.0
const ICE_FILL := Color(0.74, 0.91, 1.0, 0.86)
const ICE_EDGE := Color(1.0, 1.0, 1.0, 0.95)
const FROST_DOTS := 18
const FROST_BELOW_C := 3.0
const PHASE_CHIP_COLORS := {
	"molten": Color("#F08A3C"),
	"coexisting": Color("#7FD6E8"),
	"frozen": Color("#9CCBF5"),
	"cold": Color("#9CCBF5"),
}
const GLASS_TINT := Color(0.85, 0.93, 0.97)
const PLATE_GLOW := Color("#F0A04B")
const PLATE_CHILL := Color("#6FB8F0")
const KNOB_SWEEP_RAD := 2.3
const DRAG_LIFT_PX := 22.0
const DRAG_SCALE_FACTOR := 1.045
const DRAG_EASE_SPEED := 14.0
const DROP_PULSE_SPEED := 3.6

var object_id: String = ""
## Equipment definition this view was built for. Geometry, drawing and the hit box are all cached from it
## in bind(), so the workspace must replace the view when the object behind `object_id` is not this equipment.
var bound_equipment_id: String = ""
var is_selected: bool = false
var is_hovered: bool = false
var is_being_dragged: bool = false
var is_drop_target: bool = false
var drop_target_valid: bool = false
var drag_tilt_target: float = 0.0
## Where the object stands (base point), set by the workspace.
var anchor: Vector2 = Vector2.ZERO
## Local end points of a wired salt bridge's legs or a meter's leads (empty when not connected). Set by the workspace.
var link_tips: Array = []
## Temporary displacement and tilt used by pour animations.
var visual_offset: Vector2 = Vector2.ZERO
var visual_tilt: float = 0.0
## Last visible contents colours, kept so a pour animation still has a colour after the
## source has been emptied.
var last_liquid_color: Color = Color(0.6, 0.8, 1.0, 0.8)
var last_solid_color: Color = Color(0.9, 0.9, 0.9, 1.0)

var _sim: LabSimulation
var _equipment: EquipmentDefinition
var _profile: Array = []
var _shown_level: float = 0.0
var _shown_solid_ml: float = 0.0
var _shown_color: Color = Color(1.0, 1.0, 1.0, 0.0)
var _shown_reading_c: float = 22.0
## Static tick marks [{height, width, major, label}], computed once because the geometry never changes.
var _graduations: Array = []
var _drag_progress: float = 0.0
var _drag_rotation: float = 0.0
## Fitted paper-label lines of a bottle, recomputed only when its contents' main chemical changes.
var _label_key: String = "?"
var _label_lines: Array = []
var _plate_style: StyleBoxFlat = _make_plate_style()
var _chip_style: StyleBoxFlat = _make_chip_style()
var _phase_chip_styles: Dictionary = {}


func bind(sim: LabSimulation, new_object_id: String) -> void:
	_sim = sim
	object_id = new_object_id
	var item := sim.state.get_object(object_id)
	bound_equipment_id = item.equipment_id
	_equipment = sim.database.get_equipment(item.equipment_id)
	_profile = _equipment.visual.get("profile", [])
	_graduations = _build_graduations()
	anchor = item.position
	if item.vessel != null:
		_shown_level = _target_level(item.vessel)
		_shown_solid_ml = _solid_volume_ml(item.vessel)
		_shown_color = SolutionAppearance.liquid_color(item.vessel, sim.database)
	_shown_reading_c = _current_reading()
	_remember_colors()
	queue_redraw()


func equipment_definition() -> EquipmentDefinition:
	return _equipment


# ---------------------------------------------------------------- geometry for other classes

func visual_height() -> float:
	return float(_equipment.visual.get("height", 100.0))


func half_width() -> float:
	var declared := float(_equipment.visual.get("half_width", 0.0))
	if declared > 0.0:
		return declared
	var from_profile := VesselGeometry.max_half_width(_profile)
	return from_profile if from_profile > 0.0 else THERMOMETER_STEM_HALF_WIDTH + THERMOMETER_BULB_RADIUS


func local_bounds() -> Rect2:
	var padding := THIN_HIT_PADDING if half_width() < THIN_HIT_PADDING else HIT_PADDING
	var width := half_width() + padding
	var bounds := Rect2(-width, -visual_height() - padding, width * 2.0, visual_height() + padding * 2.0)
	if _equipment != null and _equipment.is_electrolysis_cell():
		bounds = bounds.expand(Vector2(half_width() + ELECTROLYSIS_SUPPLY_REACH_PX, 0.0))   # the supply box beside the glass
	if _equipment != null and _equipment.is_galvanic_link():
		for tip_value in link_tips:
			var tip: Vector2 = tip_value
			bounds = bounds.expand(tip)
			bounds = bounds.expand(Vector2(tip.x, tip.y - BRIDGE_ARCH_PX))
	return bounds


func drag_visual_progress() -> float:
	return _drag_progress


func drag_lift_offset() -> Vector2:
	return Vector2.UP * DRAG_LIFT_PX * _drag_progress


func drag_rotation_offset() -> float:
	return _drag_rotation


## True when a point in laboratory pixels is on this object. The Views node sits at the
## workspace origin, so this view's own transform maps laboratory pixels to local ones even
## while the whole workspace is scaled to fit the stage.
func contains_point(point: Vector2) -> bool:
	var local := get_transform().affine_inverse() * point
	if _equipment != null and _equipment.is_galvanic_link() and link_tips.size() == 2:
		return _hits_link_shape(local)
	if _equipment != null and _equipment.style() == "burette_stand":
		return _stand_rects().any(func(rect: Rect2) -> bool: return rect.grow(HIT_PADDING * 0.5).has_point(local))
	return local_bounds().has_point(local)


## The solid parts of a burette stand (base, rod, clamp arm). The empty air around the rod is not part of it, so it
## never covers the flask standing under the burette.
func _stand_rects() -> Array:
	var clamp_y := float(_equipment.support.get("top_offset_y", -190.0)) - 130.0
	return [
		Rect2(-half_width(), -12.0, half_width() * 2.0, 12.0),
		Rect2(-STAND_ROD_X - 5.0, -visual_height(), 10.0, visual_height()),
		Rect2(-STAND_ROD_X, clamp_y - 5.0, STAND_ROD_X - 8.0, 10.0),
	]


## A wired bridge or meter is picked where it is drawn (its tube, its leads, the meter body), not in the large
## rectangle that encloses them, so it never hides the beakers or the other wired part behind that rectangle.
func _hits_link_shape(local: Vector2) -> bool:
	if _equipment.is_galvanic_meter() and Rect2(-half_width(), -visual_height(), half_width() * 2.0, visual_height()).grow(HIT_PADDING).has_point(local):
		return true
	for path_value in _link_paths():
		var path: PackedVector2Array = path_value
		for index in range(path.size() - 1):
			var nearest := Geometry2D.get_closest_point_to_segment(local, path[index], path[index + 1])
			if nearest.distance_to(local) <= LINK_HIT_PX:
				return true
	return false


## The centre lines of the wired bridge tube (one polyline) or of the two meter leads (two), in local pixels.
func _link_paths() -> Array:
	var paths: Array = []
	if link_tips.size() != 2:
		return paths
	if _equipment.is_salt_bridge():
		var left: Vector2 = link_tips[0]
		var right: Vector2 = link_tips[1]
		var arch_y := minf(left.y, right.y) - BRIDGE_ARCH_PX
		paths.append(PackedVector2Array([left, Vector2(left.x, arch_y), Vector2(right.x, arch_y), right]))
		return paths
	for index in range(2):
		var tip: Vector2 = link_tips[index]
		var start := Vector2(-28.0 if index == 0 else 28.0, -visual_height())
		var control := Vector2(start.x + (tip.x - start.x) * 0.5, minf(start.y, tip.y) - 34.0)
		var path := PackedVector2Array()
		for step in range(11):
			var t := float(step) / 10.0
			path.append(start.lerp(control, t).lerp(control.lerp(tip, t), t))
		paths.append(path)
	return paths


## The lip the contents leave from when tilted, in local pixels.
func pour_lip_local() -> Vector2:
	return _equipment.point("pour_lip", Vector2(half_width(), -visual_height()))


## The centre of the opening, in laboratory pixels (without animation offsets).
func opening_global() -> Vector2:
	return anchor + _equipment.point("opening", Vector2(0.0, -visual_height()))


## Height (laboratory pixels, y down) of the surface of the contents, for stream end points.
func surface_global_y() -> float:
	var item := _sim.state.get_object(object_id)
	if item == null or item.vessel == null:
		return anchor.y
	var solid_fraction := _solid_volume_ml(item.vessel) / maxf(item.vessel.capacity_ml, 1.0)
	var level := maxf(_shown_level, solid_fraction)
	return anchor.y - VesselGeometry.height_for_fraction(_profile, level)


# ---------------------------------------------------------------- per-frame state

func _process(delta: float) -> void:
	var drag_blend := 1.0 - exp(-DRAG_EASE_SPEED * delta)
	_drag_progress = lerpf(_drag_progress, 1.0 if is_being_dragged else 0.0, drag_blend)
	var wanted_drag_rotation := drag_tilt_target if is_being_dragged else 0.0
	_drag_rotation = lerpf(_drag_rotation, wanted_drag_rotation, drag_blend)
	scale = Vector2.ONE * lerpf(1.0, DRAG_SCALE_FACTOR, _drag_progress)
	if _sim == null:
		return
	var item := _sim.state.get_object(object_id)
	if item == null:
		return
	if item.vessel != null:
		_ease_vessel(item.vessel, delta)
	elif not _equipment.thermometer.is_empty():
		var reading := _current_reading()
		_shown_reading_c = lerpf(_shown_reading_c, reading, 1.0 - exp(-READING_SMOOTHING * delta))
	_remember_colors()
	queue_redraw()


func _ease_vessel(vessel: VesselState, delta: float) -> void:
	var blend := 1.0 - exp(-LEVEL_SMOOTHING * delta)
	_shown_level = lerpf(_shown_level, _target_level(vessel), blend)
	_shown_solid_ml = lerpf(_shown_solid_ml, _solid_volume_ml(vessel), blend)
	var target := SolutionAppearance.liquid_color(vessel, _sim.database)
	if target.a <= 0.0:
		target = Color(_shown_color.r, _shown_color.g, _shown_color.b, 0.0)
	elif _shown_color.a < 0.02:
		_shown_color = Color(target.r, target.g, target.b, _shown_color.a)
	_shown_color = _shown_color.lerp(target, 1.0 - exp(-COLOR_SMOOTHING * delta))


func _target_level(vessel: VesselState) -> float:
	var level := clampf(vessel.liquid_volume_ml() / maxf(vessel.capacity_ml, 1.0), 0.0, 1.0)
	if vessel.liquid_volume_ml() > MIN_VISIBLE_ML:
		level = maxf(level, MIN_DISPLAY_LEVEL)
	return level


func _solid_volume_ml(vessel: VesselState) -> float:
	var total := 0.0
	for chemical_id in vessel.solids.keys():
		var chemical := _sim.database.get_chemical(str(chemical_id))
		var density := 1.0 if chemical == null else maxf(chemical.density_g_ml, 0.1)
		total += float(vessel.solids[chemical_id]) / density
	return total


func _current_reading() -> float:
	return _sim.thermometer_reading_c(object_id)


func _remember_colors() -> void:
	if _shown_color.a > 0.1:
		last_liquid_color = _shown_color
	var item := _sim.state.get_object(object_id)
	if item == null or item.vessel == null:
		return
	# Mass-weighted colour of everything solid in the vessel, so the bed changes colour when a material
	# is converted (blue copper sulfate -> white anhydrous) instead of keeping the first solid's colour.
	var total := 0.0
	var mixed := Vector3.ZERO
	for chemical_id in item.vessel.solids.keys():
		var chemical := _sim.database.get_chemical(str(chemical_id))
		var mass := maxf(float(item.vessel.solids[chemical_id]), 0.0)
		if chemical != null and mass > 0.0:
			mixed += Vector3(chemical.color.r, chemical.color.g, chemical.color.b) * mass
			total += mass
	if total > 0.0:
		mixed /= total
		last_solid_color = Color(mixed.x, mixed.y, mixed.z, 1.0)


# ---------------------------------------------------------------- drawing helpers

static func _make_plate_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = LabColors.METAL
	style.set_corner_radius_all(8)
	style.corner_radius_top_left = 4
	style.corner_radius_top_right = 4
	return style


static func _make_chip_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = LabColors.WARNING
	style.set_corner_radius_all(6)
	return style


static func _ellipse(center: Vector2, radius_x: float, radius_y: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	for index in range(ELLIPSE_STEPS):
		var angle := TAU * float(index) / float(ELLIPSE_STEPS)
		points.append(center + Vector2(cos(angle) * radius_x, sin(angle) * radius_y))
	return points


static func _closed(points: PackedVector2Array) -> PackedVector2Array:
	var result := points.duplicate()
	result.append(points[0])
	return result


## Pseudo-random 0..1 value that is stable for an index (for crystal speckles).
static func _hash01(index: int, salt: float) -> float:
	return fposmod(sin(float(index) * 12.9898 + salt) * 43758.5453, 1.0)


func _seconds() -> float:
	return float(Time.get_ticks_msec()) / 1000.0


## 0..1 how hot a liquid looks.
func _heat_factor(temperature_c: float) -> float:
	return clampf((temperature_c - HEAT_START_C) / (HEAT_FULL_C - HEAT_START_C), 0.0, 1.0)


# ---------------------------------------------------------------- drawing

func _draw() -> void:
	if _sim == null or _equipment == null:
		return
	var item := _sim.state.get_object(object_id)
	if item == null:
		return
	_draw_shadow()
	match _equipment.style():
		"hot_plate":
			_draw_hot_plate(item)
		"burner":
			_draw_burner(item)
		"thermometer":
			_draw_thermometer()
		"dropper":
			_draw_vessel_body(item.vessel)
			_draw_dropper_bulb()
		"bottle":
			_draw_vessel_body(item.vessel)
			_draw_bottle_parts(item.vessel)
		"burette":
			_draw_vessel_body(item.vessel)
			_draw_burette_tap()
		"electrolysis_cell":
			_draw_vessel_body(item.vessel)
			_draw_electrolysis_parts(item)
		"burette_stand":
			_draw_burette_stand()
		"tongs":
			_draw_tongs()
		"salt_bridge":
			_draw_salt_bridge(item)
		"galvanic_meter":
			_draw_galvanic_meter()
		_:
			_draw_vessel_body(item.vessel)
	_draw_hot_label(item)
	_draw_marks()


## Soft contact shadow: three stacked ellipses fading outward.
func _draw_shadow() -> void:
	var width := half_width() + 6.0
	var shadow_alpha := lerpf(0.07, 0.018, _drag_progress)
	for layer in range(3):
		var grow := float(layer) * 5.0
		draw_colored_polygon(_ellipse(Vector2(0.0, 2.0), width + grow, SHADOW_HEIGHT + grow * 0.35),
			Color(0.0, 0.0, 0.0, shadow_alpha))


func _draw_vessel_body(vessel: VesselState) -> void:
	if _profile.is_empty():
		return
	var top := VesselGeometry.top_height(_profile)
	var glass := VesselGeometry.slice_polygon(_profile, 0.0, top)
	draw_polygon(glass, _glass_colors(glass))
	if vessel != null:
		_draw_contents(vessel)
		if vessel.has_gas():
			_draw_virtual_gas_particles(top)
	_draw_glass_details(top)
	if vessel != null and not vessel.active_effects.is_empty():
		_draw_active_effects(vessel, top)
	if vessel != null:
		_draw_frost(top, vessel)
	if vessel != null and vessel.is_closed_system:
		_draw_virtual_stopper(top)
	_draw_graduations()
	if vessel != null and _shown_color.a > 0.1:
		_draw_steam(vessel.temperature_c, top)



# ---------------------------------------------------------------- observable reaction effects

const PRECIPITATE_COLOURS := {
	"white": Color("#F4F4EC"), "yellow": Color("#F1D94A"), "blue": Color("#5B8DEF"), "green": Color("#6FBF73"),
	"red": Color("#C8553D"), "brown": Color("#8B5A2B"), "black": Color("#2B2B2B"), "grey": Color("#9A9A9A"),
	"orange": Color("#F08A3C"), "pink": Color("#F2A7C3"),
}
const EFFECT_FADE_S := 1.0
const SUBSCRIPTS := {"₀": "0", "₁": "1", "₂": "2", "₃": "3", "₄": "4", "₅": "5", "₆": "6", "₇": "7", "₈": "8", "₉": "9"}


## Draws what a student would see while reactions in this vessel are running: bubbles and a gas label,
## a precipitate cloud, a colour change, heat glow, light, flame, smoke and odour. Everything comes from
## the reaction's `observable` data (VesselState.active_effects); nothing here decides chemistry.
func _draw_active_effects(vessel: VesselState, top: float) -> void:
	var level_height := VesselGeometry.height_for_fraction(_profile, _shown_level)
	var label_slot := 0
	for reaction_id in vessel.active_effects.keys():
		var active: Dictionary = vessel.active_effects[reaction_id]
		var observable: Dictionary = active.get("observable", {})
		var fade := clampf(float(active.get("remaining_s", 0.0)) / EFFECT_FADE_S, 0.0, 1.0)
		var intensity := clampf(float(active.get("intensity", 1.0)), 0.25, 1.0)
		if observable.has("colour_change") and level_height > 1.0:
			var change: Dictionary = observable["colour_change"]
			var tint := Color(str(change.get("to_colour", "#FFFFFF")))
			var body := VesselGeometry.slice_polygon(_profile, 0.0, level_height)
			draw_polygon(body, _uniform_colors(body, Color(tint, 0.30 * fade)))
		if observable.has("precipitate") and level_height > 1.0:
			_draw_precipitate_cloud(level_height, observable["precipitate"], fade)
		if observable.has("gas"):
			var gas: Dictionary = observable["gas"]
			if level_height > 1.0:
				_draw_reaction_bubbles(level_height, intensity, fade)
			_draw_gas_label(top, gas, fade, label_slot)
			label_slot += 1
		var heat := str(observable.get("heat", ""))
		if heat != "":
			_draw_reaction_heat(level_height, heat == "exothermic", fade)
		if observable.has("light"):
			var glow := _ellipse(Vector2(0.0, -top - 14.0), VesselGeometry.half_width_at(_profile, top) * 1.9, 34.0)
			draw_colored_polygon(glow, Color(1.0, 1.0, 0.92, 0.38 * fade))
		if observable.has("flame"):
			_draw_reaction_flame(top, fade)
		if observable.has("smoke"):
			_draw_reaction_smoke(top, fade)
		if observable.has("odour"):
			_draw_odour_waves(top, fade)


func _draw_precipitate_cloud(level_height: float, precipitate: Dictionary, fade: float) -> void:
	var colour: Color = PRECIPITATE_COLOURS.get(str(precipitate.get("colour", "white")).to_lower(), Color("#F4F4EC"))
	var time_s := _seconds()
	for index in range(28):
		var drift := fposmod(float(index) * 0.137 + time_s * 0.05, 1.0)
		var y := level_height * (0.12 + 0.8 * fposmod(float(index) * 0.61, 1.0)) * (1.0 - 0.25 * drift)
		var width := VesselGeometry.half_width_at(_profile, y) * 0.8
		var x := sin(float(index) * 3.7 + time_s * 0.4) * width
		draw_circle(Vector2(x, -y), 2.4 + float(index % 3) * 0.7, Color(colour, 0.62 * fade))


func _draw_reaction_bubbles(level_height: float, intensity: float, fade: float) -> void:
	var time_s := _seconds()
	var count := int(round(lerpf(8.0, 26.0, intensity)))
	for index in range(count):
		var phase := fposmod(time_s * (0.7 + 0.5 * intensity) + float(index) * 0.173, 1.0)
		var y := phase * level_height
		var width := VesselGeometry.half_width_at(_profile, y) * 0.82
		var x := sin(float(index) * 2.9 + time_s * 1.1) * width
		var radius := 1.6 + float(index % 4) * 0.9
		draw_circle(Vector2(x, -y), radius, Color(1.0, 1.0, 1.0, 0.16 * fade))
		draw_arc(Vector2(x, -y), radius, 0.0, TAU, 10, Color(1.0, 1.0, 1.0, 0.75 * fade), 1.0, true)


## "CO2 ↑" chip above the rim: gas identity is text, not just colour (accessibility rule).
func _draw_gas_label(top: float, gas: Dictionary, fade: float, slot: int) -> void:
	var formula := str(gas.get("formula", ""))
	for key in SUBSCRIPTS.keys():
		formula = formula.replace(key, SUBSCRIPTS[key])
	var text := "%s ↑" % formula
	var font := ThemeDB.fallback_font
	var size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE_SMALL)
	var rise := fposmod(_seconds() * 0.5, 1.0) * 10.0
	var box := Rect2(-size.x * 0.5 - 7.0 + float(slot) * 0.0, -top - 40.0 - rise - float(slot) * 24.0, size.x + 14.0, size.y + 4.0)
	draw_style_box(_gas_chip_style(fade), box)
	draw_string(font, Vector2(box.position.x + 7.0, box.position.y + size.y - 2.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1,
		FONT_SIZE_SMALL, Color(LabColors.INK, fade))
	for index in range(5):
		var phase := fposmod(_seconds() * 0.6 + float(index) * 0.21, 1.0)
		var x := sin(float(index) * 2.1 + _seconds()) * VesselGeometry.half_width_at(_profile, top) * 0.5
		draw_circle(Vector2(x, -top - phase * 30.0), 2.2, Color(0.9, 0.97, 1.0, 0.4 * (1.0 - phase) * fade))


func _gas_chip_style(fade: float) -> StyleBoxFlat:
	var chip := StyleBoxFlat.new()
	chip.bg_color = Color(0.82, 0.93, 1.0, 0.9 * fade)
	chip.set_corner_radius_all(6)
	return chip


func _draw_reaction_heat(level_height: float, warm: bool, fade: float) -> void:
	var base := VesselGeometry.half_width_at(_profile, 0.0)
	var colour := Color("#FF8A3C") if warm else Color("#7FC8FF")
	var glow := _ellipse(Vector2(0.0, -4.0), base * 0.95, 9.0)
	draw_colored_polygon(glow, Color(colour, 0.5 * fade))
	if warm and level_height > 1.0:
		var time_s := _seconds()
		for index in range(3):
			var x := (float(index) - 1.0) * base * 0.5
			var points := PackedVector2Array()
			for step in range(7):
				var y := -float(step) * level_height * 0.1 - 6.0
				points.append(Vector2(x + sin(time_s * 3.0 + float(step) * 0.9 + float(index)) * 2.5, y))
			draw_polyline(points, Color(1.0, 0.75, 0.45, 0.35 * fade), 1.4, true)


func _draw_reaction_flame(top: float, fade: float) -> void:
	var time_s := _seconds()
	var width := VesselGeometry.half_width_at(_profile, top) * 0.5
	var flicker := 1.0 + 0.12 * sin(time_s * 17.0)
	var outer := PackedVector2Array([Vector2(-width, -top), Vector2(-width * 0.5, -top - 26.0 * flicker),
		Vector2(0.0, -top - 44.0 * flicker), Vector2(width * 0.5, -top - 26.0 * flicker), Vector2(width, -top)])
	draw_colored_polygon(outer, Color(0.45, 0.65, 1.0, 0.55 * fade))
	var inner := PackedVector2Array([Vector2(-width * 0.5, -top), Vector2(0.0, -top - 24.0 * flicker), Vector2(width * 0.5, -top)])
	draw_colored_polygon(inner, Color(0.8, 0.9, 1.0, 0.7 * fade))


func _draw_reaction_smoke(top: float, fade: float) -> void:
	var time_s := _seconds()
	var width := VesselGeometry.half_width_at(_profile, top) * 0.6
	for index in range(7):
		var phase := fposmod(time_s * 0.35 + float(index) * 0.15, 1.0)
		var x := sin(float(index) * 1.9 + time_s * 0.6) * width * (0.5 + phase)
		draw_circle(Vector2(x, -top - 6.0 - phase * 60.0), 4.0 + phase * 8.0, Color(0.93, 0.93, 0.93, 0.32 * (1.0 - phase) * fade))


func _draw_odour_waves(top: float, fade: float) -> void:
	var time_s := _seconds()
	var x0 := VesselGeometry.half_width_at(_profile, top) + 6.0
	for index in range(2):
		var points := PackedVector2Array()
		for step in range(8):
			points.append(Vector2(x0 + float(index) * 7.0 + sin(time_s * 2.0 + float(step) * 0.8) * 3.0, -top + 4.0 - float(step) * 4.0))
		draw_polyline(points, Color(0.7, 0.9, 0.5, 0.55 * fade), 1.4, true)


## A visible plug makes the open/closed model state explicit in the scene.
func _draw_virtual_stopper(top: float) -> void:
	var rim_width := VesselGeometry.half_width_at(_profile, top)
	var stopper := Rect2(-rim_width - 5.0, -top - 8.0, rim_width * 2.0 + 10.0, 11.0)
	draw_style_box(LabTheme.box(LabColors.METAL.darkened(0.18), LabColors.METAL.lightened(0.2), 1, 4, 2, 2), stopper)
	draw_line(Vector2(-rim_width, -top - 3.0), Vector2(rim_width, -top - 3.0), Color(1.0, 1.0, 1.0, 0.6), 1.2, true)
	draw_string(ThemeDB.fallback_font, Vector2(-22.0, -top - 13.0), "SEALED", HORIZONTAL_ALIGNMENT_CENTER, 44.0, 9, LabColors.TEXT_PRIMARY)


func _draw_virtual_gas_particles(top: float) -> void:
	var time_s := _seconds()
	var width := VesselGeometry.half_width_at(_profile, top * 0.55) * 0.55
	for index in range(5):
		var phase := fposmod(time_s * 0.18 + float(index) * 0.19, 1.0)
		var x := sin(time_s * 0.55 + float(index) * 2.1) * width
		var y := -top * (0.20 + phase * 0.24)
		draw_circle(Vector2(x, y), 2.2, Color("#B8E7F1", 0.34))


## Glass is denser toward its edges, clearer in the middle.
func _glass_colors(polygon: PackedVector2Array) -> PackedColorArray:
	var widest := maxf(VesselGeometry.max_half_width(_profile), 1.0)
	var colors := PackedColorArray()
	for point in polygon:
		colors.append(Color(GLASS_TINT, lerpf(0.07, 0.28, clampf(absf(point.x) / widest, 0.0, 1.0))))
	return colors


func _draw_glass_details(top: float) -> void:
	var wall := maxf(float(_equipment.visual.get("wall_px", 3.0)), 1.5)
	var foot_height := minf(6.0, maxf(top * 0.06, 2.5))
	var foot := VesselGeometry.slice_polygon(_profile, 0.0, foot_height)
	draw_polygon(foot, _uniform_colors(foot, Color(LabColors.GLASS_EDGE, 0.16)))
	draw_polyline(VesselGeometry.wall_polyline(_profile), Color(LabColors.GLASS_EDGE, 0.88), wall, true)

	# A second, finer inner rim gives the opening a glass-wall thickness instead of a flat outline.
	var rim_width := VesselGeometry.half_width_at(_profile, top)
	var outer_rim := _ellipse(Vector2(0.0, -top), rim_width, RIM_HEIGHT)
	draw_colored_polygon(outer_rim, Color(LabColors.GLASS_EDGE, 0.10))
	draw_polyline(_closed(outer_rim), Color(LabColors.GLASS_EDGE, 0.92), 1.8, true)
	var inner_rim := _ellipse(Vector2(0.0, -top + 1.2), maxf(rim_width - wall * 1.6, 1.0), RIM_HEIGHT * 0.48)
	draw_polyline(_closed(inner_rim), Color(1.0, 1.0, 1.0, 0.34), 1.0, true)

	# Long, soft reflections and a heavier base reflection make the vessel read as borosilicate glass.
	var mid_width := VesselGeometry.half_width_at(_profile, top * 0.52)
	var inset := maxf(mid_width - wall - 5.0, 1.0)
	draw_line(Vector2(-inset, -top * 0.10), Vector2(-inset, -top * 0.88), Color(1.0, 1.0, 1.0, 0.48), 2.2, true)
	draw_line(Vector2(-inset + 5.0, -top * 0.22), Vector2(-inset + 5.0, -top * 0.70), Color(1.0, 1.0, 1.0, 0.17), 1.2, true)
	var right_inset := maxf(mid_width - wall * 2.0, 1.0)
	draw_line(Vector2(right_inset, -top * 0.20), Vector2(right_inset, -top * 0.54), Color(1.0, 1.0, 1.0, 0.20), 1.2, true)
	var base_width := VesselGeometry.half_width_at(_profile, 0.0)
	var base_reflection := _ellipse(Vector2(0.0, -2.0), maxf(base_width - 1.0, 1.0), 2.4)
	draw_polyline(_closed(base_reflection), Color(1.0, 1.0, 1.0, 0.30), 1.1, true)


func _uniform_colors(polygon: PackedVector2Array, color: Color) -> PackedColorArray:
	var colors := PackedColorArray()
	colors.resize(polygon.size())
	colors.fill(color)
	return colors


func _draw_contents(vessel: VesselState) -> void:
	var level_height := VesselGeometry.height_for_fraction(_profile, _shown_level)
	var heat := _heat_factor(vessel.temperature_c)
	if _shown_color.a > 0.01 and level_height > 0.5:
		_draw_liquid(level_height, vessel, heat)
	if _shown_solid_ml > MIN_VISIBLE_ML:
		_draw_solid(vessel)


func _draw_liquid(level_height: float, vessel: VesselState, heat: float) -> void:
	if _liquid_is_molten(vessel):
		_draw_molten_pool(level_height, vessel)
		return
	var body := VesselGeometry.slice_polygon(_profile, 0.0, level_height)
	var deep := _shown_color.darkened(0.22)
	var light := _shown_color.lightened(0.08)
	var colors := PackedColorArray()
	for point in body:
		var vertical := clampf(-point.y / maxf(level_height, 0.01), 0.0, 1.0)
		colors.append(deep.lerp(light, vertical))
	draw_polygon(body, colors)

	# The meniscus is deliberately subtle: a translucent surface, a fine bright edge and
	# a darker inner contour make the liquid feel contained by glass rather than painted on.
	var surface_width := VesselGeometry.half_width_at(_profile, level_height)
	var surface_height := RIM_HEIGHT * 0.72
	var surface := _ellipse(Vector2(0.0, -level_height), surface_width, surface_height)
	draw_colored_polygon(surface, Color(light, minf(_shown_color.a + 0.12, 0.58)))
	draw_polyline(_closed(surface), Color(1.0, 1.0, 1.0, 0.42), 1.2, true)
	var inner_surface := _ellipse(Vector2(0.0, -level_height + 1.0), surface_width * 0.82, surface_height * 0.38)
	draw_polyline(_closed(inner_surface), Color(deep, 0.38), 0.8, true)

	# Narrow side refractions stay inside the vessel profile, including tapered test tubes.
	var lower_y := level_height * 0.16
	var upper_y := level_height * 0.84
	var lower_x := VesselGeometry.half_width_at(_profile, lower_y) * 0.72
	var upper_x := VesselGeometry.half_width_at(_profile, upper_y) * 0.72
	draw_line(Vector2(-lower_x, -lower_y), Vector2(-upper_x, -upper_y), Color(1.0, 1.0, 1.0, 0.18), 1.0, true)
	draw_line(Vector2(lower_x, -lower_y), Vector2(upper_x, -upper_y), Color(1.0, 1.0, 1.0, 0.09), 1.0, true)

	if heat > 0.05:
		_draw_convection(level_height, heat)
	if HeatSystem.is_boiling(vessel, _sim.database):
		_draw_bubbles(level_height)


## Faint rising specks: warm liquid circulates, faster the hotter it is.
func _draw_convection(level_height: float, heat: float) -> void:
	var time_s := _seconds()
	var count := int(ceil(float(CONVECTION_PARTICLES) * heat))
	for index in range(count):
		var phase := fmod(time_s * (0.2 + heat * 0.6) + float(index) * 0.137, 1.0)
		var y := phase * level_height * 0.92
		var width := VesselGeometry.half_width_at(_profile, y) * 0.72
		var x := sin(float(index) * 4.1 + time_s * 0.7) * width
		draw_circle(Vector2(x, -y), 1.7, Color(1.0, 1.0, 1.0, 0.3 * (1.0 - phase * 0.5)))


func _draw_bubbles(level_height: float) -> void:
	var time_s := _seconds()
	for index in range(BUBBLE_COUNT * 2):
		var phase := fmod(time_s * 0.9 + float(index) * 0.31, 1.0)
		var bubble_height := phase * level_height
		var width := VesselGeometry.half_width_at(_profile, bubble_height) * 0.78
		var x := sin(float(index) * 2.3 + time_s * 1.3) * width
		var radius := 2.0 + float(index % 3)
		draw_circle(Vector2(x, -bubble_height), radius, Color(1.0, 1.0, 1.0, 0.18))
		draw_arc(Vector2(x, -bubble_height), radius, 0.0, TAU, 12, Color(1.0, 1.0, 1.0, 0.6), 1.0, true)


## True when the liquid is a molten metal: its chemical is a solid at room temperature.
func _liquid_is_molten(vessel: VesselState) -> bool:
	for chemical_id in vessel.liquids.keys():
		var chemical := _sim.database.get_chemical(str(chemical_id))
		if chemical != null and chemical.state == "solid" and float(vessel.liquids[chemical_id]) > 0.0:
			return true
	return false


func _is_ice_like(chemical: ChemicalDefinition) -> bool:
	return chemical.state == "solid" and chemical.thermal_family_id != "" and chemical.category == "phase change material"


func _only_ice_like(vessel: VesselState) -> bool:
	if vessel.solids.is_empty():
		return false
	for chemical_id in vessel.solids.keys():
		var chemical := _sim.database.get_chemical(str(chemical_id))
		if chemical == null or not _is_ice_like(chemical):
			return false
	return true


## Molten metal: a bright mirror-like pool that warms toward orange as it gets hotter.
func _draw_molten_pool(level_height: float, vessel: VesselState) -> void:
	var glow := clampf((vessel.temperature_c - MOLTEN_GLOW_START_C) / (MOLTEN_GLOW_FULL_C - MOLTEN_GLOW_START_C), 0.0, 1.0) * 0.65
	var base := Color(_shown_color.r, _shown_color.g, _shown_color.b, 1.0)
	var top_color := base.lightened(0.2).lerp(MOLTEN_WARM, glow)
	var deep_color := base.darkened(0.42).lerp(MOLTEN_WARM.darkened(0.35), glow)
	var body := VesselGeometry.slice_polygon(_profile, 0.0, level_height)
	var colors := PackedColorArray()
	for point in body:
		var vertical := clampf(-point.y / maxf(level_height, 0.01), 0.0, 1.0)
		colors.append(deep_color.lerp(top_color, vertical))
	draw_polygon(body, colors)
	var surface_width := VesselGeometry.half_width_at(_profile, level_height)
	var surface := _ellipse(Vector2(0.0, -level_height), surface_width, RIM_HEIGHT * 0.85)
	draw_colored_polygon(surface, top_color.lightened(0.2))
	draw_polyline(_closed(surface), Color(1.0, 1.0, 1.0, 0.75), 1.4, true)
	# A slow moving highlight and a few glints make the surface read as liquid metal.
	var time_s := _seconds()
	for index in range(4):
		var x := sin(time_s * 0.7 + float(index) * 2.1) * surface_width * 0.62
		draw_circle(Vector2(x, -level_height - 0.5), 1.6, Color(1.0, 1.0, 1.0, 0.55 + 0.25 * sin(time_s * 2.0 + float(index))))
	draw_line(Vector2(-surface_width * 0.55, -level_height * 0.8), Vector2(-surface_width * 0.55, -level_height * 0.25), Color(1.0, 1.0, 1.0, 0.35), 1.2, true)
	if glow > 0.1:
		for layer in range(2):
			draw_colored_polygon(_ellipse(Vector2(0.0, -level_height - 3.0 - float(layer) * 4.0), surface_width * (0.95 - 0.2 * float(layer)), 5.0),
				Color(MOLTEN_WARM, 0.10 * glow))


## Ice: translucent blue-white cubes. They float at the water surface when there is water,
## and rest on the bottom when there is none.
func _draw_ice_cubes(mass_g: float, seed_value: float, solid_height: float, water_level_height: float) -> void:
	var count := clampi(int(ceil(mass_g / 4.0)), 2, 9)
	for index in range(count):
		var size := 6.5 + _hash01(index, seed_value + 3.3) * 5.0
		var angle := (_hash01(index, seed_value + 9.1) - 0.5) * 0.7
		var y := 0.0
		if water_level_height > 0.0:
			y = water_level_height - size * 0.45
		else:
			y = maxf(size * 0.6, solid_height * (0.25 + _hash01(index, seed_value + 5.7) * 0.5))
		var reach := maxf(VesselGeometry.half_width_at(_profile, maxf(y, 1.0)) * 0.78 - size, 0.0)
		var x := (_hash01(index, seed_value + 1.7) * 2.0 - 1.0) * reach
		var corners := PackedVector2Array()
		for corner in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
			corners.append(Vector2(x, -y) + (corner * size * 0.5).rotated(angle))
		draw_colored_polygon(corners, ICE_FILL)
		draw_polyline(_closed(corners), ICE_EDGE, 1.2, true)
		draw_line(corners[0].lerp(corners[1], 0.2), corners[0].lerp(corners[3], 0.5), Color(1.0, 1.0, 1.0, 0.85), 1.0, true)


## Solid metal: angular chunks with a bright facet, so a pile of tin reads as metal and not as sand.
func _draw_metal_chunks(mass_g: float, metal_color: Color, seed_value: float, solid_height: float, temperature_c: float) -> void:
	var count := clampi(int(ceil(mass_g / 2.0)), 3, 14)
	var warm := clampf((temperature_c - 60.0) / 240.0, 0.0, 1.0) * 0.35
	var tone := Color(metal_color.r, metal_color.g, metal_color.b, 1.0).lerp(MOLTEN_WARM, warm)
	for index in range(count):
		var size := 3.2 + _hash01(index, seed_value + 2.2) * 3.6
		var y := solid_height * (0.12 + _hash01(index, seed_value + 6.4) * 0.7) + size * 0.5
		var reach := maxf(VesselGeometry.half_width_at(_profile, y) * 0.8 - size, 0.0)
		var x := (_hash01(index, seed_value + 8.8) * 2.0 - 1.0) * reach
		var angle := _hash01(index, seed_value + 4.4) * TAU
		var corners := PackedVector2Array()
		for step in range(5):
			var radius := size * (0.75 + 0.3 * _hash01(index * 5 + step, seed_value))
			corners.append(Vector2(x, -y) + Vector2(radius, 0.0).rotated(angle + TAU * float(step) / 5.0))
		draw_colored_polygon(corners, tone.darkened(0.12))
		draw_polyline(_closed(corners), tone.darkened(0.4), 1.0, true)
		draw_line(corners[0], corners[1], Color(1.0, 1.0, 1.0, 0.7), 1.2, true)


## Frost on the glass of a vessel whose contents are near or below freezing.
func _draw_frost(top: float, vessel: VesselState) -> void:
	if vessel.is_empty() or vessel.temperature_c > FROST_BELOW_C:
		return
	for index in range(FROST_DOTS):
		var y := top * (0.08 + _hash01(index, 31.7) * 0.8)
		var wall := VesselGeometry.half_width_at(_profile, y)
		var side := -1.0 if index % 2 == 0 else 1.0
		var x := side * wall * (0.9 + _hash01(index, 8.1) * 0.08)
		draw_circle(Vector2(x, -y), 0.9 + _hash01(index, 2.9) * 1.1, Color(0.92, 0.98, 1.0, 0.6))


func _draw_solid(vessel: VesselState) -> void:
	var fraction := clampf(_shown_solid_ml / maxf(vessel.capacity_ml, 1.0), 0.0, 1.0)
	var solid_height := maxf(VesselGeometry.height_for_fraction(_profile, fraction),
		VesselGeometry.height_for_fraction(_profile, MIN_DISPLAY_LEVEL))
	solid_height = maxf(solid_height, minf(MIN_SOLID_BED_PX, visual_height() * 0.45))
	var only_ice := _only_ice_like(vessel)
	var body := VesselGeometry.slice_polygon(_profile, 0.0, solid_height)
	var colors := PackedColorArray()
	for point in body:
		var vertical := clampf(-point.y / solid_height, 0.0, 1.0)
		colors.append(last_solid_color.darkened(0.34).lerp(last_solid_color.darkened(0.08), vertical))
	if not only_ice:
		draw_polygon(body, colors)

	# Show each undissolved substance with its own colour. The bed remains display-only;
	# mass, dissolution and precipitation continue to come exclusively from VesselState.
	var chemical_ids: Array = vessel.solids.keys()
	chemical_ids.sort()
	var total_mass := 0.0
	for chemical_id in chemical_ids:
		total_mass += maxf(float(vessel.solids[chemical_id]), 0.0)
	if total_mass <= 0.0:
		return

	for chemical_index in range(chemical_ids.size()):
		var chemical_id := str(chemical_ids[chemical_index])
		var chemical := _sim.database.get_chemical(chemical_id)
		if chemical != null and _is_ice_like(chemical):
			_draw_ice_cubes(float(vessel.solids[chemical_id]), float(chemical_index + 1) * 7919.0, solid_height,
				VesselGeometry.height_for_fraction(_profile, _shown_level) if vessel.has_liquid() else -1.0)
			continue
		if chemical != null and chemical.category == "metal":
			_draw_metal_chunks(float(vessel.solids[chemical_id]), chemical.color, float(chemical_index + 1) * 7919.0, solid_height, vessel.temperature_c)
			continue
		var grain_color := last_solid_color if chemical == null else chemical.color
		grain_color = Color(grain_color.r, grain_color.g, grain_color.b, 1.0)
		var share := maxf(float(vessel.solids[chemical_id]), 0.0) / total_mass
		var grain_count := clampi(int(round(6.0 + 22.0 * share)), 6, 28)
		var seed_value := float(chemical_index + 1) * 7919.0
		for index in range(grain_count):
			var y := solid_height * (0.08 + _hash01(index, seed_value + 78.233) * 0.78) + 0.8
			var half_width_at_y := VesselGeometry.half_width_at(_profile, y) * 0.78
			var x := (_hash01(index, seed_value + 12.9898) * 2.0 - 1.0) * half_width_at_y
			var radius := 1.0 + _hash01(index, seed_value + 4.17) * 1.8
			var grain := PackedVector2Array([
				Vector2(x - radius, -y),
				Vector2(x, -y - radius * 0.9),
				Vector2(x + radius, -y),
				Vector2(x, -y + radius * 0.65)
			])
			draw_colored_polygon(grain, grain_color.darkened(0.10))
			draw_line(Vector2(x - radius * 0.45, -y - radius * 0.15),
				Vector2(x, -y - radius * 0.78), Color(1.0, 1.0, 1.0, 0.38), 0.8, true)


## Heat shimmer and steam above the rim of a hot vessel.
func _draw_steam(temperature_c: float, top: float) -> void:
	var heat := _heat_factor(temperature_c)
	if temperature_c < STEAM_START_C:
		return
	var strength := clampf((temperature_c - STEAM_START_C) / (HEAT_FULL_C - STEAM_START_C), 0.0, 1.0)
	var time_s := _seconds()
	var width := VesselGeometry.half_width_at(_profile, top)
	for index in range(STEAM_WISP_COUNT):
		var phase := fmod(time_s * 0.3 + float(index) / float(STEAM_WISP_COUNT), 1.0)
		var x := sin(time_s * 1.6 + float(index) * 2.1 + phase * 6.0) * 9.0 + (float(index) - 1.5) * width * 0.4
		draw_circle(Vector2(x, -top - 8.0 - phase * 56.0), 5.0 + phase * 10.0, Color(1.0, 1.0, 1.0, 0.22 * strength * heat * (1.0 - phase)))


func _build_graduations() -> Array:
	var marks: Array = []
	var step_ml := float(_equipment.visual.get("graduation_ml", 0.0))
	if step_ml <= 0.0 or _equipment.capacity_ml <= 0.0 or _profile.is_empty():
		return marks
	var count := int(floor(_equipment.capacity_ml / step_ml))
	# A burette is numbered from 0 at the TOP and increases downward, so the reading is the volume delivered
	# since the start. The tick positions are unchanged; only the numbers are inverted.
	var from_top := _equipment.has_scale_from_top()
	for index in range(1, count + 1):
		var height := VesselGeometry.height_for_fraction(_profile, float(index) * step_ml / _equipment.capacity_ml)
		if height >= VesselGeometry.top_height(_profile) - 4.0 and not (from_top and index == count):
			continue
		marks.append({"height": height, "width": VesselGeometry.half_width_at(_profile, height),
			"major": index % GRADUATION_MAJOR_EVERY == 0,
			"label": "%d" % int((_equipment.capacity_ml - float(index) * step_ml) if from_top else (float(index) * step_ml))})
	return marks


func _draw_graduations() -> void:
	var font := ThemeDB.fallback_font
	for mark in _graduations:
		var height := float(mark["height"])
		var width := float(mark["width"])
		var major := bool(mark["major"])
		var length := 14.0 if major else 8.0
		draw_line(Vector2(width - length, -height), Vector2(width - 3.0, -height), Color(LabColors.GLASS_EDGE, 0.9), 1.5)
		if major and width > 30.0:
			draw_string(font, Vector2(width - length - 34.0, -height + 4.0), str(mark["label"]),
				HORIZONTAL_ALIGNMENT_RIGHT, 30.0, FONT_SIZE_LABEL, LabColors.TEXT_SECONDARY)
		elif major and _equipment.has_scale_from_top():
			# A burette is too narrow to number inside the glass: put the number beside the tick.
			draw_string(font, Vector2(width + 3.0, -height + 4.0), str(mark["label"]),
				HORIZONTAL_ALIGNMENT_LEFT, 24.0, FONT_SIZE_LABEL, LabColors.TEXT_SECONDARY)


func _draw_bottle_parts(vessel: VesselState) -> void:
	var top := VesselGeometry.top_height(_profile)
	var neck := VesselGeometry.half_width_at(_profile, top)
	var cap := Rect2(-neck - 3.0, -top - CAP_HEIGHT, (neck + 3.0) * 2.0, CAP_HEIGHT)
	draw_rect(cap, LabColors.METAL)
	draw_rect(Rect2(cap.position.x, cap.position.y, cap.size.x, 4.0), LabColors.METAL.lightened(0.25))
	for index in range(1, 4):
		var x := cap.position.x + cap.size.x * float(index) / 4.0
		draw_line(Vector2(x, cap.position.y + 4.0), Vector2(x, cap.end.y), LabColors.METAL.darkened(0.25), 1.0)
	var chemical := _main_chemical(vessel)
	var label_rect := Rect2(-LABEL_HALF_WIDTH, -LABEL_TOP, LABEL_HALF_WIDTH * 2.0, LABEL_HEIGHT)
	draw_rect(label_rect, Color(0.97, 0.98, 0.99, 0.97))
	var band := LabColors.TEXT_MUTED if chemical == null else _band_color(chemical)
	draw_rect(Rect2(label_rect.position.x, label_rect.position.y, label_rect.size.x, LABEL_BAND_HEIGHT), band)
	draw_rect(label_rect, Color(0.0, 0.0, 0.0, 0.25), false, 1.0)
	var font := ThemeDB.fallback_font
	var label_key := "" if chemical == null else chemical.id
	if label_key != _label_key or _label_lines.is_empty():
		_label_key = label_key
		var lines: Array = ["EMPTY"]
		if chemical != null:
			lines = chemical.get_label_lines()
		_label_lines = _fit_label_lines(font, lines, label_rect.size.x - LABEL_PADDING * 2.0)
	var y := label_rect.position.y + LABEL_BAND_HEIGHT + 4.0
	for entry in _label_lines:
		var font_size: int = entry["size"]
		y += float(font_size) + 2.0
		draw_string(font, Vector2(label_rect.position.x + LABEL_PADDING, y), str(entry["text"]), HORIZONTAL_ALIGNMENT_CENTER,
			label_rect.size.x - LABEL_PADDING * 2.0, font_size, LabColors.INK if bool(entry["primary"]) else LabColors.INK.lightened(0.3))


## Shrinks each label line until it fits the paper, and wraps a long name onto two lines when
## even the smallest size is too wide, so no name is ever cut off.
func _fit_label_lines(font: Font, lines: Array, width: float) -> Array:
	var fitted: Array = []
	for index in range(lines.size()):
		var text := str(lines[index])
		var size := LABEL_NAME_SIZE if index == 0 else LABEL_FORMULA_SIZE
		while size > LABEL_MIN_SIZE and font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > width:
			size -= 1
		var parts: Array = [text]
		if font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > width and text.contains(" "):
			parts = _split_near_middle(text)
		for part in parts:
			var part_size := size
			while part_size > LABEL_MIN_SIZE and font.get_string_size(str(part), HORIZONTAL_ALIGNMENT_LEFT, -1, part_size).x > width:
				part_size -= 1
			fitted.append({"text": str(part), "size": part_size, "primary": index == 0})
	return fitted


static func _split_near_middle(text: String) -> Array:
	var best := -1
	var best_distance := INF
	var middle := float(text.length()) / 2.0
	for index in range(text.length()):
		if text[index] == " " and absf(float(index) - middle) < best_distance:
			best = index
			best_distance = absf(float(index) - middle)
	if best < 0:
		return [text]
	return [text.substr(0, best), text.substr(best + 1)]


## Colour of the label's top band: the chemical's own colour when it has one, else teal.
func _band_color(chemical: ChemicalDefinition) -> Color:
	if chemical.has_solution_color:
		return chemical.solution_color
	return LabColors.ACCENT


func _main_chemical(vessel: VesselState) -> ChemicalDefinition:
	if vessel == null:
		return null
	for chemical_id in vessel.liquids.keys():
		return _sim.database.get_chemical(str(chemical_id))
	for chemical_id in vessel.solids.keys():
		return _sim.database.get_chemical(str(chemical_id))
	return null


func _draw_dropper_bulb() -> void:
	var top := VesselGeometry.top_height(_profile)
	draw_rect(Rect2(-9.0, -top - 5.0, 18.0, 5.0), LabColors.METAL)
	var center := Vector2(0.0, -top - 24.0)
	draw_colored_polygon(_ellipse(center, 13.0, 22.0), LabColors.RUBBER)
	draw_colored_polygon(_ellipse(center + Vector2(4.0, 5.0), 9.0, 16.0), LabColors.RUBBER.darkened(0.2))
	draw_colored_polygon(_ellipse(center + Vector2(-5.0, -9.0), 3.0, 8.0), Color(1.0, 1.0, 1.0, 0.3))


## Electrolysis cell: two graphite electrodes dipping into the liquid, wires to a small DC supply, a green
## lamp while the power is on, and a copper sheath that thickens on the negative electrode as copper plates out.
const ELECTROLYSIS_SUPPLY_REACH_PX := 52.0


func _draw_electrolysis_parts(item: LabObject) -> void:
	var top := VesselGeometry.top_height(_profile)
	var electrode_x := 15.0
	var rod_top := -top - 26.0
	var rod_bottom := -12.0
	var graphite := Color(0.16, 0.16, 0.18)
	var copper_g := float(item.vessel.solids.get("copper", 0.0)) if item.vessel != null else 0.0
	var plating := clampf(copper_g / 0.15, 0.0, 1.0)
	for sign in [-1.0, 1.0]:
		var x: float = sign * electrode_x
		draw_rect(Rect2(x - 3.0, rod_top, 6.0, rod_bottom - rod_top), graphite)
		if sign < 0.0 and plating > 0.0:
			draw_rect(Rect2(x - 3.0 - 2.5 * plating, -top * 0.55, 6.0 + 5.0 * plating, top * 0.55 + rod_bottom), Color(0.72, 0.4, 0.22, 0.55 + 0.4 * plating))
		draw_rect(Rect2(x - 4.0, rod_top - 4.0, 8.0, 5.0), LabColors.METAL)
	var box := Rect2(half_width() + 8.0, -44.0, 40.0, 40.0)
	draw_rect(box, Color(0.17, 0.2, 0.26))
	draw_rect(box, LabColors.GLASS_EDGE, false, 1.5)
	var powered := item.power_on
	draw_circle(box.position + Vector2(10.0, 9.0), 4.0, Color(0.25, 0.9, 0.4) if powered else Color(0.25, 0.3, 0.3))
	draw_string(ThemeDB.fallback_font, box.position + Vector2(2.0, 31.0), "%.0f V" % float(_equipment.electrolysis.get("voltage_v", 0.0)),
		HORIZONTAL_ALIGNMENT_LEFT, 36.0, FONT_SIZE_SMALL, LabColors.TEXT_PRIMARY)
	var wire := Color(0.75, 0.75, 0.78, 0.9)
	draw_polyline(PackedVector2Array([Vector2(electrode_x, rod_top - 2.0), Vector2(electrode_x, rod_top - 14.0), Vector2(box.position.x + 28.0, rod_top - 14.0), Vector2(box.position.x + 28.0, box.position.y)]), Color(0.9, 0.25, 0.25, 0.9), 1.8)
	draw_polyline(PackedVector2Array([Vector2(-electrode_x, rod_top - 2.0), Vector2(-electrode_x, rod_top - 20.0), Vector2(box.position.x + 12.0, rod_top - 20.0), Vector2(box.position.x + 12.0, box.position.y)]), wire.darkened(0.5), 1.8)
	draw_string(ThemeDB.fallback_font, Vector2(-electrode_x - 4.0, rod_top - 24.0), "−", HORIZONTAL_ALIGNMENT_LEFT, 12.0, FONT_SIZE_SMALL, LabColors.TEXT_SECONDARY)
	draw_string(ThemeDB.fallback_font, Vector2(electrode_x - 4.0, rod_top - 18.0), "+", HORIZONTAL_ALIGNMENT_LEFT, 12.0, FONT_SIZE_SMALL, LabColors.TEXT_SECONDARY)


## Burette: the stopcock and the narrow glass tip below the graduated tube.
func _draw_burette_tap() -> void:
	draw_rect(Rect2(-9.0, 2.0, 18.0, 7.0), LabColors.METAL)
	draw_rect(Rect2(8.0, 3.0, 10.0, 5.0), LabColors.METAL.darkened(0.25))
	draw_colored_polygon(PackedVector2Array([Vector2(-3.0, 9.0), Vector2(3.0, 9.0), Vector2(1.0, 24.0), Vector2(-1.0, 24.0)]), Color(LabColors.GLASS_EDGE, 0.8))


func _draw_thermometer() -> void:
	var height := visual_height()
	var stem := Rect2(-THERMOMETER_STEM_HALF_WIDTH, -height, THERMOMETER_STEM_HALF_WIDTH * 2.0, height - THERMOMETER_BULB_RADIUS)
	draw_rect(stem, Color(GLASS_TINT, 0.3))
	draw_circle(Vector2(0.0, -THERMOMETER_BULB_RADIUS), THERMOMETER_BULB_RADIUS, LabColors.LIQUID_THERMOMETER)
	draw_circle(Vector2(-2.5, -THERMOMETER_BULB_RADIUS - 2.5), 2.5, Color(1.0, 1.0, 1.0, 0.45))
	var minimum := float(_equipment.thermometer.get("min_c", -10.0))
	var maximum := float(_equipment.thermometer.get("max_c", 110.0))
	var scale_bottom := THERMOMETER_BULB_RADIUS * 2.0
	var scale_top := height - 10.0
	var fraction := clampf((_shown_reading_c - minimum) / (maximum - minimum), 0.0, 1.0)
	var column_top := lerpf(scale_bottom, scale_top, fraction)
	draw_rect(Rect2(-2.0, -column_top, 4.0, column_top - THERMOMETER_BULB_RADIUS), LabColors.LIQUID_THERMOMETER)
	draw_line(Vector2(-THERMOMETER_STEM_HALF_WIDTH + 1.5, -height + 6.0), Vector2(-THERMOMETER_STEM_HALF_WIDTH + 1.5, -scale_bottom - 6.0),
		Color(1.0, 1.0, 1.0, 0.5), 1.5)
	draw_rect(stem, LabColors.GLASS_EDGE, false, 2.0)
	var mark := minimum
	while mark <= maximum:
		var y := -lerpf(scale_bottom, scale_top, (mark - minimum) / (maximum - minimum))
		draw_line(Vector2(THERMOMETER_STEM_HALF_WIDTH, y), Vector2(THERMOMETER_STEM_HALF_WIDTH + 6.0, y), LabColors.TEXT_SECONDARY, 1.0)
		mark += THERMOMETER_TICK_EVERY_C
	draw_string(ThemeDB.fallback_font, Vector2(-30.0, -height - 8.0), "%.1f °C" % _shown_reading_c,
		HORIZONTAL_ALIGNMENT_CENTER, 60.0, FONT_SIZE_SMALL, LabColors.TEXT_PRIMARY)


## Salt bridge: an inverted glass U-tube whose legs end in the two beakers. The electrolyte inside is drawn
## when the tube holds any; unconnected it stands on the bench with its legs down.
func _draw_salt_bridge(item: LabObject) -> void:
	var left := Vector2(-half_width(), -6.0)
	var right := Vector2(half_width(), -6.0)
	if link_tips.size() == 2:
		left = link_tips[0]
		right = link_tips[1]
	var arch_y := minf(left.y, right.y) - BRIDGE_ARCH_PX
	if link_tips.size() != 2:
		arch_y = -visual_height()
	var path := PackedVector2Array([left, Vector2(left.x, arch_y), Vector2(right.x, arch_y), right])
	var filled := item.vessel != null and item.vessel.liquid_volume_ml() > MIN_VISIBLE_ML
	draw_polyline(path, Color(GLASS_TINT, 0.28), BRIDGE_GLASS_PX, true)
	for corner in [path[1], path[2]]:
		draw_circle(corner, BRIDGE_GLASS_PX * 0.5, Color(GLASS_TINT, 0.28))
	if filled:
		var liquid := Color(_shown_color.r, _shown_color.g, _shown_color.b, maxf(_shown_color.a, 0.55))
		draw_polyline(path, liquid, BRIDGE_FILL_PX, true)
		for corner in [path[1], path[2]]:
			draw_circle(corner, BRIDGE_FILL_PX * 0.5, liquid)
	draw_polyline(path, LabColors.GLASS_EDGE, 1.5, true)
	draw_string(ThemeDB.fallback_font, Vector2(-40.0, arch_y - 8.0), "Salt bridge" if filled else "Salt bridge (empty)",
		HORIZONTAL_ALIGNMENT_CENTER, 80.0, FONT_SIZE_SMALL, LabColors.TEXT_SECONDARY)


## Voltmeter with a switchable load. The screen shows the cell voltage only while the circuit is complete.
func _draw_galvanic_meter() -> void:
	var status := _sim.galvanic_status(object_id)
	var width := half_width()
	var height := visual_height()
	var body := Rect2(-width, -height, width * 2.0, height)
	draw_style_box(_plate_style, body)
	var screen := Rect2(-width + 10.0, -height + 10.0, width * 2.0 - 20.0, 36.0)
	draw_rect(screen, Color("#10201A"))
	var item := _sim.state.get_object(object_id)
	var complete := bool(status["complete"])
	var text := "-- V"
	var colour := LabColors.TEXT_SECONDARY
	if complete:
		text = "%.3f V" % float((status["analysis"] as Dictionary)["e_cell_v"])
		colour = Color("#7CE0A0")
	draw_string(ThemeDB.fallback_font, screen.position + Vector2(0.0, 26.0), text, HORIZONTAL_ALIGNMENT_CENTER,
		screen.size.x, 22, colour)
	var current_text := "load open"
	if item != null and item.power_on:
		current_text = "%.1f mA" % (float(status["current_a"]) * 1000.0)
	draw_string(ThemeDB.fallback_font, Vector2(-width, -height + 62.0), current_text, HORIZONTAL_ALIGNMENT_CENTER,
		width * 2.0, FONT_SIZE_SMALL, LabColors.TEXT_PRIMARY)
	if item != null and item.power_on:
		draw_circle(Vector2(width - 14.0, -height + 56.0), 4.0, Color("#7CE0A0"))
	if link_tips.size() != 2:
		return
	var cathode_index := int((status["analysis"] as Dictionary).get("cathode", -1)) if complete else -1
	for index in range(2):
		var tip: Vector2 = link_tips[index]
		var start := Vector2(-28.0 if index == 0 else 28.0, -height)
		var control := Vector2(start.x + (tip.x - start.x) * 0.5, minf(start.y, tip.y) - 34.0)
		var lead_colour := Color("#7A8794")
		var role := ""
		if complete and index == cathode_index:
			lead_colour = Color("#E8645A")
			role = "cathode +"
		elif complete:
			lead_colour = Color("#2B2F36")
			role = "anode -"
		var points := PackedVector2Array()
		for step in range(21):
			var t := float(step) / 20.0
			points.append(start.lerp(control, t).lerp(control.lerp(tip, t), t))
		draw_polyline(points, lead_colour, LEAD_PX, true)
		draw_circle(tip, 4.0, lead_colour)
		if role != "":
			draw_string(ThemeDB.fallback_font, tip + Vector2(-40.0, 20.0), role, HORIZONTAL_ALIGNMENT_CENTER, 80.0,
				FONT_SIZE_SMALL, lead_colour.lightened(0.35))


## Burette stand: a heavy base, an upright rod and a clamp arm that holds the burette (which stands on the support point).
func _draw_burette_stand() -> void:
	var metal := LabColors.METAL
	var rects := _stand_rects()
	draw_style_box(_plate_style, rects[0])
	draw_rect(rects[1], metal.darkened(0.1))
	draw_rect(Rect2(-STAND_ROD_X - 5.0, -visual_height(), 3.0, visual_height()), Color(1.0, 1.0, 1.0, 0.12))
	draw_rect(rects[2], metal.lightened(0.1))
	var clamp_y := float(_equipment.support.get("top_offset_y", -190.0)) - 130.0
	draw_rect(Rect2(-14.0, clamp_y - 9.0, 28.0, 18.0), metal.darkened(0.25))
	draw_rect(Rect2(-STAND_ROD_X - 9.0, clamp_y - 8.0, 18.0, 16.0), metal.darkened(0.35))


## Tongs: two arms that cross at a pivot, with a pair of jaws at the bottom.
func _draw_tongs() -> void:
	var metal := LabColors.METAL.lightened(0.15)
	var pivot := Vector2(0.0, -48.0)
	var height := visual_height()
	draw_line(pivot, Vector2(-18.0, -height), metal, 4.0, true)
	draw_line(pivot, Vector2(18.0, -height), metal, 4.0, true)
	draw_line(pivot, Vector2(-14.0, -4.0), metal, 4.0, true)
	draw_line(pivot, Vector2(14.0, -4.0), metal, 4.0, true)
	draw_line(Vector2(-14.0, -4.0), Vector2(-6.0, 0.0), metal, 4.0, true)
	draw_line(Vector2(14.0, -4.0), Vector2(6.0, 0.0), metal, 4.0, true)
	draw_circle(pivot, 4.5, LabColors.METAL.darkened(0.3))


## Bunsen burner: base, barrel, a tripod with gauze that carries a dish, and a flame while it is lit.
## The flame height follows the flame setting; the label shows the flame temperature as text too.
func _draw_burner(item: LabObject) -> void:
	var width := half_width()
	var top := float(_equipment.support.get("top_offset_y", -150.0))
	var metal := LabColors.METAL
	draw_style_box(_plate_style, Rect2(-width * 0.7, -14.0, width * 1.4, 14.0))
	draw_rect(Rect2(-8.0, -88.0, 16.0, 76.0), metal.darkened(0.1))
	draw_rect(Rect2(-8.0, -88.0, 5.0, 76.0), Color(1.0, 1.0, 1.0, 0.12))
	draw_rect(Rect2(-11.0, -58.0, 22.0, 7.0), metal.darkened(0.35))
	var leg := width * 0.9
	draw_line(Vector2(-leg, 0.0), Vector2(-leg * 0.55, top), metal.lightened(0.1), 3.0, true)
	draw_line(Vector2(leg, 0.0), Vector2(leg * 0.55, top), metal.lightened(0.1), 3.0, true)
	draw_line(Vector2(-leg * 0.6, top), Vector2(leg * 0.6, top), metal.lightened(0.2), 3.0, true)
	if item.power_on:
		var ambient := _sim.database.constant("ambient_temperature_c", 22.0)
		var maximum := float(_equipment.heater.get("max_surface_temperature_c", 1649.0))
		var strength := clampf((item.surface_temperature_c - ambient) / maxf(maximum - ambient, 1.0), 0.05, 1.0)
		var flame_height := lerpf(28.0, 52.0, strength)
		var tip := Vector2(0.0, -88.0 - flame_height)
		draw_colored_polygon(PackedVector2Array([Vector2(-9.0, -88.0), tip, Vector2(9.0, -88.0)]), Color(0.25, 0.45, 1.0, 0.85))
		draw_colored_polygon(PackedVector2Array([Vector2(-5.0, -88.0), tip + Vector2(0.0, 12.0), Vector2(5.0, -88.0)]), Color(0.7, 0.85, 1.0, 0.9))
		draw_circle(Vector2(0.0, -90.0), 14.0, Color(0.4, 0.55, 1.0, 0.18))
	var led_center := Vector2(width * 0.5, -7.0)
	draw_circle(led_center, 4.0, LabColors.ACCENT if item.power_on else LabColors.TEXT_SECONDARY)
	draw_string(ThemeDB.fallback_font, Vector2(-width, 16.0), "%s  %.0f °C" % ["LIT" if item.power_on else "OFF", item.surface_temperature_c],
		HORIZONTAL_ALIGNMENT_CENTER, width * 2.0, FONT_SIZE_SMALL, LabColors.TEXT_ON_DARK)


func _draw_hot_plate(item: LabObject) -> void:
	var height := visual_height()
	var width := half_width()
	var ambient := _sim.database.constant("ambient_temperature_c", 22.0)
	var maximum := float(_equipment.heater.get("max_surface_temperature_c", 300.0))
	var minimum := float(_equipment.heater.get("min_surface_temperature_c", ambient))
	var heat := clampf((item.surface_temperature_c - ambient) / maxf(maximum - ambient, 1.0), 0.0, 1.0)
	var chill := clampf((ambient - item.surface_temperature_c) / maxf(ambient - minimum, 1.0), 0.0, 1.0)
	draw_style_box(_plate_style, Rect2(-width, -height, width * 2.0, height))
	draw_rect(Rect2(-width + 4.0, -height + 12.0, width * 2.0 - 8.0, 3.0), Color(1.0, 1.0, 1.0, 0.1))
	var plate_color := LabColors.METAL.lightened(0.35).lerp(PLATE_GLOW, heat).lerp(PLATE_CHILL, chill)
	var disc := _ellipse(Vector2(0.0, -height), width - 10.0, 9.0)
	draw_colored_polygon(disc, plate_color)
	draw_polyline(_closed(_ellipse(Vector2(0.0, -height), width * 0.6, 6.0)), plate_color.darkened(0.25), 1.5, true)
	draw_polyline(_closed(_ellipse(Vector2(0.0, -height), width * 0.3, 3.5)), plate_color.darkened(0.25), 1.5, true)
	draw_polyline(_closed(disc), LabColors.METAL.darkened(0.3), 2.0, true)
	if heat > 0.05:
		for layer in range(3):
			draw_colored_polygon(_ellipse(Vector2(0.0, -height - 4.0 - float(layer) * 5.0), width - 14.0 - float(layer) * 8.0, 7.0),
				Color(PLATE_GLOW, 0.12 * heat))
	var knob_center := Vector2(-width + 26.0, -height * 0.4)
	var setpoint := clampf((item.target_temperature_c - minimum) / maxf(maximum - minimum, 1.0), 0.0, 1.0)
	var angle := lerpf(-KNOB_SWEEP_RAD, KNOB_SWEEP_RAD, setpoint)
	draw_circle(knob_center, 10.0, LabColors.TEXT_ON_DARK.darkened(0.1))
	draw_circle(knob_center, 7.0, LabColors.TEXT_ON_DARK)
	draw_line(knob_center, knob_center + Vector2(sin(angle), -cos(angle)) * 8.0, LabColors.METAL, 2.0, true)
	var led_center := Vector2(width - 20.0, -height * 0.4)
	if item.power_on:
		draw_circle(led_center, 9.0, Color(LabColors.ACCENT, 0.25))
	draw_circle(led_center, 5.0, LabColors.ACCENT if item.power_on else LabColors.TEXT_SECONDARY)
	var status := "ON" if item.power_on else "OFF"
	draw_string(ThemeDB.fallback_font, Vector2(-width + 46.0, -height * 0.4 + 5.0), "%s  %.0f °C" % [status, item.surface_temperature_c],
		HORIZONTAL_ALIGNMENT_LEFT, width * 2.0 - 96.0, FONT_SIZE_SMALL, LabColors.TEXT_ON_DARK)


## Hot, cold and changing things are labelled with text as well as colour (Design Bible, accessibility
## rule). A phase state (molten, melting / freezing, frozen, cold) takes priority over the plain HOT label.
func _draw_hot_label(item: LabObject) -> void:
	var text := ""
	var style: StyleBoxFlat = _chip_style
	if item.vessel != null:
		var phase := PhaseStatus.describe(item.vessel, _sim.database)
		var kind := str(phase["kind"])
		if kind != "none":
			text = str(phase["text"])
			style = _phase_chip_style(kind)
	if text.is_empty():
		var threshold := _sim.database.constant("temperature_hot_label_c", 60.0)
		var temperature := -INF
		if item.vessel != null and not item.vessel.is_empty():
			temperature = item.vessel.temperature_c
		elif _equipment.is_heater():
			# The vessel standing on a plate carries its own label; two chips would overlap.
			if _has_vessel_on(item.id):
				return
			temperature = item.surface_temperature_c
		if temperature < threshold:
			return
		text = "HOT  %.0f °C" % temperature
	var font := ThemeDB.fallback_font
	var text_size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE_SMALL)
	var top := -visual_height() - 22.0 - (CAP_HEIGHT if _equipment.style() == "bottle" else 0.0)
	var box := Rect2(-text_size.x * 0.5 - 8.0, top - text_size.y + 2.0, text_size.x + 16.0, text_size.y + 6.0)
	draw_style_box(style, box)
	draw_string(font, Vector2(box.position.x + 8.0, box.position.y + text_size.y - 2.0), text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE_SMALL, LabColors.INK)


func _has_vessel_on(support_id: String) -> bool:
	for other in _sim.state.objects.values():
		if (other as LabObject).supported_by == support_id:
			return true
	return false


func _phase_chip_style(kind: String) -> StyleBoxFlat:
	if not _phase_chip_styles.has(kind):
		var chip := StyleBoxFlat.new()
		chip.bg_color = PHASE_CHIP_COLORS.get(kind, LabColors.WARNING)
		chip.set_corner_radius_all(6)
		_phase_chip_styles[kind] = chip
	return _phase_chip_styles[kind]


func _draw_marks() -> void:
	var bounds := local_bounds()
	if is_drop_target:
		var target_color: Color = LabColors.SUCCESS if drop_target_valid else LabColors.DANGER
		var pulse := 0.5 + 0.5 * sin(_seconds() * DROP_PULSE_SPEED)
		draw_colored_polygon(_ellipse(Vector2(0.0, 4.0), half_width() + 20.0, SHADOW_HEIGHT + 8.0),
			Color(target_color, 0.12 + pulse * 0.07))
		draw_rect(bounds.grow(7.0), Color(target_color, 0.62 + pulse * 0.22), false, 2.5)
	if _drag_progress > 0.02:
		var drag_alpha := _drag_progress
		draw_rect(bounds.grow(7.0), Color(LabColors.CYAN, 0.07 * drag_alpha))
		draw_rect(bounds.grow(5.0), Color(LabColors.CYAN, 0.72 * drag_alpha), false, 2.0)
	if is_hovered and not is_selected:
		draw_rect(bounds, Color(LabColors.ACCENT, 0.12))
		draw_rect(bounds, Color(LabColors.ACCENT, 0.5), false, 2.0)
	if not is_selected:
		return
	# A soft pool of light on the work surface under the selected object.
	draw_colored_polygon(_ellipse(Vector2(0.0, 3.0), half_width() + SELECTION_GLOW_PAD, SELECTION_GLOW_HEIGHT), Color(LabColors.ACCENT, 0.3))
	var left := bounds.position.x
	var right := bounds.end.x
	var up := bounds.position.y
	var down := bounds.end.y
	for corner in [Vector2(left, up), Vector2(right, up), Vector2(left, down), Vector2(right, down)]:
		var point: Vector2 = corner
		var dx := CORNER_LENGTH if point.x == left else -CORNER_LENGTH
		var dy := CORNER_LENGTH if point.y == up else -CORNER_LENGTH
		draw_line(point, point + Vector2(dx, 0.0), LabColors.ACCENT, 3.0, true)
		draw_line(point, point + Vector2(0.0, dy), LabColors.ACCENT, 3.0, true)
