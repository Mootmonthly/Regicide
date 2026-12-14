class_name SpellArt
extends RefCounted
## Client-only geometry shared by spell casts, player statuses and summoned objects.
## Transient effects own their tweens, so leaving a match also cancels delayed work.

const SIGIL := preload("res://assets/spells/sigil.gdshader")
const RIBBON := preload("res://assets/spells/ribbon.gdshader")
const FLARE := preload("res://assets/spells/flare.gdshader")
const MOTES := preload("res://assets/spells/motes.gdshader")
const VEIL := preload("res://assets/spells/veil.gdshader")
const BASALT := preload("res://assets/spells/basalt.gdshader")

static var _clouds := {}  # particle count -> shared, immutable MultiMesh


static func material(shader: Shader, color: Color) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("tint", color)
	return mat


static func mesh(parent: Node3D, shape: Mesh, mat: Material, at: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = shape
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	mi.global_position = at
	return mi


static func animate(node: GeometryInstance3D, duration: float, parameter := "age", end := 1.0) -> void:
	var mat := node.material_override as ShaderMaterial
	mat.set_shader_parameter(parameter, 1.0 if parameter == "opacity" else 0.0)
	var tween := node.create_tween()
	tween.tween_property(mat, "shader_parameter/" + parameter, end, duration)
	tween.tween_callback(node.queue_free)


## Project a grid onto the height field for ground-level casts. When targeting a
## structure or the air the marker stays at the actual impact height.
static func sigil(parent: Node3D, at: Vector3, radius: float, tint: Color, seconds: float,
		points := 8, warning := false) -> MeshInstance3D:
	var mat := material(SIGIL, tint)
	mat.set_shader_parameter("warning", warning)
	mat.set_shader_parameter("persistent", seconds <= 0.0)
	mat.set_shader_parameter("points", float(points))
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE * 2.1 * radius
	var shape: Mesh = plane
	if seconds > 0.0 and radius > 1.0 and absf(at.y - Terrain.height_at(at)) < 0.65:
		plane.subdivide_width = ceili(radius * 2.0)
		plane.subdivide_depth = plane.subdivide_width
		var arrays := plane.get_mesh_arrays()
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for i in vertices.size():
			var p := at + vertices[i]
			vertices[i].y = maxf(Terrain.height_at(p), Terrain.WATER_LEVEL) - at.y
		arrays[Mesh.ARRAY_VERTEX] = vertices
		var grid := ArrayMesh.new()
		grid.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		shape = grid
	var mi := mesh(parent, shape, mat, at + Vector3.UP * 0.15)
	if seconds > 0.0:
		animate(mi, seconds)
	return mi


static func flare(parent: Node3D, at: Vector3, tint: Color, size: Vector2,
		seconds := 0.0, flame := false, star := true) -> MeshInstance3D:
	var mat := material(FLARE, tint)
	mat.set_shader_parameter("flame", flame)
	mat.set_shader_parameter("star", star)
	var quad := QuadMesh.new()
	quad.size = size
	var mi := mesh(parent, quad, mat, at)
	mi.extra_cull_margin = maxf(size.x, size.y)
	if seconds > 0.0:
		mi.scale = Vector3.ONE * 0.24
		mi.create_tween().tween_property(mi, "scale", Vector3.ONE, seconds * 0.55).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		animate(mi, seconds, "opacity", 0.0)
	return mi


## UV.x measures distance along the path, not the index of the point. This keeps
## the trail and projectile together on curved paths with unequal segment lengths.
static func ribbon(parent: Node3D, path: PackedVector3Array, tint: Color, width: float,
		duration: float, trail := 0.0, lightning := false) -> void:
	var length := 0.0
	var distances := PackedFloat32Array([0.0])
	for i in range(1, path.size()):
		length += path[i - 1].distance_to(path[i])
		distances.append(length)
	if length < 0.001:
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in path.size():
		var tangent := path[maxi(i - 1, 0)].direction_to(path[mini(i + 1, path.size() - 1)])
		for side in 2:
			st.set_normal(tangent)
			st.set_uv(Vector2(distances[i] / length, side))
			st.add_vertex(path[i] - path[0])
		if i > 0:
			for offset in [-2, -1, 0, 0, -1, 1]:
				st.add_index(i * 2 + offset)
	var mat := material(RIBBON, tint)
	mat.set_shader_parameter("width", width)
	mat.set_shader_parameter("lightning", lightning)
	var mi := mesh(parent, st.commit(), mat, path[0])
	mi.extra_cull_margin = width
	if trail > 0.0:
		var fraction := minf(trail / length, 1.0)
		mat.set_shader_parameter("tail", fraction)
		animate(mi, duration * (1.0 + fraction), "head", 1.0 + fraction)
	else:
		animate(mi, duration, "opacity", 0.0)


## One draw per burst. Random seeds stay local to the renderer and don't consume
## the match RNG. Only the normalized age changes on the CPU each frame.
static func burst(parent: Node3D, at: Vector3, tint: Color, spread: float, lift: float,
		seconds: float, count := 32, size := 0.45, rise := false, shards := false) -> void:
	count = maxi(6, count / (3 - clampi(Settings.quality(), 0, 2)))
	if not _clouds.has(count):
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = QuadMesh.new()
		mm.instance_count = count
		var rng := RandomNumberGenerator.new()
		rng.seed = 631
		for i in count:
			mm.set_instance_transform(i, Transform3D.IDENTITY)
			mm.set_instance_custom_data(i, Color(rng.randf(), rng.randf(), rng.randf(), rng.randf()))
		_clouds[count] = mm
	var mat := material(MOTES, tint)
	mat.set_shader_parameter("spread", spread)
	mat.set_shader_parameter("lift", lift)
	mat.set_shader_parameter("size", size)
	mat.set_shader_parameter("rise", rise)
	mat.set_shader_parameter("shards", shards)
	var cloud := MultiMeshInstance3D.new()
	cloud.multimesh = _clouds[count]
	cloud.material_override = mat
	cloud.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cloud.extra_cull_margin = maxf(spread, absf(lift) * 1.5) + size
	parent.add_child(cloud)
	cloud.global_position = at
	animate(cloud, seconds)


## A single draw for each persistent status, attached to the player's body so it
## follows the same first-person, mount, death and enemy-cloak visibility rules.
static func orbit(parent: Node3D, tint: Color, stun: bool) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = QuadMesh.new()
	mm.instance_count = 3 if stun else 8
	for i in mm.instance_count:
		mm.set_instance_transform(i, Transform3D.IDENTITY)
		mm.set_instance_custom_data(i, Color(float(i) / mm.instance_count, 0, 0))
	var mat := material(preload("res://assets/spells/orbit.gdshader"), tint)
	mat.set_shader_parameter("stun", stun)
	var ring := MultiMeshInstance3D.new()
	ring.multimesh = mm
	ring.material_override = mat
	ring.visibility_range_end = 48.0
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.position.y = 2.08 if stun else 0.24
	ring.extra_cull_margin = 0.8
	parent.add_child(ring)
	return ring


static func ember(parent: Node3D, at: Vector3, radius: float, meteor: bool) -> void:
	var sphere := SphereMesh.new()
	sphere.radius = radius
	sphere.height = radius * 2
	sphere.radial_segments = 16
	sphere.rings = 10
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://assets/spells/ember.gdshader")
	mat.set_shader_parameter("meteor", meteor)
	var ball := mesh(parent, sphere, mat, at)
	ball.create_tween().tween_property(ball, "rotation", Vector3(4, 2, 1), 1.0)
