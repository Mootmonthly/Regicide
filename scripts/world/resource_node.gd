class_name ResourceNode
extends StaticBody3D
## A tree, rock, iron vein or magic crystal. Created identically on every peer by the
## MapGenerator; the server owns `amount` and broadcasts changes by index.

var index := 0
var res_type := "wood"
var amount := 0
var max_amount := 0
var radius := 0.6
## Trees: total height in meters (real-tree sized, 12-20 m).
var tree_height := 0.0

var _visual: Node3D
var _shape: CollisionShape3D


func setup(p_index: int, p_type: String, pos: Vector3) -> void:
	index = p_index
	res_type = p_type
	name = "R%d" % p_index
	position = pos
	rotation.y = fmod(p_index * 2.39996, TAU)
	max_amount = GameData.RESOURCES[p_type]["node_amount"]
	amount = max_amount


func _ready() -> void:
	collision_layer = 8  # layer 4: resources
	collision_mask = 0
	_visual = Node3D.new()
	add_child(_visual)
	_shape = CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	var box := Vector3.ZERO
	match res_type:
		"wood":
			# Trees are drawn in batches by World (MultiMesh); this node is just the
			# trunk collider and the gameplay state.
			tree_height = tree_size(index)
			radius = 0.45 * tree_height / 16.0
			cyl.height = tree_height
		"stone", "iron":
			# Keep the legacy footprint on both peers, independent of cosmetic changes.
			var iron := res_type == "iron"
			var shapes := TALL_ROCKS if iron else BOULDERS
			var path := "res://assets/nature/%s.glb" % shapes[index % shapes.size()]
			var height := CRAG_HEIGHT if iron else BOULDER_HEIGHT
			box = _footprint(path, height)
			if not Net.is_dedicated():
				var model := "iron" if iron else "granite%d" % (index % 3)
				var size := Vector3(box.x / 0.88, height, box.z / 0.88)
				var bounds := AABB(Vector3(-size.x * 0.5, -0.12, -size.z * 0.5), size)
				_visual.add_child(Models.fitted("res://assets/highlands/%s.glb" % model, bounds))
		"magic_ore":
			radius = 0.8
			cyl.height = 2.2
			if not Net.is_dedicated():
				_visual.add_child(Models.standing("res://assets/highlands/amethyst.glb", cyl.height))
				var light := OmniLight3D.new()
				light.light_color = Color(0.66, 0.32, 1.0)
				light.light_energy = 1.25
				light.omni_range = 5.0
				light.position.y = 1.2
				_visual.add_child(light)
	if box != Vector3.ZERO:
		# Rocks collide with a box the size of the model, so nobody walks into them.
		var shape := BoxShape3D.new()
		shape.size = box
		_shape.shape = shape
		_shape.position.y = box.y * 0.5
		radius = 0.5 * maxf(box.x, box.z)
	else:
		cyl.radius = radius
		_shape.shape = cyl
		_shape.position.y = cyl.height * 0.5
	add_child(_shape)
	# Draw distance: rocks fade out far away, small details and glows sooner.
	for n in _visual.find_children("*", "GeometryInstance3D", true, false):
		(n as GeometryInstance3D).visibility_range_end = 220.0
	for n in _visual.find_children("*", "Light3D", true, false):
		var light := n as Light3D
		light.distance_fade_enabled = true
		light.distance_fade_begin = 45.0
		light.distance_fade_length = 15.0
	set_amount(amount)


func set_amount(value: int) -> void:
	var old := amount
	amount = clampi(value, 0, max_amount)
	if amount < old and is_inside_tree() and not Net.is_dedicated():
		_hit_feedback()
	var alive := amount > 0
	if _shape:
		_shape.set_deferred("disabled", not alive)
	if res_type == "wood":
		# Trees stay full size until felled, then leave a stump.
		var world := get_parent().get_parent() as World if get_parent() else null
		if world:
			world.set_tree_standing(index, alive)
	else:
		visible = alive
		if _visual and max_amount > 0:
			_visual.scale = Vector3.ONE * lerpf(0.6, 1.0, float(amount) / max_amount)


func _hit_feedback() -> void:
	var colors := {"wood": Color(0.5, 0.34, 0.18), "stone": Color(0.55, 0.55, 0.57), "iron": Color(0.75, 0.42, 0.2), "magic_ore": Color(0.7, 0.35, 1.0)}
	var world := get_parent().get_parent() as World
	if world:
		world.debris(global_position + Vector3(0, 1.0, 0), colors.get(res_type, Color.GRAY))
	Sfx.play_at("chop" if res_type == "wood" else "mine", global_position, -3.0)
	# Wobble.
	if _visual:
		var t := create_tween()
		t.tween_property(_visual, "rotation:z", 0.08, 0.05)
		t.tween_property(_visual, "rotation:z", 0.0, 0.12)


## Tree height (12-20 m), deterministic from the node index.
static func tree_size(i: int) -> float:
	return lerpf(12.0, 20.0, fmod(absf(sin(i * 91.17) * 4375.85), 1.0))


static func is_broadleaf(i: int) -> bool:
	return fmod(absf(sin(i * 13.31) * 9123.4), 1.0) < 0.3


const BOULDER_HEIGHT := 1.7
const CRAG_HEIGHT := 2.6


## Collision box for a rock model standing `height` tall: its footprint, a little inside
## the bumpy outline. Measured from the model file, so server and clients agree.
static func _footprint(path: String, height: float) -> Vector3:
	var m := Models.info(path)
	if m.is_empty():
		return Vector3(2.0, height, 2.0)
	var a: AABB = m["aabb"]
	var k := height / maxf(a.size.y, 0.001)
	return Vector3(a.size.x * k * 0.88, height * 0.95, a.size.z * k * 0.88)


const BOULDERS := ["stone_largeA", "stone_largeB", "stone_largeC", "stone_largeD", "stone_largeE", "stone_largeF"]
const TALL_ROCKS := ["stone_tallA", "stone_tallB", "stone_tallC", "stone_tallD", "stone_tallE", "stone_tallF"]
const STUMP := "res://assets/nature/stump_round.glb"


## Keep each trunk on its collider even when the canopy is asymmetric.
static func tree_model(i: int) -> String:
	return "res://assets/highlands/%s%d.glb" % ["rowan" if is_broadleaf(i) else "fir", i % 3]
