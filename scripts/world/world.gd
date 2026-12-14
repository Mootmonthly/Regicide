class_name World
extends Node3D
## Root of a match. Builds the static arena, owns the spawners, generates resource
## nodes from the server's seed, and relays resource changes and visual effects.

## Loaded at runtime (not preloaded) because player.gd refers back to World.
const PLAYER_SCENE_PATH := "res://scenes/player.tscn"

var map_seed := 0
var resource_nodes: Array[ResourceNode] = []
## Batched tree drawing: node index -> [[MultiMesh, instance, Transform3D], ...]
var _tree_instances: Dictionary = {}
var _stump_instances: Dictionary = {}
var crown_nodes: Array[Crown] = []
var hud: Hud
var voice: VoiceChat
## Every standing building piece by its BuildGrid slot key (kept on every peer).
var pieces: Dictionary = {}
var ladders: Array[Structure] = []
## False on clients until the server's map seed arrives and the terrain exists.
var terrain_ready := false
## Piece states from the welcome snapshot whose pieces haven't spawned here yet.
var pending_piece_states: Dictionary = {}
var _player_scene: PackedScene
var _sun: DirectionalLight3D
var _ground_cover: Array[MultiMeshInstance3D] = []

@onready var game_mode: GameMode = $GameMode
@onready var player_spawner: MultiplayerSpawner = $PlayerSpawner
@onready var structure_spawner: MultiplayerSpawner = $StructureSpawner
@onready var players_root: Node3D = $Players
@onready var structures_root: Node3D = $Structures
@onready var resources_root: Node3D = $Resources
@onready var fx_root: Node3D = $Fx
var summons_root: Node3D
var summon_spawner: MultiplayerSpawner


func _ready() -> void:
	_build_arena()
	if not Net.is_dedicated():
		# Recolour the knight texture for each team now, not when the first player spawns.
		for t in GameData.TEAM_COUNT:
			CharacterVisual.team_material(t, true)
			CharacterVisual.team_material(t, false)
	for t in GameData.TEAM_COUNT:
		var crown := Crown.new()
		crown.team = t
		crown.state = game_mode.crowns[t]
		crown.world = self
		$Crowns.add_child(crown)
		crown_nodes.append(crown)

	Settings.changed.connect(_apply_quality)
	_apply_quality()
	player_spawner.spawn_function = _spawn_player
	structure_spawner.spawn_function = _spawn_structure
	# Spectral warriors (and any future summons).
	summons_root = Node3D.new()
	summons_root.name = "Summons"
	add_child(summons_root)
	summon_spawner = MultiplayerSpawner.new()
	summon_spawner.name = "SummonSpawner"
	add_child(summon_spawner)
	summon_spawner.spawn_path = summon_spawner.get_path_to(summons_root)
	summon_spawner.spawn_function = _spawn_summon

	voice = VoiceChat.new()
	voice.name = "VoiceChat"
	add_child(voice)
	if not Net.is_dedicated():
		hud = Hud.new()
		add_child(hud)

	var err := Net.start()
	if err != OK:
		Net.leave("Could not start networking: %s" % error_string(err))
		return
	if Net.is_server_mode():
		map_seed = randi_range(1, 999_999)
		generate(map_seed)
		game_mode.server_start()


## Graphics quality (Settings): Low drops shadows and grass, Medium keeps grass close by.
func _apply_quality() -> void:
	var q := Settings.quality()
	if not Net.is_dedicated():
		get_viewport().msaa_3d = Viewport.MSAA_2X if q >= 2 else Viewport.MSAA_DISABLED
	if _sun:
		_sun.shadow_enabled = q >= 1
		_sun.directional_shadow_max_distance = 50.0 if q == 1 else 80.0
	for mmi in _ground_cover:
		mmi.visible = q >= 1
		mmi.visibility_range_end = 60.0 if q == 1 else 100.0


# --- Lookups ---------------------------------------------------------------

func get_player(peer_id: int) -> Player:
	return players_root.get_node_or_null(str(peer_id)) as Player


func get_summons() -> Array[Summon]:
	var out: Array[Summon] = []
	if summons_root:
		for c in summons_root.get_children():
			if c is Summon and not c.is_queued_for_deletion():
				out.append(c)
	return out


func get_players() -> Array[Player]:
	var out: Array[Player] = []
	for c in players_root.get_children():
		if c is Player and not c.is_queued_for_deletion():
			out.append(c)
	return out


func get_structures() -> Array[Structure]:
	var out: Array[Structure] = []
	for c in structures_root.get_children():
		if c is Structure and not c.is_queued_for_deletion():
			out.append(c)
	return out


func local_player() -> Player:
	return get_player(multiplayer.get_unique_id())


# --- Building ----------------------------------------------------------------

func register_piece(s: Structure) -> void:
	if s.is_vehicle():
		return  # vehicles move; they don't hold a grid slot
	pieces[s.slot_key] = s
	if s.is_ladder():
		ladders.append(s)


func unregister_piece(s: Structure) -> void:
	if pieces.get(s.slot_key) == s:
		pieces.erase(s.slot_key)
	ladders.erase(s)


## Siege engines sit on dry, fairly level ground with nothing in the way.
func _vehicle_problem(item_id: String, slot: Dictionary, check_players: bool) -> String:
	var xf := BuildGrid.transform_for("vehicle", slot)
	xf.origin.y = Terrain.height(xf.origin.x, xf.origin.z)
	if xf.origin.y < Terrain.WATER_LEVEL:
		return "Siege engines can't go in water."
	if absf(BuildGrid.level_y(slot["level"]) - xf.origin.y) > 2.5:
		return "Put it on the ground."
	var box := xf * Structure.local_bounds(item_id)
	box = box.grow(-0.15)
	for s in get_structures():
		if s.is_trap() or s.is_ladder():
			continue
		if box.intersects(s.global_transform * s.bounds):
			return "Something is in the way."
	if check_players:
		for p in get_players():
			if p.alive and box.intersects(AABB(p.sync_pos + Vector3(-0.35, 0.1, -0.35), Vector3(0.7, 1.7, 0.7))):
				return "Someone is in the way."
	return ""


## Nearest drawbridge or catapult of `team` within reach of p, or null.
func interactable_near(p: Vector3, team: int, reach := 3.5) -> Structure:
	var best: Structure = null
	var best_d := reach
	for s in get_structures():
		if s.team != team or not s.is_interactable():
			continue
		var d := s.closest_point(p + Vector3(0, 1, 0)).distance_to(p + Vector3(0, 1, 0))
		if d <= best_d:
			best = s
			best_d = d
	return best


## Non-default piece states (lowered drawbridges, moved rams) for late joiners.
func piece_states() -> Dictionary:
	var out := {}
	for s in get_structures():
		var st := s.get_state()
		if not st.is_empty():
			out[String(s.name)] = st
	return out


func apply_piece_states(states: Dictionary) -> void:
	for n: String in states:
		var s := structures_root.get_node_or_null(n) as Structure
		if s:
			s.apply_state(states[n])
		else:
			pending_piece_states[n] = states[n]


@rpc("authority", "call_local", "reliable")
func piece_open(structure_name: String, value: bool) -> void:
	var s := structures_root.get_node_or_null(structure_name) as Structure
	if s:
		s.set_open(value)


@rpc("authority", "call_remote", "unreliable_ordered")
func vehicle_pose(structure_name: String, pos: Vector3, yaw: float) -> void:
	var s := structures_root.get_node_or_null(structure_name) as Structure
	if s:
		s.set_pose_target(pos, yaw)


func ladder_at(p: Vector3) -> Structure:
	for l in ladders:
		if not l.is_queued_for_deletion() and l.ladder_contains(p):
			return l
	return null


## Why a piece can't go in a slot, or "" if it can. Checks bounds, the crown no-build
## zone, occupancy, structural support, and (optionally) players standing in the way.
func placement_problem(item_id: String, slot: Dictionary, check_players := true) -> String:
	var kind := BuildGrid.kind_of(item_id)
	if kind == "":
		return "That can't be built."
	if slot["level"] < BuildGrid.MIN_LEVEL or slot["level"] > BuildGrid.MAX_LEVEL:
		return "Too high to build."
	var center := BuildGrid.center_of(kind, slot)
	if not GameData.can_build_at(center):
		return "You can't build there."
	var key := BuildGrid.key(kind, slot)
	var existing: Structure = pieces.get(key)
	if existing and not existing.is_queued_for_deletion():
		return "Something is already built there."
	if BuildGrid.is_buried(kind, slot):
		return "That would be underground."
	if kind == "vehicle":
		return _vehicle_problem(item_id, slot, check_players)
	var has := func(k: String) -> bool:
		var p: Structure = pieces.get(k)
		return p != null and not p.is_queued_for_deletion() and BuildGrid.supports(p.kind)
	if not BuildGrid.is_supported(kind, slot, has):
		return "That needs support: build it on the ground, a floor, or a wall."
	if check_players and kind != "ladder" and kind != "free":
		var box := BuildGrid.transform_for(kind, slot) * Structure.local_bounds(item_id)
		box = box.grow(-0.1)
		for p in get_players():
			if p.alive and box.intersects(AABB(p.sync_pos + Vector3(-0.35, 0.1, -0.35), Vector3(0.7, 1.7, 0.7))):
				return "Someone is in the way."
	return ""


# --- Spawning (runs on every peer with the same data) ---------------------

func _spawn_player(data: Dictionary) -> Node:
	if _player_scene == null:
		_player_scene = load(PLAYER_SCENE_PATH)
	var p: Player = _player_scene.instantiate()
	p.peer_id = data["peer_id"]
	p.team = data["team"]
	p.display_name = data["name"]
	p.is_bot = data.get("bot", false)
	p.name = str(p.peer_id)
	p.position = data["pos"]
	return p


func _spawn_summon(data: Dictionary) -> Node:
	var w := Summon.new()
	w.setup(data)
	return w


func _spawn_structure(data: Dictionary) -> Node:
	var s := Structure.new()
	s.setup(data)
	return s


# --- Resource nodes ----------------------------------------------------------

func generate(seed_value: int) -> void:
	if not resource_nodes.is_empty():
		return
	map_seed = seed_value
	Terrain.setup(seed_value)
	_build_terrain()
	terrain_ready = true
	var entries := MapGenerator.generate(seed_value)
	for i in entries.size():
		var node := ResourceNode.new()
		node.setup(i, entries[i]["type"], entries[i]["pos"])
		resources_root.add_child(node)
		resource_nodes.append(node)
	_build_forest()


## Batch trees by mesh and tile, keeping their authored trunk origins.
func _build_forest() -> void:
	if Net.is_dedicated():
		return
	var groups := {}  # Mesh -> {xfs: [], owners: [[index, is_stump]]}
	for n in resource_nodes:
		if n.res_type != "wood":
			continue
		var base := Transform3D(Basis(Vector3.UP, n.rotation.y), n.position)
		var height := ResourceNode.tree_size(n.index)
		var tree := Models.info(ResourceNode.tree_model(n.index))
		var scale_factor := height / (tree["aabb"] as AABB).size.y
		var trunk := base.scaled_local(Vector3.ONE * scale_factor)
		for part: Array in tree["meshes"]:
			_add_instance(groups, part[0], trunk * (part[1] as Transform3D), [n.index, false])
		for part: Array in Models.meshes_for_height(ResourceNode.STUMP, 0.9 * height / 16.0):
			_add_instance(groups, part[0], base * (part[1] as Transform3D), [n.index, true])
	for mesh: Mesh in groups:
		var g: Dictionary = groups[mesh]
		var tiles := _tile(g["xfs"], TREE_TILE)
		for key: Vector2i in tiles:
			var picks: Array = tiles[key]
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = mesh
			mm.instance_count = picks.size()
			for i in picks.size():
				var xf: Transform3D = g["xfs"][picks[i]]
				var owner: Array = g["owners"][picks[i]]
				var stump: bool = owner[1]
				var table := _stump_instances if stump else _tree_instances
				if not table.has(owner[0]):
					table[owner[0]] = []
				table[owner[0]].append([mm, i, xf])
				mm.set_instance_transform(i, _hidden(xf) if stump else xf)
			var mmi := MultiMeshInstance3D.new()
			mmi.multimesh = mm
			mmi.visibility_range_end = TREE_RANGE
			resources_root.add_child(mmi)
	_build_ground_cover()


## Vegetation is batched per map tile, so tiles behind the camera or far away are skipped
## and distant tiles use the models' simpler versions.
const TREE_TILE := 64.0
const TREE_RANGE := 320.0
const COVER_TILE := 32.0


## Indices of `xfs` grouped by the map tile their origin falls in.
static func _tile(xfs: Array, size: float) -> Dictionary:
	var tiles := {}
	for i in xfs.size():
		var o: Vector3 = (xfs[i] as Transform3D).origin
		var key := Vector2i(floori(o.x / size), floori(o.z / size))
		if not tiles.has(key):
			tiles[key] = []
		tiles[key].append(i)
	return tiles


func _add_instance(groups: Dictionary, mesh: Mesh, xf: Transform3D, owner: Array) -> void:
	if not groups.has(mesh):
		groups[mesh] = {"xfs": [], "owners": []}
	groups[mesh]["xfs"].append(xf)
	groups[mesh]["owners"].append(owner)


## Grass tufts, bushes, flowers and mushrooms scattered over the map (no collision).
const GROUND_COVER := [
	["highlands/meadow", 0.45, 78], ["highlands/poppies", 0.48, 6], ["highlands/daisies", 0.46, 6],
	["highlands/hazel", 1.05, 7],
	["nature/mushroom_redGroup", 0.32, 1], ["nature/mushroom_tanGroup", 0.3, 1], ["nature/log", 0.5, 1],
]
const GROUND_COVER_COUNT := 26000


func _build_ground_cover() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = map_seed + 99
	var total := 0
	for entry: Array in GROUND_COVER:
		total += int(entry[2])
	var groups := {}
	var blades := ShaderMaterial.new()
	blades.shader = preload("res://assets/highlands/grass.gdshader")
	for k in GROUND_COVER_COUNT:
		var x := rng.randf_range(-GameData.MAP_WIDTH * 0.5 + 2, GameData.MAP_WIDTH * 0.5 - 2)
		var z := rng.randf_range(-GameData.MAP_LENGTH * 0.5 + 2, GameData.MAP_LENGTH * 0.5 - 2)
		var pick := rng.randi() % total
		var entry: Array = GROUND_COVER[0]
		for e: Array in GROUND_COVER:
			pick -= int(e[2])
			if pick < 0:
				entry = e
				break
		var y := Terrain.height(x, z)
		if y < Terrain.WATER_LEVEL + 0.15:
			continue
		var near_crown := false
		for t in GameData.TEAM_COUNT:
			if GameData.flat_distance(Vector3(x, 0, z), GameData.crown_pos(t)) < 9.0:
				near_crown = true
		if near_crown:
			continue
		var base := Transform3D(Basis(Vector3.UP, rng.randf() * TAU), Vector3(x, y - 0.04, z))
		var size: float = entry[1] * rng.randf_range(0.75, 1.3)
		for part: Array in Models.meshes_for_height("res://assets/%s.glb" % entry[0], size):
			if not groups.has(part[0]):
				if entry[0] in ["highlands/meadow", "highlands/poppies", "highlands/daisies"]:
					(part[0] as Mesh).surface_set_material(0, blades)
				groups[part[0]] = []
			groups[part[0]].append(base * (part[1] as Transform3D))
	for mesh: Mesh in groups:
		var xfs: Array = groups[mesh]
		var tiles := _tile(xfs, COVER_TILE)
		for key: Vector2i in tiles:
			var picks: Array = tiles[key]
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = mesh
			mm.instance_count = picks.size()
			for i in picks.size():
				mm.set_instance_transform(i, xfs[picks[i]])
			var mmi := MultiMeshInstance3D.new()
			mmi.multimesh = mm
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			resources_root.add_child(mmi)
			_ground_cover.append(mmi)
	_apply_quality()


static func _hidden(xf: Transform3D) -> Transform3D:
	return Transform3D(Basis().scaled(Vector3.ZERO), xf.origin)


## Show a tree standing, or felled (stump only).
func set_tree_standing(index: int, standing: bool) -> void:
	for r: Array in _tree_instances.get(index, []):
		(r[0] as MultiMesh).set_instance_transform(r[1], r[2] if standing else _hidden(r[2]))
	for r: Array in _stump_instances.get(index, []):
		(r[0] as MultiMesh).set_instance_transform(r[1], _hidden(r[2]) if standing else r[2])


## Server only: change a node's remaining amount on every peer.
func set_resource_amount(idx: int, value: int) -> void:
	_res_amount.rpc(idx, value)


func reset_resources() -> void:
	_res_reset.rpc()


func resource_snapshot() -> Dictionary:
	var out := {}
	for n in resource_nodes:
		if n.amount != n.max_amount:
			out[n.index] = n.amount
	return out


func apply_resource_snapshot(snapshot: Dictionary) -> void:
	for idx in snapshot:
		if idx >= 0 and idx < resource_nodes.size():
			resource_nodes[idx].set_amount(snapshot[idx])


@rpc("authority", "call_local", "reliable")
func _res_amount(idx: int, value: int) -> void:
	# Updates that arrive before this client has generated the map are covered by
	# the snapshot in the welcome message.
	if idx >= 0 and idx < resource_nodes.size():
		resource_nodes[idx].set_amount(value)


@rpc("authority", "call_local", "reliable")
func _res_reset() -> void:
	for n in resource_nodes:
		n.set_amount(n.max_amount)


# --- Effects (cosmetic, fire-and-forget) -------------------------------------

@rpc("authority", "call_local", "unreliable")
func structure_health(structure_name: String, fraction: float) -> void:
	var s := structures_root.get_node_or_null(structure_name) as Structure
	if s:
		s.set_health_fraction(fraction)


## An arrow following the same arc the server simulated.
@rpc("authority", "call_local", "unreliable")
func fx_arrow(from: Vector3, velocity: Vector3, duration: float) -> void:
	if Net.is_dedicated():
		return
	var m := BoxMesh.new()
	m.size = Vector3(0.05, 0.05, 0.8)
	var arrow := Visuals.mesh_instance(m, Color(0.85, 0.8, 0.65))
	fx_root.add_child(arrow)
	arrow.global_position = from
	var g := Vector3(0, -GameData.ARROW_GRAVITY, 0)
	var t := arrow.create_tween()
	t.tween_method(func(time: float) -> void:
		var pos := from + velocity * time + 0.5 * g * time * time
		var vel := velocity + g * time
		arrow.global_position = pos
		if vel.length_squared() > 0.01:
			arrow.look_at(pos + vel), 0.0, duration, duration)
	t.tween_interval(1.5)  # leave it stuck in the ground for a moment
	t.tween_callback(arrow.queue_free)


## Spell visuals: "frost" (bolt from -> to), "heal" (ring at from, radius = |to - from|),
## "blink" (flash at both ends), "gust" (wind from -> to), "summon" (warriors rising
## in a ring of radius |to - from|).
@rpc("authority", "call_local", "unreliable")
func fx_spell(kind: String, from: Vector3, to: Vector3) -> void:
	if Net.is_dedicated():
		return
	match kind:
		"frost":
			var s := SphereMesh.new()
			s.radius = 0.22
			s.height = 0.44
			_projectile(Visuals.mesh_instance(s, Color(0.6, 0.9, 1.0), Vector3.ZERO, 3.0), from, to, 45.0)
			Sfx.play_at("frost", from)
		"heal":
			var radius := from.distance_to(to)
			var ring := CylinderMesh.new()
			ring.top_radius = radius
			ring.bottom_radius = radius
			ring.height = 0.1
			var mat := Visuals.mat(Color(0.4, 1.0, 0.5, 0.5), 2.0).duplicate() as StandardMaterial3D
			var mi := MeshInstance3D.new()
			mi.mesh = ring
			mi.material_override = mat
			fx_root.add_child(mi)
			mi.global_position = from + Vector3(0, 0.2, 0)
			mi.scale = Vector3(0.1, 1, 0.1)
			var t := mi.create_tween().set_parallel()
			t.tween_property(mi, "scale", Vector3.ONE, 0.4)
			t.tween_property(mat, "albedo_color:a", 0.0, 0.8)
			t.chain().tween_callback(mi.queue_free)
			Sfx.play_at("heal", from)
		"blink":
			for p in [from, to]:
				debris(p, Color(0.75, 0.45, 1.0), 8)
			Sfx.play_at("blink", from)
			Sfx.play_at("blink", to)
		"gust":
			# A fan of pale streaks rushing outward.
			var dir := (to - from)
			var reach := dir.length()
			dir = dir.normalized()
			var side := dir.cross(Vector3.UP).normalized()
			for k in 9:
				var spread := (k - 4) / 4.0 * 0.55
				var d := (dir + side * spread).normalized()
				var streak := Visuals.box(Vector3(0.06, 0.06, 1.4), Color(0.9, 0.97, 1.0))
				var start := from + Vector3(0, randf_range(-0.6, 0.5), 0) + d * 0.8
				_projectile(streak, start, start + d * reach, 30.0)
			Sfx.play_at("blink", from, 2.0)
		"thunderclap", "battle_cry":
			var radius := from.distance_to(to)
			var color := Color(1.0, 0.9, 0.4) if kind == "thunderclap" else Color(1.0, 0.7, 0.2)
			_shockwave(from + Vector3(0, 0.3, 0), radius, color, 0.3 if kind == "thunderclap" else 0.6)
			if kind == "thunderclap":
				debris(from + Vector3(0, 0.3, 0), Color(0.45, 0.38, 0.3), 16)
				Sfx.play_at("boom", from, 2.0)
			else:
				Sfx.play_at("heal", from, 4.0)
		"siphon":
			# Crimson motes stream from the victim back into the caster.
			for k in 5:
				var orb := SphereMesh.new()
				orb.radius = 0.12
				orb.height = 0.24
				var mi := Visuals.mesh_instance(orb, Color(0.8, 0.15, 0.4), Vector3.ZERO, 3.0)
				var jitter := Vector3(randf_range(-0.4, 0.4), randf_range(-0.3, 0.3), randf_range(-0.4, 0.4))
				get_tree().create_timer(k * 0.06).timeout.connect(func() -> void:
					_projectile(mi, from + jitter, to, 28.0))
			Sfx.play_at("frost", from, -2.0)
		"hook":
			# A chain shoots out to the target, then reels back in.
			var length := from.distance_to(to)
			if length < 0.1:
				return
			var chain := Visuals.box(Vector3(0.07, 0.07, 1.0), Color(0.45, 0.47, 0.5))
			chain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var pivot := Node3D.new()
			fx_root.add_child(pivot)
			pivot.global_position = from
			pivot.look_at(to)
			pivot.add_child(chain)
			chain.position = Vector3(0, 0, -0.5)
			pivot.scale = Vector3(1, 1, 0.01)
			var t := pivot.create_tween()
			t.tween_property(pivot, "scale", Vector3(1, 1, length), 0.12)
			t.tween_property(pivot, "scale", Vector3(1, 1, 0.01), 0.2)
			t.tween_callback(pivot.queue_free)
			Sfx.play_at("swing", from, 2.0)
			get_tree().create_timer(0.12).timeout.connect(func() -> void:
				debris(to, Color(0.48, 0.6, 0.23), 8))
		"cloak":
			debris(from, Color(0.3, 0.25, 0.45), 14)
			Sfx.play_at("blink", from, -4.0)
		"ward", "ward_break":
			debris(from, Color(0.5, 0.7, 1.0), 10 if kind == "ward" else 18)
			Sfx.play_at("block" if kind == "ward_break" else "heal", from)
		"summon":
			var radius := from.distance_to(to)
			for k in 5:
				var a := TAU * k / 5.0
				debris(from + Vector3(cos(a), -0.8, sin(a)) * radius, Color(0.6, 0.8, 1.0), 10)
			Sfx.play_at("heal", from, 3.0)


## A jagged lightning bolt through the given points.
@rpc("authority", "call_local", "unreliable")
func fx_lightning(points: Array) -> void:
	if Net.is_dedicated() or points.size() < 2:
		return
	var holder := Node3D.new()
	fx_root.add_child(holder)
	for k in points.size() - 1:
		var a: Vector3 = points[k]
		var b: Vector3 = points[k + 1]
		var prev := a
		var segments := maxi(3, int(a.distance_to(b) / 2.5))
		for n in segments:
			var next := a.lerp(b, float(n + 1) / segments)
			if n < segments - 1:
				next += Vector3(randf_range(-0.9, 0.9), randf_range(-0.7, 0.7), randf_range(-0.9, 0.9))
			var seg_len := prev.distance_to(next)
			var m := BoxMesh.new()
			m.size = Vector3(0.14, 0.14, seg_len)
			var bolt := Visuals.mesh_instance(m, Color(0.7, 0.8, 1.0), Vector3.ZERO, 4.0)
			bolt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			holder.add_child(bolt)
			bolt.global_position = (prev + next) * 0.5
			if seg_len > 0.01:
				bolt.look_at(next)
			prev = next
	Sfx.play_at("lightning", points[0], 4.0)
	var flash := OmniLight3D.new()
	flash.light_color = Color(0.8, 0.85, 1.0)
	flash.light_energy = 6.0
	flash.omni_range = 12.0
	holder.add_child(flash)
	flash.global_position = points[1]
	var t := holder.create_tween()
	t.tween_interval(0.22)
	t.tween_callback(holder.queue_free)


## Clang of a blocked hit, or the bright ring of a parry.
@rpc("authority", "call_local", "unreliable")
func fx_block(pos: Vector3, parry: bool) -> void:
	if Net.is_dedicated():
		return
	Sfx.play_at("parry" if parry else "block", pos, 2.0)
	debris(pos, Color(1.0, 0.95, 0.6) if parry else Color(0.8, 0.8, 0.8), 6 if parry else 3)


@rpc("authority", "call_local", "unreliable")
func fx_repair(pos: Vector3) -> void:
	if Net.is_dedicated():
		return
	Sfx.play_at("repair", pos)
	debris(pos, Color(0.95, 0.85, 0.4), 5)


@rpc("authority", "call_local", "unreliable")
func fx_ram(pos: Vector3) -> void:
	if Net.is_dedicated():
		return
	Sfx.play_at("ram", pos, 4.0)
	debris(pos, Color(0.5, 0.4, 0.3), 8)


## A catapult boulder flying the arc the server simulated, then smashing.
@rpc("authority", "call_local", "unreliable")
func fx_boulder(catapult_name: String, from: Vector3, velocity: Vector3, duration: float, radius: float) -> void:
	if Net.is_dedicated():
		return
	var cat := structures_root.get_node_or_null(catapult_name) as Structure
	if cat:
		cat.play_fire()
	Sfx.play_at("catapult", from)
	var s := SphereMesh.new()
	s.radius = 0.45
	s.height = 0.9
	s.radial_segments = 8
	s.rings = 4
	var rock := Visuals.mesh_instance(s, Color(0.5, 0.5, 0.52))
	fx_root.add_child(rock)
	rock.global_position = from
	var g := Vector3(0, -GameData.ARROW_GRAVITY, 0)
	var t := rock.create_tween()
	t.tween_method(func(time: float) -> void:
		rock.global_position = from + velocity * time + 0.5 * g * time * time, 0.0, duration, duration)
	t.tween_callback(func() -> void:
		var hit := rock.global_position
		rock.queue_free()
		Sfx.play_at("boom", hit, 6.0)
		debris(hit + Vector3(0, 0.5, 0), Color(0.5, 0.5, 0.52), 10))


## Little flying chips when something is hit.
func debris(pos: Vector3, color: Color, count := 4) -> void:
	if Net.is_dedicated():
		return
	for i in count:
		var chip := Visuals.box(Vector3.ONE * randf_range(0.1, 0.2), color)
		fx_root.add_child(chip)
		chip.global_position = pos
		var dir := Vector3(randf_range(-1, 1), randf_range(0.6, 1.4), randf_range(-1, 1))
		var t := chip.create_tween().set_parallel()
		t.tween_property(chip, "global_position", pos + dir * 1.2, 0.35).set_ease(Tween.EASE_OUT)
		t.tween_property(chip, "rotation", Vector3(randf() * 6, randf() * 6, 0), 0.35)
		t.chain().tween_property(chip, "global_position:y", 0.05, 0.25).set_ease(Tween.EASE_IN)
		t.chain().tween_interval(0.6)
		t.chain().tween_callback(chip.queue_free)

@rpc("authority", "call_local", "unreliable")
func fx_bolt(from: Vector3, to: Vector3) -> void:
	if Net.is_dedicated():
		return
	var m := BoxMesh.new()
	m.size = Vector3(0.08, 0.08, 1.2)
	_projectile(Visuals.mesh_instance(m, Color(0.35, 0.25, 0.15)), from, to, 60.0)
	Sfx.play_at("bolt", from)


@rpc("authority", "call_local", "unreliable")
func fx_fireball(from: Vector3, to: Vector3, radius: float) -> void:
	if Net.is_dedicated():
		return
	var s := SphereMesh.new()
	s.radius = 0.35
	s.height = 0.7
	var travel := _projectile(Visuals.mesh_instance(s, Color(1.0, 0.5, 0.1), Vector3.ZERO, 3.0), from, to, 35.0)
	Sfx.play_at("fireball", from)
	await get_tree().create_timer(travel).timeout
	Sfx.play_at("boom", to, 4.0)
	var boom_mesh := SphereMesh.new()
	boom_mesh.radius = 1.0
	boom_mesh.height = 2.0
	var boom := MeshInstance3D.new()
	boom.mesh = boom_mesh
	var mat := Visuals.mat(Color(1.0, 0.45, 0.1, 0.6), 2.0).duplicate() as StandardMaterial3D
	boom.material_override = mat
	fx_root.add_child(boom)
	boom.global_position = to
	boom.scale = Vector3.ONE * 0.3
	var t := boom.create_tween().set_parallel()
	t.tween_property(boom, "scale", Vector3.ONE * radius, 0.35)
	t.tween_property(mat, "albedo_color:a", 0.0, 0.35)
	t.chain().tween_callback(boom.queue_free)


## Magic Missiles: glowing bolts that follow the paths the server simulated.
@rpc("authority", "call_local", "unreliable")
func fx_missiles(paths: Array, delays: Array, speed: float, color: Color) -> void:
	if Net.is_dedicated():
		return
	for k in paths.size():
		var points: PackedVector3Array = paths[k]
		if points.size() < 2:
			continue
		var orb := SphereMesh.new()
		orb.radius = 0.16
		orb.height = 0.32
		var mi := Visuals.mesh_instance(orb, color.lightened(0.2), Vector3.ZERO, 1.6)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		fx_root.add_child(mi)
		mi.global_position = points[0]
		var t := mi.create_tween()
		t.tween_interval(float(delays[k]))
		t.tween_callback(func() -> void:
			mi.visible = true
			Sfx.play_at("frost", points[0], -4.0))
		for i in range(1, points.size()):
			t.tween_property(mi, "global_position", points[i], maxf(points[i - 1].distance_to(points[i]) / speed, 0.01))
		var last: Vector3 = points[points.size() - 1]
		t.tween_callback(func() -> void:
			debris(last, color.lightened(0.3), 6)
			mi.queue_free())


## An expanding flat ring (thunderclap, battle cry).
func _shockwave(at: Vector3, radius: float, color: Color, seconds: float) -> void:
	var ring := TorusMesh.new()
	ring.inner_radius = 0.85
	ring.outer_radius = 1.0
	var mat := Visuals.mat(Color(color.r, color.g, color.b, 0.8), 2.5).duplicate() as StandardMaterial3D
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var mi := MeshInstance3D.new()
	mi.mesh = ring
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx_root.add_child(mi)
	mi.global_position = at
	mi.scale = Vector3(0.3, 1.0, 0.3)
	var t := mi.create_tween().set_parallel()
	t.tween_property(mi, "scale", Vector3(radius, 1.0, radius), seconds)
	t.tween_property(mat, "albedo_color:a", 0.0, seconds * 1.4)
	t.chain().tween_callback(mi.queue_free)


## A warning ring where a meteor will land, then the meteor itself and the blast.
@rpc("authority", "call_local", "unreliable")
func fx_meteor(at: Vector3, radius: float, delay: float) -> void:
	if Net.is_dedicated():
		return
	var ring := CylinderMesh.new()
	ring.top_radius = radius
	ring.bottom_radius = radius
	ring.height = 0.12
	var ring_mat := Visuals.mat(Color(1.0, 0.18, 0.02, 0.5), 3.0).duplicate() as StandardMaterial3D
	ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var mi := MeshInstance3D.new()
	mi.mesh = ring
	mi.material_override = ring_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx_root.add_child(mi)
	mi.global_position = at + Vector3(0, 0.25, 0)
	var pulse := mi.create_tween().set_loops()
	pulse.tween_property(ring_mat, "albedo_color:a", 0.75, 0.25)
	pulse.tween_property(ring_mat, "albedo_color:a", 0.35, 0.25)
	Sfx.play_at("fireball", at, 2.0)
	# The rock falls from high up so it lands exactly when the damage happens.
	var rock_mesh := SphereMesh.new()
	rock_mesh.radius = 1.4
	rock_mesh.height = 2.6
	var rock := Visuals.mesh_instance(rock_mesh, Color(1.0, 0.4, 0.1), Vector3.ZERO, 2.5)
	var sky := at + Vector3(18, 60, 10)
	var fall := minf(delay, 1.0)
	get_tree().create_timer(delay - fall).timeout.connect(func() -> void:
		_projectile(rock, sky, at, sky.distance_to(at) / fall))
	await get_tree().create_timer(delay).timeout
	pulse.kill()
	mi.queue_free()
	Sfx.play_at("boom", at, 8.0)
	debris(at + Vector3(0, 0.5, 0), Color(0.35, 0.3, 0.25), 24)
	var boom_mesh := SphereMesh.new()
	boom_mesh.radius = 1.0
	boom_mesh.height = 2.0
	var boom := MeshInstance3D.new()
	boom.mesh = boom_mesh
	var mat := Visuals.mat(Color(1.0, 0.4, 0.08, 0.7), 2.0).duplicate() as StandardMaterial3D
	boom.material_override = mat
	fx_root.add_child(boom)
	boom.global_position = at
	boom.scale = Vector3.ONE * 0.5
	var t := boom.create_tween().set_parallel()
	t.tween_property(boom, "scale", Vector3.ONE * radius * 1.1, 0.45)
	t.tween_property(mat, "albedo_color:a", 0.0, 0.5)
	t.chain().tween_callback(boom.queue_free)


## Moves a mesh from -> to and frees it. Returns the travel time.
func _projectile(mi: MeshInstance3D, from: Vector3, to: Vector3, speed: float) -> float:
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx_root.add_child(mi)
	mi.global_position = from
	if from.distance_to(to) > 0.01:
		mi.look_at(to)
	var duration := maxf(from.distance_to(to) / speed, 0.05)
	var t := mi.create_tween()
	t.tween_property(mi, "global_position", to, duration)
	t.tween_callback(mi.queue_free)
	return duration


# --- Terrain ---------------------------------------------------------------------

func _build_terrain() -> void:
	var size := Terrain.sample_size()
	var body := StaticBody3D.new()
	body.name = "Terrain"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var hm := HeightMapShape3D.new()
	hm.map_width = size.x
	hm.map_depth = size.y
	# The shape is scaled 2x to match the 2 m sample spacing, so heights are halved.
	var data := PackedFloat32Array()
	data.resize(size.x * size.y)
	for iz in size.y:
		for ix in size.x:
			data[iz * size.x + ix] = Terrain.sample(ix, iz) / Terrain.SPACING
	hm.map_data = data
	shape.shape = hm
	shape.scale = Vector3.ONE * Terrain.SPACING
	body.add_child(shape)
	add_child(body)
	if Net.is_dedicated():
		return

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var x0 := -GameData.MAP_WIDTH * 0.5
	var z0 := -GameData.MAP_LENGTH * 0.5
	for iz in size.y - 1:
		for ix in size.x - 1:
			var quad := [Vector2i(ix, iz), Vector2i(ix + 1, iz), Vector2i(ix + 1, iz + 1), Vector2i(ix, iz + 1)]
			for k in [0, 1, 2, 0, 2, 3]:
				var g: Vector2i = quad[k]
				var v := Vector3(x0 + g.x * Terrain.SPACING, Terrain.sample(g.x, g.y), z0 + g.y * Terrain.SPACING)
				st.set_color(_ground_color(g.x, g.y, v))
				st.add_vertex(v)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://assets/highlands/terrain.gdshader")
	mat.set_shader_parameter("meadow", preload("res://assets/highlands/grass.png"))
	mat.set_shader_parameter("water_level", Terrain.WATER_LEVEL)
	mi.material_override = mat
	add_child(mi)

	var water := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(GameData.MAP_WIDTH, GameData.MAP_LENGTH)
	water.mesh = plane
	var water_mat := ShaderMaterial.new()
	water_mat.shader = preload("res://assets/highlands/river.gdshader")
	var waves := NoiseTexture2D.new()
	waves.width = 256
	waves.height = 256
	waves.seamless = true
	var noise := FastNoiseLite.new()
	noise.frequency = 0.09
	waves.noise = noise
	water_mat.set_shader_parameter("ripples", waves)
	water.material_override = water_mat
	water.position.y = Terrain.WATER_LEVEL
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(water)


func _ground_color(ix: int, iz: int, v: Vector3) -> Color:
	var slope := maxf(absf(Terrain.sample(ix + 1, iz) - Terrain.sample(ix - 1, iz)),
		absf(Terrain.sample(ix, iz + 1) - Terrain.sample(ix, iz - 1))) / (2.0 * Terrain.SPACING)
	var grass := Color(0.38, 0.48, 0.28).lerp(Color(0.56, 0.54, 0.31), clampf(v.y / 12.0, 0.0, 1.0))
	var c := grass
	if v.y < Terrain.WATER_LEVEL + 0.3:
		c = Color(0.58, 0.52, 0.38)  # muddy banks and riverbed
	elif slope > 0.55:
		c = grass.lerp(Color(0.5, 0.48, 0.44), clampf((slope - 0.55) * 3.0, 0.0, 1.0))  # rock
	for t in GameData.TEAM_COUNT:
		var base := Vector2(0, (GameData.BASE_Z + 8.0) * GameData.team_sign(t))
		var d := Vector2(v.x, v.z).distance_to(base)
		if d < Terrain.BASE_FLAT_RADIUS:
			c = c.lerp(GameData.team_color(t), 0.15 * (1.0 - d / Terrain.BASE_FLAT_RADIUS))
	# A little per-vertex variation so slopes read clearly.
	var jitter := fmod(absf(sin(ix * 12.9898 + iz * 78.233) * 43758.5453), 1.0) * 0.06 - 0.03
	return Color(c.r + jitter, c.g + jitter, c.b + jitter)


# --- Static arena --------------------------------------------------------------

func _build_arena() -> void:
	var env := WorldEnvironment.new()
	var environment := Environment.new()
	var sky := Sky.new()
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = preload("res://assets/highlands/sky.gdshader")
	sky_mat.set_shader_parameter("panorama", preload("res://assets/highlands/horizon.png"))
	sky.sky_material = sky_mat
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("c2d0f6")
	environment.ambient_light_energy = 0.52
	# Distance haze: depth on a big map, and hides the far edge.
	environment.fog_enabled = true
	environment.fog_light_color = Color(0.72, 0.8, 0.88)
	environment.fog_density = 0.0022
	environment.fog_sky_affect = 0.0
	env.environment = environment
	add_child(env)

	var sun := DirectionalLight3D.new()
	_sun = sun
	sun.rotation_degrees = Vector3(-37, 42, 0)
	sun.light_color = Color("ffecd0")
	sun.light_energy = 0.87
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 80.0
	add_child(sun)

	var w := GameData.MAP_WIDTH
	var l := GameData.MAP_LENGTH
	# Flat ground outside the walls (the playable terrain is built once the seed is known).
	var outside := Color(0.33, 0.5, 0.25)
	add_child(Visuals.box(Vector3(w + 200, 1, 100), outside, Vector3(0, -0.5, l * 0.5 + 50.5)))
	add_child(Visuals.box(Vector3(w + 200, 1, 100), outside, Vector3(0, -0.5, -l * 0.5 - 50.5)))
	add_child(Visuals.box(Vector3(100, 1, l), outside, Vector3(w * 0.5 + 50.5, -0.5, 0)))
	add_child(Visuals.box(Vector3(100, 1, l), outside, Vector3(-w * 0.5 - 50.5, -0.5, 0)))
	# The rampart art covers the original boundary colliders.
	var wall_color := Color(0.4, 0.3, 0.2)
	add_child(Visuals.static_box(Vector3(w, 6, 1), wall_color, Vector3(0, 3, l * 0.5 + 0.5)))
	add_child(Visuals.static_box(Vector3(w, 6, 1), wall_color, Vector3(0, 3, -l * 0.5 - 0.5)))
	add_child(Visuals.static_box(Vector3(1, 6, l), wall_color, Vector3(w * 0.5 + 0.5, 3, 0)))
	add_child(Visuals.static_box(Vector3(1, 6, l), wall_color, Vector3(-w * 0.5 - 0.5, 3, 0)))

	if Net.is_dedicated():
		return
	_build_ramparts(w, l)
	for t in GameData.TEAM_COUNT:
		var crown_pos := GameData.crown_pos(t)
		var court := Models.heraldry("court", t)
		court.position = Vector3(crown_pos.x, 0, crown_pos.z)
		court.scale = Vector3(GameData.NO_BUILD_RADIUS / 6.0, crown_pos.y, GameData.NO_BUILD_RADIUS / 6.0)
		add_child(court)
		for x in [-18.0, 18.0]:
			var banner := Models.heraldry("standard", t)
			banner.position = Vector3(x, 0, GameData.team_sign(t) * GameData.SPAWN_Z)
			banner.rotation.y = PI * 0.5
			add_child(banner)


## Dress the existing boundary colliders. Towers sit outside the playable area.
func _build_ramparts(width: float, length: float) -> void:
	var wall := preload("res://assets/highlands/rampart.glb")
	var tower := preload("res://assets/highlands/watchtower.glb")
	for edge in 4:
		var span := width if edge % 2 == 0 else length
		var depth := length if edge % 2 == 0 else width
		var side := Node3D.new()
		side.rotation.y = edge * PI * 0.5
		add_child(side)
		var count := ceili(span / 16.0)
		var step := span / count
		for i in count:
			var section := wall.instantiate() as Node3D
			section.scale.x = step / 16.0
			section.position = Vector3((i + 0.5) * step - span * 0.5, 0, -depth * 0.5)
			side.add_child(section)
			if i % 5 == 2:
				var keep := tower.instantiate() as Node3D
				keep.position = section.position + Vector3(0, 0, -5.0)
				side.add_child(keep)
