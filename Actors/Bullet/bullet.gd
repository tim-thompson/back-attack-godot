extends Area2D

@export var speed: float = 450.0 
var direction: Vector2 = Vector2.ZERO
var shooter_id: int = -1 

func _ready() -> void:
	if multiplayer.is_server():
		# Add Synchronizer only on server? No, must exist on both.
		pass
	_setup_networking()

func _setup_networking() -> void:
	var synchronizer = MultiplayerSynchronizer.new()
	var config = SceneReplicationConfig.new()
	config.add_property(".:position")
	config.add_property(".:direction")
	synchronizer.replication_config = config
	add_child(synchronizer)

func _physics_process(delta: float) -> void:
	# Fly forward
	position += direction * speed * delta

# SIGNAL 1: Connect this via the Editor (Node Tab -> area_entered)
func _on_area_entered(area: Area2D) -> void:
	# Only Server handles collisions and destruction
	if not multiplayer.is_server(): return

	# CASE 1: Hit another Bullet
	# We check if the other area has a 'shooter_id' variable (identifying it as a bullet)
	if "shooter_id" in area:
		# OPTIONAL: Add a "clash" particle effect here
		area.queue_free() # Destroy the other bullet
		queue_free()      # Destroy myself
		return

	# CASE 2: Hit a Player
	var player = area.get_parent()
	if player.has_method("handle_hit") and player.player_id != shooter_id:
		var destroyed = player.handle_hit(direction)
		if destroyed:
			queue_free()

# SIGNAL 2: Connect this via the Editor (Timer -> timeout)
func _on_timer_timeout() -> void:
	if multiplayer.is_server():
		queue_free() # Delete bullet after 2 seconds so it doesn't fly forever
