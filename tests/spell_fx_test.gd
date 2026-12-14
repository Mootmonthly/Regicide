extends Node3D
## Exercise playback and cleanup without networking or a renderer.
## godot --headless --fixed-fps 60 tests/spell_fx_test.tscn

var failures := 0


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + label)


func _ready() -> void:
	Terrain.setup(123)
	var fx := SpellFx.new()
	add_child(fx)
	var a := Vector3(0, 0, 300)
	var b := a + Vector3.RIGHT * 8.0
	var path := PackedVector3Array([a, a + Vector3(2, 2, 1), b, b])
	for quality in [0, 2]:
		Settings.values["graphics"]["quality"] = quality
		for kind in ["frost", "heal", "blink", "gust", "thunderclap", "battle_cry",
				"siphon", "hook", "cloak", "ward", "ward_break", "summon"]:
			var before := fx.get_child_count()
			fx.cast(kind, a, b)
			check(fx.get_child_count() > before, kind)
		fx.lightning([a, b, b + Vector3.UP, a])
		fx.fireball(a, b, 4.0)
		fx.missiles([path, path], [0.0, 0.12], 30.0, Color.PURPLE)
		fx.earth(a, false)
		fx.earth(b, true)
		fx.vanish(a, 1)
		fx.meteor(a, 6.0, 1.5)
		check(fx._lights <= 4 * quality, "light limit")
		# Point-blank casts and vertical segments are valid near terrain.
		fx.cast("hook", a, a + Vector3.UP)
		fx.cast("frost", b, b)
		fx.fireball(a, a, 4.0)
		await get_tree().create_timer(3.3).timeout
		check(fx.get_child_count() == 0, "all effects expired")
		check(fx._lights == 0, "all lights released")
	# Delayed casts must also be safe to cancel on a scene change.
	fx.meteor(b, 6.0, 1.5)
	fx.missiles([path], [0.12], 30.0, Color.PURPLE)
	fx.queue_free()
	await get_tree().create_timer(0.6).timeout
	print("Spell effects: %d failures" % failures)
	get_tree().quit(int(failures > 0))
