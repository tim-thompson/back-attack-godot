class_name Powerup extends Area2D

@onready var spawn_sound: AudioStreamPlayer2D = $SpawnSound
@onready var pickup_sound: AudioStreamPlayer2D = $PickupSound

func _ready() -> void:
	add_to_group("powerups")
	# Play spawn sound
	if spawn_sound:
		spawn_sound.play()
	
	# Simple floating animation
	if has_node("Icon"): # Check if Icon exists to avoid errors if node named differently
		var tween = create_tween().set_loops()
		tween.tween_property($Icon, "position:y", -10.0, 1.0).set_trans(Tween.TRANS_SINE)
		tween.tween_property($Icon, "position:y", 0.0, 1.0).set_trans(Tween.TRANS_SINE)
	# If your sprite is named "Sprite2D", change $Icon to $Sprite2D above

func _on_area_entered(area: Area2D) -> void:
	# Only Server handles pickups to prevent race conditions/cheating
	if not multiplayer.is_server(): return

	# Detect Player Hitbox
	var player = area.get_parent()
	
	# FIX: Check for 'player_id' variable instead of a missing function
	if "player_id" in player:
		print("Player Detected! Applying Effect...")
		
		# Hide visual elements immediately
		if has_node("Icon"):
			$Icon.visible = false
		if has_node("Shadow"):
			$Shadow.visible = false
		
		# Disable collision so we don't trigger multiple times
		$CollisionShape2D.set_deferred("disabled", true)
		
		# Apply effect immediately
		apply_effect(player)
		
		# HIDE VISUALS FOR EVERYONE ELSE TOO
		rpc("hide_powerup")
		
		# Wait for the sound to finish playing (on Server)
		# Note: Clients play their own sound via hide_powerup
		if pickup_sound:
			await pickup_sound.finished
		
		if is_inside_tree():
			queue_free() # Despawn after sound finishes

@rpc("call_local", "reliable")
func hide_powerup() -> void:
	if pickup_sound:
		pickup_sound.play()

	if has_node("Icon"): $Icon.visible = false
	if has_node("Shadow"): $Shadow.visible = false
	if has_node("CollisionShape2D"): $CollisionShape2D.set_deferred("disabled", true)

# VIRTUAL FUNCTION: Overwrite this in specific scripts!
func apply_effect(_player: Node2D) -> void:
	print("Base powerup collected - no effect defined.")
