extends Powerup

@export var speed_multiplier: float = 1.5 # 50% faster
@export var duration: float = 12.5

func apply_effect(player: Node2D) -> void:
	# We call a specialized function we will add to the player
	# Passing 'self' allows the player to read our duration and multiplier
	player.add_speed_effect(speed_multiplier, duration)
