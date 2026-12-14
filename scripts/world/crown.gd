class_name Crown
extends Node3D
## Visual for one team's crown. Follows its CrownState: on the pedestal, on the ground,
## or floating above whoever is carrying it.

var team := 0
var state: CrownState
var world: World


func _ready() -> void:
	if Net.is_dedicated():
		return
	add_child(Models.heraldry("crown", team))
	var light := OmniLight3D.new()
	light.light_color = Color("ffcf80")
	light.omni_range = 6.0
	light.light_energy = 0.55
	light.position.y = 0.5
	add_child(light)


func _process(delta: float) -> void:
	rotation.y += delta * 1.5
	if state == null:
		return
	if state.state == CrownRules.State.CARRIED and world:
		var carrier := world.get_player(state.carrier)
		if carrier:
			global_position = carrier.global_position + Vector3(0, 2.6, 0)
			return
	var lift := 0.5 if state.state == CrownRules.State.HOME else 0.4
	global_position = state.position + Vector3(0, lift + sin(Time.get_ticks_msec() / 400.0) * 0.08, 0)
