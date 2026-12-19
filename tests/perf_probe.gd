extends Node
## Measures LabSimulation.step() cost with many busy vessels (headless, CPU only). This reports numbers;
## it does not gate on a time because CI machines differ. Run:
##   godot --headless --path . res://tests/perf_probe.tscn

var _db: ContentDatabase


func _ready() -> void:
	_db = ContentDatabase.new()
	_db.load_all()
	for count in [10, 30, 60, 120]:
		_measure(count)
	get_tree().quit(0)


func _measure(count: int) -> void:
	var sim := LabSimulation.new(_db)
	var recipes := [
		["sodium_bicarbonate", 4.0, "vinegar", 60.0],
		["magnesium", 1.0, "hydrochloric_acid_0_1m", 80.0],
		["zinc", 2.0, "copper_ii_sulfate_0_1m", 80.0],
		["calcium_carbonate", 3.0, "hydrochloric_acid_0_1m", 80.0],
	]
	for i in range(count):
		var recipe: Array = recipes[i % recipes.size()]
		var beaker := sim.spawn_object("beaker_250ml", Vector2(float(i) * 120.0, 0.0))
		if _db.get_chemical(str(recipe[0])) == null or _db.get_chemical(str(recipe[2])) == null:
			continue
		beaker.vessel.add_liquid(str(recipe[2]), float(recipe[3]))
		beaker.vessel.add_solid(str(recipe[0]), float(recipe[1]))
	var started := Time.get_ticks_usec()
	var steps := 200
	for _i in range(steps):
		sim.step(0.1)
	var per_step_ms := float(Time.get_ticks_usec() - started) / 1000.0 / float(steps)
	var finite := true
	for item in sim.state.objects.values():
		var obj := item as LabObject
		if obj.vessel != null and not is_finite(obj.vessel.liquid_volume_ml()):
			finite = false
	print("%3d vessels: %.2f ms per simulation step (%d steps of 0.1 s), values finite: %s" % [count, per_step_ms, steps, str(finite)])
