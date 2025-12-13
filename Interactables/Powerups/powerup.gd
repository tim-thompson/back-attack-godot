class_name Powerup extends Area2D

@onready var spawn_sound: AudioStreamPlayer2D = $SpawnSound
@onready var pickup_sound: AudioStreamPlayer2D = $PickupSound

func _ready() -> void:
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
		
		# Play pickup sound and wait for it to finish before destroying
		if pickup_sound:
			print("Playing pickup sound...")
			pickup_sound.play()
			# Wait for the sound to finish playing
			await pickup_sound.finished
		
		queue_free() # Despawn after sound finishes

# VIRTUAL FUNCTION: Overwrite this in specific scripts!
func apply_effect(player: Node2D) -> void:
	print("Base powerup collected - no effect defined.")
