class_name SpellFx
extends Node3D
## Visual playback only. All positions, area sizes and missile paths come from World.
## Never attach a transient cast to a player who might cloak or teleport away.

const FIRE := Color("ff581a")
const FROST := Color("49dbff")
const STORM := Color("858aff")
const WARD := Color("429bff")
const GOLD := Color("ffb32e")
const SPIRIT := Color("5efbff")
const BLOOD := Color("ff246a")
const VIOLET := Color("b766ff")
const WIND := Color("affff3")

var _lights := 0
var _rng := RandomNumberGenerator.new()


## Bound the number of overlapping lights during large team fights. The unlit
## effects and warning markers remain visible on Low and beyond the light range.
func _flash(at: Vector3, tint: Color, reach: float, duration: float) -> void:
	if _lights >= 4 * Settings.quality():
		return
	var camera := get_viewport().get_camera_3d()
	if camera and camera.global_position.distance_squared_to(at) > 3600.0:
		return
	var light := OmniLight3D.new()
	light.light_color = tint
	light.omni_range = reach
	light.light_energy = 3.5
	add_child(light)
	light.global_position = at
	_lights += 1
	light.tree_exiting.connect(func() -> void: _lights -= 1)
	var t := light.create_tween()
	t.tween_property(light, "light_energy", 0.0, duration)
	t.tween_callback(light.queue_free)


func cast(kind: String, start: Vector3, end: Vector3) -> void:
	var radius := start.distance_to(end)
	match kind:
		"frost":
			Sfx.play_at("frost", start)
			_flight([start, end], FROST, 45.0, 0.24, _freeze.bind(end))
		"heal":
			Sfx.play_at("heal", start)
			_aura(start, radius, Color("37ff91"), 1.18, 6)
		"battle_cry":
			Sfx.play_at("rally", start)
			_aura(start, radius, GOLD, 0.88, 12)
		"thunderclap":
			Sfx.play_at("boom", start, 2.0)
			var center := start + Vector3.UP * 0.2
			SpellArt.sigil(self, start, radius, Color("ffe351"), 0.56, 10)
			for k in 10:
				var point := center + Vector3.RIGHT.rotated(Vector3.UP, k * TAU / 10.0) * radius
				point.y = maxf(point.y, Terrain.height_at(point) + 0.15)
				_arc(center, point, GOLD, 0.3)
			SpellArt.burst(self, center, GOLD, radius, 3.8, 0.68, 64, 0.36, false, true)
			_flash(center, GOLD, radius, 0.34)
		"blink":
			for p: Vector3 in [start, end]:
				Sfx.play_at("blink", p)
				SpellArt.flare(self, p, VIOLET, Vector2(3.2, 6.0), 0.46)
				SpellArt.sigil(self, p - Vector3.UP, 1.35, VIOLET, 0.58, 4)
				SpellArt.burst(self, p - Vector3.UP, VIOLET, 0.95, 2.6, 0.59, 32, 0.48, true)
				_flash(p, VIOLET, 3.5, 0.3)
			SpellArt.ribbon(self, [start, end], VIOLET, 0.28, 0.18, 5.0)
		"gust":
			_gust(start, end)
		"siphon":
			_siphon(start, end)
		"hook":
			_hook(start, end)
		"cloak":
			Sfx.play_at("cloak", start)
			SpellArt.flare(self, start, Color("211039"), Vector2(4, 5), 0.62, true, false)
			SpellArt.burst(self, start - Vector3.UP, Color("603084"), 0.9, 2.2, 0.86, 55, 0.43, true, true)
			_spiral(start, VIOLET, 1.0, 0.48)
		"ward", "ward_break":
			var broken := kind == "ward_break"
			Sfx.play_at("shatter" if broken else "ward", start)
			SpellArt.burst(self, start, WARD, 2.15 if broken else 0.94, 2.0, 0.58, 42, 0.32, false, broken)
			if not broken:
				_spiral(start, WARD, 1.06, 0.44)
			_flash(start, WARD, 3.5, 0.32)
		"summon":
			Sfx.play_at("summon", start)
			var count := int(GameData.item("spectral_warriors")["count"])
			for k in count:
				var a := TAU * k / count
				var p := start + Vector3(cos(a), 0, sin(a)) * radius
				p.y = Terrain.height_at(p) + 0.1
				SpellArt.sigil(self, p, 0.95, SPIRIT, 1.0, 5)
				SpellArt.flare(self, p + Vector3.UP, SPIRIT, Vector2(1.8, 5), 0.66)
				SpellArt.burst(self, p, SPIRIT, 0.7, 2.6, 1.0, 18, 0.38, true)
			_flash(start, SPIRIT, 5.0, 0.6)


func _aura(at: Vector3, radius: float, tint: Color, seconds: float, points: int) -> void:
	SpellArt.sigil(self, at, radius, tint, seconds, points)
	SpellArt.burst(self, at, tint, radius, 2.4, seconds, 96, 0.65, true)
	_flash(at + Vector3.UP, tint, radius, seconds * 0.72)
	# Rising shafts along the circumference. Leave the interior clear for aiming.
	for i in points:
		var p := at + Vector3.RIGHT.rotated(Vector3.UP, TAU * i / points) * radius * 0.8
		p.y = maxf(p.y, Terrain.height_at(p)) + 0.85
		SpellArt.flare(self, p, tint, Vector2(1.3, 6.0), seconds, false, false)


func _spiral(at: Vector3, tint: Color, radius: float, seconds: float) -> void:
	for side in [-1.0, 1.0]:
		var path := PackedVector3Array()
		for k in 33:
			var t := k / 32.0
			var d := Vector3.RIGHT.rotated(Vector3.UP, TAU * t)
			path.append(at + d * radius * float(side) + Vector3.UP * (2.0 * t - 1.0))
		SpellArt.ribbon(self, path, tint, 0.18, seconds, 2.7)


func _gust(start: Vector3, end: Vector3) -> void:
	Sfx.play_at("gust", start)
	var axis := end - start
	# The server tests a 60-degree half angle.
	for k in range(-4, 5):
		var forward := axis.rotated(Vector3.UP, k * PI / 12.0)
		var right := forward.cross(Vector3.UP).normalized()
		var path := PackedVector3Array()
		for i in 21:
			var t := i / 20.0
			var curl := (t * TAU + k) * 1.2
			path.append(start + forward * t + (right * cos(curl) + Vector3.UP * sin(curl)) * t * 0.8)
		SpellArt.ribbon(self, path, WIND, 0.23, 0.33, 4.5)
	SpellArt.burst(self, start.lerp(end, 0.73), WIND, 3.2, 1.6, 0.54, 28, 0.25)


func _siphon(start: Vector3, end: Vector3) -> void:
	Sfx.play_at("siphon", start)
	var axis := start.direction_to(end)
	var right := axis.cross(Vector3.UP if absf(axis.y) < 0.95 else Vector3.RIGHT).normalized()
	var up := axis.cross(right)
	for i in 3:
		var path := PackedVector3Array()
		for k in 31:
			var t := k / 30.0
			var a := TAU * (i / 3.0 + t * 1.5)
			var offset := (right * cos(a) + up * sin(a)) * sin(t * PI) * 0.68
			path.append(start.lerp(end, t) + offset)
		_flight(path, BLOOD, 28.0, 0.14, _absorb.bind(end), i * 0.075)


func _absorb(at: Vector3) -> void:
	SpellArt.burst(self, at, BLOOD, 0.72, 1.5, 0.4, 14, 0.32)


func _hook(start: Vector3, end: Vector3) -> void:
	var length := start.distance_to(end)
	if length < 0.1:
		return
	Sfx.play_at("swing", start, 2.0)
	var chain := MultiMeshInstance3D.new()
	var links := MultiMesh.new()
	var ring := TorusMesh.new()
	ring.inner_radius = 0.061
	ring.outer_radius = 0.133
	ring.rings = 12
	ring.ring_segments = 5
	links.mesh = ring
	links.transform_format = MultiMesh.TRANSFORM_3D
	links.instance_count = ceili(length / 0.2)
	for i in links.instance_count:
		var basis := Basis(Vector3.BACK, (i % 2) * PI * 0.5 + 0.43).scaled(Vector3(1, 1, 1.45))
		links.set_instance_transform(i, Transform3D(basis, Vector3.FORWARD * (i + 0.5) * length / links.instance_count))
	links.visible_instance_count = 0
	chain.multimesh = links
	chain.material_override = Visuals.mat(Color("bac885"), 0.52)
	chain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(chain)
	chain.global_position = start
	chain.look_at(end, Vector3.RIGHT if absf(start.direction_to(end).y) > 0.99 else Vector3.UP)
	var tip := SpellArt.flare(chain, start, Color("bcff40"), Vector2.ONE * 1.5)
	var tween := chain.create_tween()
	tween.tween_property(links, "visible_instance_count", links.instance_count, 0.12)
	tween.parallel().tween_property(tip, "global_position", end, 0.12)
	tween.tween_callback(func() -> void:
		SpellArt.burst(self, end, Color("bcff40"), 1.0, 1.7, 0.4, 20, 0.27, false, true))
	tween.tween_property(links, "visible_instance_count", 0, 0.2)
	tween.parallel().tween_property(tip, "global_position", start, 0.2)
	tween.tween_callback(chain.queue_free)


func lightning(points: Array) -> void:
	if points.size() < 2:
		return
	Sfx.play_at("lightning", points[0], 4.0)
	for i in range(1, points.size()):
		var start: Vector3 = points[i - 1]
		var end: Vector3 = points[i]
		_arc(start, end, STORM, 0.55)
		_arc(start, end, FROST, 0.23)
		SpellArt.flare(self, end, STORM, Vector2.ONE * 3.5, 0.32)
		SpellArt.burst(self, end, FROST, 1.4, 2.1, 0.46, 28, 0.28, false, true)
		_flash(end, STORM, 6.0, 0.26)


func _arc(start: Vector3, end: Vector3, tint: Color, width: float) -> void:
	var path := PackedVector3Array([start])
	var steps := clampi(ceili(start.distance_to(end) * 1.6), 4, 52)
	var jitter := minf(start.distance_to(end) * 0.08, 0.48)
	for i in range(1, steps):
		var offset := Vector3(_rng.randf_range(-1, 1), _rng.randf_range(-1, 1), _rng.randf_range(-1, 1))
		var p := start.lerp(end, float(i) / steps) + offset * jitter
		path.append(p)
		if i % 5 == 3 and Settings.quality() > 0:
			var fork := p + offset * jitter * 2.6
			SpellArt.ribbon(self, [p, fork + Vector3.UP * 0.23, fork + offset * jitter], tint, width * 0.48, 0.2)
	path.append(end)
	SpellArt.ribbon(self, path, tint, width, 0.31)


func fireball(start: Vector3, end: Vector3, radius: float) -> void:
	Sfx.play_at("fireball", start)
	_flight([start, end], FIRE, 35.0, 0.43, _explode.bind(end, radius, false))


func meteor(at: Vector3, radius: float, delay: float) -> void:
	Sfx.play_at("fireball", at, 2.0)
	SpellArt.sigil(self, at, radius, Color("ff2b09"), delay, 12, true)
	var sky := at + Vector3(18, 60, 10)
	var fall := clampf(delay, 0.05, 1.0)
	_flight([sky, at], FIRE, sky.distance_to(at) / fall, 1.55, _explode.bind(at, radius, true), delay - fall)


func missiles(paths: Array, delays: Array, speed: float, color: Color) -> void:
	var tint := color.lerp(VIOLET, 0.74)
	for i in paths.size():
		var path: PackedVector3Array = paths[i]
		if path.size() >= 2:
			_flight(path, tint, speed, 0.18, _missile_hit.bind(path[-1], tint), delays[i], "missile")


## The trail uses the exact same polyline and travel time as the moving core.
## Delay creation until launch, rather than parking invisible particles at spawn.
func _flight(path: PackedVector3Array, tint: Color, speed: float, size: float,
		impact: Callable, delay := 0.0, sound := "") -> void:
	if delay > 0.0:
		create_tween().tween_callback(_flight.bind(path, tint, speed, size, impact, 0.0, sound)).set_delay(delay)
		return
	if sound != "":
		Sfx.play_at(sound, path[0], -3.0)
	var length := 0.0
	for i in range(1, path.size()):
		length += path[i - 1].distance_to(path[i])
	if length < 0.001:
		impact.call()
		return
	var duration := maxf(length / speed, 0.05)
	var fire := tint == FIRE
	var core := SpellArt.flare(self, path[0], tint, Vector2.ONE * size * 6.0, 0.0, fire, not fire)
	if fire:
		SpellArt.ember(core, path[0], size, size > 1.0)
	SpellArt.ribbon(self, path, tint, size * 1.9, duration, 2.2 + size * 6.0)
	if Settings.quality() > 0:
		# Satellites twist around the path without changing the impact point.
		for side in [-1.0, 1.0]:
			var strand := PackedVector3Array()
			for i in range(1, path.size()):
				var samples := clampi(ceili(path[i - 1].distance_to(path[i]) * 3.0), 1, 90)
				for j in samples:
					var phase := strand.size() * 0.58
					var offset := Vector3(cos(phase), sin(phase), cos(phase)) * size * float(side)
					strand.append(path[i - 1].lerp(path[i], float(j) / samples) + offset)
			strand.append(path[-1])
			SpellArt.ribbon(self, strand, tint.lightened(0.25), size * 0.53, duration, 1.6 + size * 4.0)
	var t := core.create_tween()
	for i in range(1, path.size()):
		var distance := path[i - 1].distance_to(path[i])
		if distance > 0.0:
			t.tween_property(core, "global_position", path[i], duration * distance / length)
	t.tween_callback(impact)
	t.tween_callback(core.queue_free)


func _missile_hit(at: Vector3, tint: Color) -> void:
	SpellArt.flare(self, at, tint, Vector2.ONE * 3.0, 0.33)
	SpellArt.burst(self, at, tint, 1.25, 1.8, 0.52)
	_flash(at, tint, 3.0, 0.3)


func _freeze(at: Vector3) -> void:
	Sfx.play_at("shatter", at, -3.0)
	SpellArt.burst(self, at, FROST, 1.8, 2.8, 0.6, 42, 0.26, false, true)
	SpellArt.flare(self, at, FROST, Vector2.ONE * 4.1, 0.44)
	_flash(at, FROST, 4.0, 0.36)
	# Six long crystalline splinters radiate from a smaller, bright core.
	for i in 6:
		var ray := Vector3.RIGHT.rotated(Vector3.BACK, i * PI / 3.0)
		ray = ray.rotated(Vector3.UP, 0.65)
		SpellArt.ribbon(self, [at, at + ray * 1.4], FROST, 0.27, 0.18, 1.4)


func _explode(at: Vector3, radius: float, meteor_hit: bool) -> void:
	Sfx.play_at("boom", at, 8.0 if meteor_hit else 4.0)
	var center := at + Vector3.UP * radius * 0.15
	_flash(center, FIRE, radius * 2.0, 0.66)
	SpellArt.flare(self, center, FIRE, Vector2.ONE * radius * 3.1, 0.68, true)
	SpellArt.burst(self, center, GOLD, radius, radius * 1.1, 0.8, 72, 0.46, false, true)
	SpellArt.burst(self, center, FIRE, radius * 0.78, radius, 1.12, 48, 0.72)
	SpellArt.sigil(self, at, radius, FIRE, 0.58, 9)
	var plumes := 6 if meteor_hit else 4
	for i in plumes:
		var d := Vector3.RIGHT.rotated(Vector3.UP, TAU * i / plumes)
		var plume := SpellArt.flare(self, center, Color("ff932d"), Vector2(radius, radius * 2.4), 0.58, true, false)
		var end := center + (d + Vector3.UP * _rng.randf()) * radius * 0.8
		var t := plume.create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		t.tween_property(plume, "global_position", end, 0.46)
	if meteor_hit:
		SpellArt.burst(self, at, Color("804934"), radius, 8.0, 1.15, 50, 0.47, false, true)


func earth(at: Vector3, crumble: bool) -> void:
	var center := at + Vector3.UP * (1.3 if crumble else 0.2)
	SpellArt.burst(self, center, Color("b37040"), 2.2, 3.0, 0.8, 46, 0.39, false, true)
	SpellArt.burst(self, center, GOLD, 1.8, 2.7, 0.74, 30, 0.37, not crumble)
	if not crumble:
		SpellArt.sigil(self, at, 2.15, GOLD, 0.65, 4)
		_flash(center, GOLD, 4.0, 0.4)


func vanish(at: Vector3, team: int) -> void:
	var tint := GameData.team_color(team).lightened(0.38)
	SpellArt.burst(self, at - Vector3.UP, tint, 0.85, 2.5, 0.85, 32, 0.45, true)
	SpellArt.flare(self, at, tint, Vector2(1.7, 4), 0.4)
