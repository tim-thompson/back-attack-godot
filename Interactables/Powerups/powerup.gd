class_name Powerup extends Area2D

@onready var spawn_sound: AudioStreamPlayer2D = $SpawnSound
@onready var pickup_sound: AudioStreamPlayer2D = $PickupSound

const FLOAT_ANIMATION_OFFSET: float = -10.0
const FLOAT_ANIMATION_DURATION: float = 1.0

func _ready() -> void:
	add_to_group("powerups")
	
	if spawn_sound:
		spawn_sound.play()
	
	_setup_floating_animation()

func _setup_floating_animation() -> void:
	if not has_node("Icon"):
		return
	
	var tween = create_tween().set_loops()
	tween.tween_property($Icon, "position:y", FLOAT_ANIMATION_OFFSET, FLOAT_ANIMATION_DURATION)\
		.set_trans(Tween.TRANS_SINE)
	tween.tween_property($Icon, "position:y", 0.0, FLOAT_ANIMATION_DURATION)\
		.set_trans(Tween.TRANS_SINE)

func _on_area_entered(area: Area2D) -> void:
	if not multiplayer.is_server():
		return

	var player = area.get_parent()
	if "player_id" not in player:
		return
	
	print("Player Detected! Applying Effect...")
	
	_hide_visuals()
	apply_effect(player)
	rpc("hide_powerup")
	
	if pickup_sound:
		await pickup_sound.finished
	
	if is_inside_tree():
		queue_free()

func _hide_visuals() -> void:
	if has_node("Icon"):
		$Icon.visible = false
	if has_node("Shadow"):
		$Shadow.visible = false
	if has_node("CollisionShape2D"):
		$CollisionShape2D.set_deferred("disabled", true)

@rpc("call_local", "reliable")
func hide_powerup() -> void:
	if pickup_sound:
		pickup_sound.play()
	_hide_visuals()

## Virtual function: Override this in derived powerup classes
func apply_effect(_player: Node2D) -> void:
	print("Base powerup collected - no effect defined.")
