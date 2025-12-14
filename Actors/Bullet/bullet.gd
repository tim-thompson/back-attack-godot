extends Area2D

@export var speed: float = 450.0

var direction: Vector2 = Vector2.ZERO
var shooter_id: int = -1

func _ready() -> void:
	_setup_networking()

func _setup_networking() -> void:
	var synchronizer = MultiplayerSynchronizer.new()
	var config = SceneReplicationConfig.new()
	config.add_property(".:position")
	config.add_property(".:direction")
	synchronizer.replication_config = config
	add_child(synchronizer)

func _physics_process(delta: float) -> void:
	position += direction * speed * delta

func _on_area_entered(area: Area2D) -> void:
	if not multiplayer.is_server():
		return
	
	# Bullet-to-bullet collision
	if "shooter_id" in area:
		area.queue_free()
		queue_free()
		return
	
	# Bullet-to-player collision
	var player = area.get_parent()
	if player.has_method("handle_hit") and player.player_id != shooter_id:
		var destroyed = player.handle_hit(direction)
		if destroyed:
			queue_free()

func _on_timer_timeout() -> void:
	if multiplayer.is_server():
		queue_free()
