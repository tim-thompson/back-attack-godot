extends CharacterBody2D

signal player_eliminated(id: int)

## Constants
const BOUNCE_COOLDOWN: float = 0.5
const RECOIL_COOLDOWN: float = 1.0
const RECOIL_SPEED_MULTIPLIER: float = 0.85
const RECOIL_RECOVERY_TIME: float = 0.5
const RECOIL_KICK_DISTANCE: float = 4.0
const RECOIL_KICK_TIME: float = 0.05
const RECOIL_RETURN_TIME: float = 0.2
const HITSTOP_DURATION: float = 0.015
const SHAKE_ITERATIONS: int = 3
const SHAKE_OFFSET_RANGE: float = 6.0
const SPRITE_ROTATION_TIME: float = 0.15
const IDENTITY_LABEL_FADE_TIME: float = 1.0
const SPEED_BOOST_START_TIME: float = 0.8
const LOOP_BREAK_COOLDOWN: float = 2.0
const POSITION_HISTORY_SIZE: int = 10
const LOOP_DETECTION_THRESHOLD: int = 3
const AI_SIGHT_RANGE_MULTIPLIER: float = 25.0
const AI_THREAT_RANGE_MULTIPLIER: float = 10.0
const AI_POWERUP_RANGE_MULTIPLIER: float = 10.0
const AI_ANGLE_TOLERANCE_CLOSE: float = 15.0
const AI_ANGLE_TOLERANCE_FAR: float = 25.0
const AI_DOT_THRESHOLD_CLOSE: float = 0.5
const AI_DOT_THRESHOLD_FAR: float = 0.3
const AI_DOT_THRESHOLD_DIRECTION: float = 0.7
const COLLISION_OVERLAP_THRESHOLD: float = 100.0

## Exports
@export_group("Movement")
@export var speed: float = 100.0
@export var input_buffer_time: float = 0.75
@export var tile_map: TileMapLayer

@export_group("Combat")
@export var bullet_scene: PackedScene
@export var explosion_vfx: PackedScene
@export var shield_hit_vfx: PackedScene

@export_group("Player Info")
@export var player_id: int = 1
@export var device_id: int = -1  # Device ID for human players (-1 for AI/unassigned)
@export var current_direction: Vector2 = Vector2.UP
@export var player_name: String = ""

## Node References
@onready var hitbox: Area2D = $Hitbox
@onready var sprite: Sprite2D = $Sprite2D
@onready var shoot_sound: AudioStreamPlayer2D = $ShootSound
@onready var destruction_sound: AudioStreamPlayer2D = $DestructionSound

## Movement State
var next_direction: Vector2 = Vector2.ZERO
var is_moving: bool = false
var target_position: Vector2
var last_input_timestamp: int = 0

## Combat State
var shoot_cooldown: float = 0.0
var recoil_modifier: float = 1.0
var powerup_modifier: float = 1.0

## Collision State
var bounce_cooldown: float = 0.0
var is_resolving_collision: bool = false

## AI State
var is_ai: bool = false
var recent_positions: Array = []
var loop_break_cooldown: float = 0.0

## Game State
var input_locked: bool = true
var is_eliminated: bool = false

## Visual Effects
var impact_tween: Tween
var recoil_tween: Tween
var effect_tween: Tween
var identity_label: Label
var name_label: Label

## Powerups
var speed_boost_timer: Timer

## Networked Properties
var sync_position: Vector2 = Vector2.ZERO
var sync_direction: Vector2 = Vector2.ZERO

func _ready() -> void:
	print("Player _ready: ID=%s, Dir=%s, Authority=%s" % [player_id, current_direction, get_multiplayer_authority()])
	
	if not tile_map:
		printerr("Player %s has no tile_map assigned!" % name)
		return
	
	_setup_networking()
	_setup_timer()
	_preload_audio()
	
	snap_to_tile_center()
	target_position = position
	if is_moving:
		target_position = position + (current_direction * tile_map.tile_set.tile_size.x)
	
	recoil_modifier = 0.0
	process_mode = Node.PROCESS_MODE_PAUSABLE
	
	if sprite:
		sprite.rotation = current_direction.angle()
	
	call_deferred("_setup_visuals_deferred")

func _setup_timer() -> void:
	speed_boost_timer = Timer.new()
	speed_boost_timer.one_shot = true
	speed_boost_timer.timeout.connect(_on_speed_boost_ended)
	add_child(speed_boost_timer)

func _preload_audio() -> void:
	if destruction_sound and destruction_sound.stream:
		destruction_sound.play()
		call_deferred("_stop_destruction_sound_preload")

func _setup_visuals_deferred() -> void:
	_setup_identity_label()
	_setup_name_label()
	_apply_player_tint()
	
	sync_position = position
	sync_direction = current_direction

func _setup_networking() -> void:
	var synchronizer = MultiplayerSynchronizer.new()
	synchronizer.replication_interval = 0.05  # 20 times per second
	synchronizer.delta_interval = 0.05
	
	var config = SceneReplicationConfig.new()
	config.add_property(".:sync_position")
	config.add_property(".:sync_direction")
	config.add_property(".:is_moving")
	config.add_property(".:input_locked")
	
	synchronizer.replication_config = config
	synchronizer.set_multiplayer_authority(get_multiplayer_authority())
	add_child(synchronizer)
	
	sync_position = position
	sync_direction = current_direction

func _setup_identity_label() -> void:
	# Only show for the local player (authority) and not AI
	if is_multiplayer_authority() and not is_ai:
		identity_label = Label.new()
		identity_label.text = "YOU"
		identity_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		identity_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		
		# Create label settings for visibility
		var settings = LabelSettings.new()
		settings.font_color = Color(1, 1, 0) # Yellow
		settings.outline_size = 4
		settings.outline_color = Color(0, 0, 0) # Black Outline
		settings.font_size = 20
		identity_label.label_settings = settings
		
		# Position above player (approximate center offset)
		identity_label.position = Vector2(-20, -55)
		identity_label.z_index = 100 # Ensure it's on top
		
		add_child(identity_label)

func _setup_name_label() -> void:
	var display_name = player_name
	if display_name == "" and is_ai:
		display_name = "AI Player"
	
	if not is_multiplayer_authority() and display_name != "":
		name_label = Label.new()
		name_label.text = display_name
		name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		name_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		
		# Create label settings for visibility
		var settings = LabelSettings.new()
		settings.font_color = Color.WHITE
		settings.outline_size = 4
		settings.outline_color = Color(0, 0, 0) # Black Outline
		settings.font_size = 16
		name_label.label_settings = settings
		
		var text_width = display_name.length() * 8.0  # Approximate width
		name_label.position = Vector2(-text_width / 2.0, -55.0)
		name_label.z_index = 99
		
		add_child(name_label)

func _get_player_color() -> Color:
	match player_id:
		1: return Color(0.2, 0.6, 1.0)  # Blue
		2: return Color(1.0, 0.2, 0.2)   # Red
		3: return Color(0.2, 1.0, 0.2)   # Green
		4: return Color(1.0, 1.0, 0.2)   # Yellow
		_: return Color(randf(), randf(), randf())

func _apply_player_tint() -> void:
	if not sprite or is_eliminated:
		return
	
	sprite.modulate = _get_player_color()

func _physics_process(delta: float) -> void:
	if loop_break_cooldown > 0:
		loop_break_cooldown -= delta
	
	# AI and input handling (authority only)
	if is_multiplayer_authority():
		if is_ai:
			ai_handle_movement(delta)
		else:
			handle_input()
	
	# Collision checks (authority for prediction, server for arbitration)
	if is_multiplayer_authority() or multiplayer.is_server():
		if bounce_cooldown > 0:
			bounce_cooldown -= delta
		else:
			check_player_collisions()
	
	if shoot_cooldown > 0:
		shoot_cooldown -= delta
	
	# Movement simulation
	if is_multiplayer_authority():
		if is_moving:
			move_along_rail(delta)
		else:
			try_to_resume_movement()
		
		sync_position = position
		sync_direction = current_direction
	else:
		_handle_network_interpolation(delta)

func _handle_network_interpolation(delta: float) -> void:
	position = position.lerp(sync_position, 15.0 * delta)
	
	if current_direction != sync_direction:
		current_direction = sync_direction
		update_sprite_rotation()
	
	# Teleport fix if too far out of sync
	if position.distance_to(sync_position) > tile_map.tile_set.tile_size.x * 2:
		position = sync_position

# --- INPUT & COMBAT ---

# --- STATE FUNCTIONS ---
func start_round() -> void:
	is_moving = true
	
	if identity_label:
		var fade_tween = create_tween()
		fade_tween.tween_property(identity_label, "modulate:a", 0.0, IDENTITY_LABEL_FADE_TIME)\
			.set_ease(Tween.EASE_OUT)
		fade_tween.tween_callback(identity_label.queue_free)
		identity_label = null
	
	if name_label:
		var fade_tween = create_tween()
		fade_tween.tween_property(name_label, "modulate:a", 0.0, IDENTITY_LABEL_FADE_TIME)\
			.set_ease(Tween.EASE_OUT)
		fade_tween.tween_callback(name_label.queue_free)
		name_label = null
	
	var tween = create_tween()
	tween.tween_property(self, "recoil_modifier", 1.0, SPEED_BOOST_START_TIME)\
		.set_trans(Tween.TRANS_QUAD)\
		.set_ease(Tween.EASE_OUT)

func handle_input() -> void:
	if is_ai or input_locked:
		return
	
	var prefix = "p" + str(player_id) + "_"
	
	# Online: use p1_ controls (one player per client)
	if multiplayer.has_multiplayer_peer() and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		prefix = "p1_"
	
	# Movement input
	var input = Vector2.ZERO
	if bounce_cooldown <= 0.2:
		if Input.is_action_pressed(prefix + "right"):
			input = Vector2.RIGHT
		elif Input.is_action_pressed(prefix + "left"):
			input = Vector2.LEFT
		elif Input.is_action_pressed(prefix + "down"):
			input = Vector2.DOWN
		elif Input.is_action_pressed(prefix + "up"):
			input = Vector2.UP
	
	if input != Vector2.ZERO and input != -current_direction:
		next_direction = input
		last_input_timestamp = Time.get_ticks_msec()
	
	# Shooting input
	if Input.is_action_just_pressed(prefix + "shoot"):
		rpc_id(1, "fire_bullet_server")

@rpc("any_peer", "call_local", "reliable")
func fire_bullet_server() -> void:
	# Only the server spawns the bullet
	if multiplayer.is_server():
		fire_bullet()

func fire_bullet() -> void:
	if shoot_cooldown > 0 or not bullet_scene:
		return
	
	shoot_cooldown = RECOIL_COOLDOWN
	
	if multiplayer.is_server():
		var game_manager = _get_game_manager()
		if game_manager and game_manager.object_spawner:
			var spawn_pos = position + (current_direction * 40)
			game_manager.object_spawner.spawn({
				"scene_path": bullet_scene.resource_path,
				"position": spawn_pos,
				"direction": current_direction,
				"shooter_id": player_id
			})
	
	rpc("apply_recoil")

@rpc("any_peer", "call_local", "reliable")
func apply_recoil() -> void:
	if shoot_sound:
		shoot_sound.pitch_scale = randf_range(0.9, 1.1)
		shoot_sound.play()
	
	if recoil_tween and recoil_tween.is_running():
		recoil_tween.kill()
	
	recoil_modifier = RECOIL_SPEED_MULTIPLIER
	
	recoil_tween = create_tween()
	recoil_tween.tween_property(self, "recoil_modifier", 1.0, RECOIL_RECOVERY_TIME)\
		.set_trans(Tween.TRANS_SINE)\
		.set_ease(Tween.EASE_IN_OUT)
	
	if sprite:
		var kick_vector = -current_direction * RECOIL_KICK_DISTANCE
		recoil_tween.parallel().tween_property(sprite, "position", kick_vector, RECOIL_KICK_TIME)\
			.set_trans(Tween.TRANS_QUART)\
			.set_ease(Tween.EASE_OUT)
		recoil_tween.tween_property(sprite, "position", Vector2.ZERO, RECOIL_RETURN_TIME)\
			.set_trans(Tween.TRANS_SINE)\
			.set_ease(Tween.EASE_OUT)

# --- DAMAGE LOGIC ---

func handle_hit(bullet_direction: Vector2) -> bool:
	var dot = current_direction.dot(bullet_direction)
	
	if dot > 0.5:
		# Hit in back - elimination
		rpc("eliminate_player")
		return true
	else:
		# Hit in front/side - deflect
		trigger_impact_vfx(false)
		spawn_vfx(shield_hit_vfx, position, bullet_direction.angle() + 180)
		rpc("trigger_impact_vfx_client")
		return true 

@rpc("any_peer", "call_local", "reliable")
func trigger_impact_vfx_client() -> void:
	trigger_impact_vfx(false) 

@rpc("any_peer", "call_local", "reliable")
func eliminate_player() -> void:
	if not is_inside_tree() or is_queued_for_deletion() or is_eliminated:
		return

	is_eliminated = true
	
	speed_boost_timer.stop()
	if effect_tween:
		effect_tween.kill()
	
	print("Player ", player_id, " Eliminated!")
	player_eliminated.emit(player_id)
	
	if destruction_sound:
		destruction_sound.play()
	
	trigger_impact_vfx(true)
	spawn_vfx(explosion_vfx, position)
	is_moving = false
	
	set_physics_process(false)
	input_locked = true
	
	if hitbox:
		hitbox.queue_free()
	
	if sprite:
		var dead_col = _get_player_color()
		dead_col.a = 0.3
		sprite.modulate = dead_col

# --- MOVEMENT ---

func move_along_rail(delta: float) -> void:
	var final_speed = speed * recoil_modifier * powerup_modifier
	var move_step = final_speed * delta
	
	position = position.move_toward(target_position, move_step)
	
	if position.is_equal_approx(target_position):
		position = target_position
		snap_to_tile_center()
		
		# Buffered turn
		if is_input_fresh() and next_direction != Vector2.ZERO and can_move_in_direction(next_direction):
			start_moving_in_direction(next_direction)
		# Continue straight
		elif can_move_in_direction(current_direction):
			pass
		# Auto-corner or stop
		else:
			var forced_dir = get_forced_turn_direction()
			if forced_dir != Vector2.ZERO:
				start_moving_in_direction(forced_dir)
			else:
				is_moving = false
				return
		
		target_position = position + (current_direction * tile_map.tile_set.tile_size.x)

func try_to_resume_movement() -> void:
	if is_input_fresh() and next_direction != Vector2.ZERO and can_move_in_direction(next_direction):
		start_moving_in_direction(next_direction)
	else:
		var forced_dir = get_forced_turn_direction()
		if forced_dir != Vector2.ZERO:
			start_moving_in_direction(forced_dir)

func snap_to_tile_center() -> void:
	var grid_coords = tile_map.local_to_map(position)
	position = tile_map.map_to_local(grid_coords)

func is_input_fresh() -> bool:
	var current_time = Time.get_ticks_msec()
	var time_diff = (current_time - last_input_timestamp) / 1000.0 
	return time_diff <= input_buffer_time

func start_moving_in_direction(dir: Vector2) -> void:
	snap_to_tile_center()
	
	current_direction = dir
	update_sprite_rotation()
	target_position = position + (current_direction * tile_map.tile_set.tile_size.x)
	is_moving = true
	next_direction = Vector2.ZERO 

func get_forced_turn_direction() -> Vector2:
	var valid_turns = []
	var directions = [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]
	for dir in directions:
		if dir == current_direction or dir == -current_direction: continue
		if can_move_in_direction(dir): valid_turns.append(dir)
	if valid_turns.size() == 1: return valid_turns[0]
	return Vector2.ZERO

func can_move_in_direction(dir: Vector2) -> bool:
	var current_tile_coords = tile_map.local_to_map(position)
	var next_tile_coords = current_tile_coords + Vector2i(dir)
	var tile_data = tile_map.get_cell_tile_data(next_tile_coords)
	return tile_data != null

# --- COLLISION ---

func check_player_collisions() -> void:
	if not is_moving or is_resolving_collision or bounce_cooldown > 0:
		return
	
	var areas = hitbox.get_overlapping_areas()
	for area in areas:
		var other_player = area.get_parent()
		if other_player == self or not other_player.has_method("apply_bounce"):
			continue
		if other_player.is_resolving_collision or other_player.bounce_cooldown > 0:
			continue
		
		# Safety check for overlapping players
		var dist_sq = position.distance_squared_to(other_player.position)
		if dist_sq < COLLISION_OVERLAP_THRESHOLD:
			_set_collision_resolving(self, other_player)
			resolve_both_moving_collision(self, other_player)
			_clear_collision_resolving(self, other_player)
			return
		
		var dot = current_direction.dot(other_player.current_direction)
		
		if other_player.is_moving:
			if dot > 0.5:
				# Same direction
				if self.get_instance_id() < other_player.get_instance_id():
					_set_collision_resolving(self, other_player)
					resolve_same_direction_collision(self, other_player)
					_clear_collision_resolving(self, other_player)
					return
			elif dot < -0.9 or abs(dot) < 0.1:
				# Opposite or perpendicular
				if self.get_instance_id() < other_player.get_instance_id():
					_set_collision_resolving(self, other_player)
					resolve_both_moving_collision(self, other_player)
					_clear_collision_resolving(self, other_player)
					return
		else:
			if dot < -0.5:
				_set_collision_resolving(self, other_player)
				resolve_bump_collision(self, other_player)
				_clear_collision_resolving(self, other_player)
				return
			elif abs(dot) < 0.1:
				_set_collision_resolving(self, other_player)
				resolve_side_collision(self, other_player)
				_clear_collision_resolving(self, other_player)
				return

func _set_collision_resolving(p1, p2) -> void:
	p1.is_resolving_collision = true
	p2.is_resolving_collision = true

func _clear_collision_resolving(p1, p2) -> void:
	p1.is_resolving_collision = false
	p2.is_resolving_collision = false

func resolve_both_moving_collision(p1, p2) -> void:
	p1.bounce_cooldown = BOUNCE_COOLDOWN
	p2.bounce_cooldown = BOUNCE_COOLDOWN
	
	var game_manager = p1._get_game_manager()
	if game_manager and game_manager.has_method("play_rebound_sound"):
		game_manager.play_rebound_sound((p1.position + p2.position) / 2.0)
	
	p1.trigger_impact_vfx(false)
	p2.trigger_impact_vfx(false)
	
	var p1_bounce_dir = -p1.current_direction
	var p2_bounce_dir = -p2.current_direction
	
	if p1.is_multiplayer_authority():
		p1.apply_bounce(p1_bounce_dir)
	elif multiplayer.is_server():
		p1.rpc("apply_bounce", p1_bounce_dir)
	
	if p2.is_multiplayer_authority():
		p2.apply_bounce(p2_bounce_dir)
	elif multiplayer.is_server():
		p2.rpc("apply_bounce", p2_bounce_dir)

func resolve_bump_collision(mover, stopper) -> void:
	mover.bounce_cooldown = BOUNCE_COOLDOWN
	stopper.bounce_cooldown = BOUNCE_COOLDOWN
	
	var game_manager = mover._get_game_manager()
	if game_manager and game_manager.has_method("play_rebound_sound"):
		game_manager.play_rebound_sound((mover.position + stopper.position) / 2.0)
	
	mover.trigger_impact_vfx(false)
	stopper.trigger_impact_vfx(false)
	
	var mover_bounce_dir = -mover.current_direction
	if mover.is_multiplayer_authority():
		mover.apply_bounce(mover_bounce_dir)
	elif multiplayer.is_server():
		mover.rpc("apply_bounce", mover_bounce_dir)
	
	var stopper_reverse_dir = -stopper.current_direction
	if stopper.can_move_in_direction(stopper_reverse_dir):
		if stopper.is_multiplayer_authority():
			stopper.apply_bounce(stopper_reverse_dir)
		elif multiplayer.is_server():
			stopper.rpc("apply_bounce", stopper_reverse_dir)

func resolve_side_collision(mover, stopper) -> void:
	mover.bounce_cooldown = BOUNCE_COOLDOWN
	stopper.bounce_cooldown = BOUNCE_COOLDOWN
	
	var game_manager = mover._get_game_manager()
	if game_manager and game_manager.has_method("play_rebound_sound"):
		game_manager.play_rebound_sound((mover.position + stopper.position) / 2.0)
	
	mover.trigger_impact_vfx(false)
	stopper.trigger_impact_vfx(false)
	
	var mover_bounce_dir = -mover.current_direction
	if mover.is_multiplayer_authority():
		mover.apply_bounce(mover_bounce_dir)
	elif multiplayer.is_server():
		mover.rpc("apply_bounce", mover_bounce_dir)
	
	var push_direction = mover.current_direction
	if stopper.can_move_in_direction(push_direction):
		if multiplayer.is_server():
			stopper.rpc("apply_push", push_direction)

func resolve_same_direction_collision(p1, p2) -> void:
	var dir = p1.current_direction
	var to_p2 = (p2.position - p1.position).normalized()
	var behind_dot = dir.dot(to_p2)
	
	var player_behind = p1
	var player_front = p2
	
	if behind_dot < 0:
		player_behind = p2
		player_front = p1
	
	player_behind.bounce_cooldown = 0.3
	player_front.bounce_cooldown = 0.3
	
	if multiplayer.is_server():
		player_front.rpc("eliminate_player")

@rpc("any_peer", "call_local", "reliable")
func apply_bounce(bounce_dir: Vector2) -> void:
	if bounce_cooldown > 0 and current_direction == bounce_dir:
		return
	
	if bounce_cooldown <= 0.1:
		bounce_cooldown = BOUNCE_COOLDOWN
	
	current_direction = bounce_dir
	update_sprite_rotation()
	var tile_size = tile_map.tile_set.tile_size.x
	if is_moving:
		target_position = target_position + (current_direction * tile_size)
	else:
		target_position = position + (current_direction * tile_size)
	next_direction = Vector2.ZERO
	is_moving = true

@rpc("any_peer", "call_local", "reliable")
func apply_push(new_direction: Vector2) -> void:
	if bounce_cooldown > 0 and current_direction == new_direction:
		return
	
	if bounce_cooldown <= 0:
		bounce_cooldown = BOUNCE_COOLDOWN
	
	current_direction = new_direction
	update_sprite_rotation()
	var tile_size = tile_map.tile_set.tile_size.x
	target_position = position + (current_direction * tile_size)
	next_direction = Vector2.ZERO
	is_moving = true

func get_effective_speed() -> float:
	# Returns the current effective speed of the player
	return speed * recoil_modifier * powerup_modifier

# --- VFX ---

func update_sprite_rotation() -> void:
	if not sprite:
		return
	
	var target_angle = current_direction.angle()
	var current_rot = sprite.rotation
	var diff = wrapf(target_angle - current_rot, -PI, PI)
	var final_rot = current_rot + diff
	var tween = create_tween()
	tween.tween_property(sprite, "rotation", final_rot, SPRITE_ROTATION_TIME)\
		.set_trans(Tween.TRANS_CUBIC)\
		.set_ease(Tween.EASE_OUT)

func trigger_impact_vfx(manage_hitstop: bool) -> void:
	if manage_hitstop:
		call_deferred("_apply_hitstop")
	
	if not sprite:
		return
	
	if impact_tween and impact_tween.is_running():
		impact_tween.kill()
	
	impact_tween = create_tween()
	for i in range(SHAKE_ITERATIONS):
		var offset = Vector2(
			randf_range(-SHAKE_OFFSET_RANGE, SHAKE_OFFSET_RANGE),
			randf_range(-SHAKE_OFFSET_RANGE, SHAKE_OFFSET_RANGE)
		)
		impact_tween.tween_property(sprite, "position", offset, 0.03).set_trans(Tween.TRANS_ELASTIC)
	impact_tween.tween_property(sprite, "position", Vector2.ZERO, 0.03)

func _apply_hitstop() -> void:
	if not get_tree().paused and is_inside_tree():
		get_tree().paused = true
		var timer = get_tree().create_timer(HITSTOP_DURATION, true, false, true)
		timer.timeout.connect(func():
			if is_inside_tree() and get_tree():
				get_tree().paused = false
		)
	
func spawn_vfx(scene: PackedScene, pos: Vector2, rot: float = 0.0) -> void:
	if multiplayer.is_server():
		rpc("spawn_vfx_client", scene.resource_path, pos, rot)
	
@rpc("any_peer", "call_local", "reliable")
func spawn_vfx_client(scene_path: String, pos: Vector2, rot: float) -> void:
	var scene = load(scene_path)
	if not scene: return
	var vfx = scene.instantiate()
	vfx.position = pos
	vfx.rotation = rot
	get_parent().add_child(vfx)

@rpc("call_local", "any_peer", "reliable")
func add_speed_effect(multiplier: float, time: float) -> void:
	powerup_modifier = multiplier
	speed_boost_timer.start(time)
	
	# VISUALS: Flash the player's color
	if effect_tween and effect_tween.is_running(): effect_tween.kill()
	effect_tween = create_tween().set_loops()
	
	var base_col = _get_player_color()
	# Flash between base color and bright white/gold
	effect_tween.tween_property(sprite, "modulate", Color(1, 1, 0.8), 0.1) # Bright Gold-ish White
	effect_tween.tween_property(sprite, "modulate", base_col, 0.1)
	
	print("Speed Boost Activated!")

func _on_speed_boost_ended() -> void:
	powerup_modifier = 1.0
	
	if effect_tween and effect_tween.is_running(): effect_tween.kill()
	_apply_player_tint() # Reset to original tint
	
	print("Speed Boost Ended.")

func _stop_destruction_sound_preload() -> void:
	if destruction_sound:
		destruction_sound.stop()

func _play_destruction_sound() -> void:
	if destruction_sound:
		destruction_sound.play()

func _get_game_manager() -> Node:
	# Get the game manager (World node)
	# Handle case where player is child of MultiplayerSpawner or directly under World
	var parent = get_parent()
	if parent is MultiplayerSpawner:
		return parent.get_parent()
	return parent

func ai_handle_movement(_delta: float) -> void:
	if input_locked: return
	
	var is_at_risk = _is_at_risk()
	var can_turn = not is_moving or position.is_equal_approx(target_position) or position.distance_to(target_position) < 1.0

	if can_turn and is_moving:
		_update_position_history()
		if _detect_loop():
			loop_break_cooldown = LOOP_BREAK_COOLDOWN
			recent_positions.clear()

	# PRIORITY 0: Break Loops
	if loop_break_cooldown > 0 and can_turn:
		var all_directions = [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]
		var valid_turns = []
		for dir in all_directions:
			if dir != -current_direction and can_move_in_direction(dir):
				valid_turns.append(dir)
		
		if valid_turns.size() > 0:
			# Pick a random valid turn to break the pattern
			start_moving_in_direction(valid_turns.pick_random())
			return

	# PRIORITY 1: If in danger, get out of the way ASAP
	if is_at_risk:
		if can_turn:
			var best_escape_dir = _find_best_escape_direction()
			if best_escape_dir != Vector2.ZERO and best_escape_dir != -current_direction:
				start_moving_in_direction(best_escape_dir)
				return
		# If can't turn yet but in danger, ensure we keep moving forward
		elif not is_moving and can_move_in_direction(current_direction):
			start_moving_in_direction(current_direction)
			return
	
	# PRIORITY 2: If not in danger and at a junction, choose best direction based on pursuit and powerups
	if not is_at_risk and can_turn:
		var best_dir = _calculate_weighted_direction()
		if best_dir != Vector2.ZERO and best_dir != -current_direction:
			start_moving_in_direction(best_dir)
			return

	# Fallback: If current direction is blocked or leads to a dead end, pick a new direction
	if can_turn:
		if not can_move_in_direction(current_direction) or get_forced_turn_direction() == Vector2.ZERO:
			var all_directions = [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]
			var valid_turns = []
			for dir in all_directions:
				if dir != -current_direction and can_move_in_direction(dir):
					valid_turns.append(dir)
			
			if valid_turns.size() > 0:
				start_moving_in_direction(valid_turns.pick_random())
			elif can_move_in_direction(current_direction):
				start_moving_in_direction(current_direction)
		elif not is_moving and can_move_in_direction(current_direction):
			start_moving_in_direction(current_direction)
	
	# AI Shooting (intelligent)
	if _has_line_of_sight_to_player_back():
		fire_bullet()

func _find_best_escape_direction() -> Vector2:
	var all_directions = [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]
	var valid_directions = []
	
	# Get all valid directions (excluding going backwards)
	for dir in all_directions:
		if dir != -current_direction and can_move_in_direction(dir):
			valid_directions.append(dir)
	
	if valid_directions.is_empty():
		return Vector2.ZERO
	
	# Score each direction: prefer directions that don't put us in danger from other players
	var best_dir = valid_directions[0]
	var best_score = -1.0
	
	for dir in valid_directions:
		var score = 1.0
		# Check if this direction would put us at risk from other players
		var test_position = position + (dir * tile_map.tile_set.tile_size.x)
		if _would_be_at_risk_at_position(test_position, dir):
			score = 0.0 # This direction is dangerous
		
		if score > best_score:
			best_score = score
			best_dir = dir
	
	return best_dir

func _would_be_at_risk_at_position(test_pos: Vector2, test_dir: Vector2) -> bool:
	var players = get_tree().get_nodes_in_group("players")
	var space_state = get_world_2d().direct_space_state
	var max_threat_distance = tile_map.tile_set.tile_size.x * AI_THREAT_RANGE_MULTIPLIER
	
	for p in players:
		if p == self or not is_instance_valid(p) or not p.is_inside_tree() or not p.is_moving:
			continue
		
		var to_test_pos = test_pos - p.position
		if to_test_pos.length() > max_threat_distance:
			continue
		
		var angle_from_enemy = p.current_direction.angle_to(to_test_pos.normalized())
		if abs(angle_from_enemy) > deg_to_rad(AI_ANGLE_TOLERANCE_CLOSE):
			continue
		
		var dot_product = p.current_direction.dot(test_dir)
		if dot_product < AI_DOT_THRESHOLD_DIRECTION:
			continue
		
		var query = PhysicsRayQueryParameters2D.new()
		query.from = p.position
		query.to = test_pos
		query.collide_with_areas = false
		query.collide_with_bodies = true
		query.exclude = [self, p]
		
		var result = space_state.intersect_ray(query)
		if result.is_empty():
			return true
	
	return false

func _update_position_history() -> void:
	var current_tile = tile_map.local_to_map(position)
	recent_positions.append(current_tile)
	if recent_positions.size() > POSITION_HISTORY_SIZE:
		recent_positions.pop_front()

func _detect_loop() -> bool:
	if recent_positions.size() < POSITION_HISTORY_SIZE:
		return false
	
	var current_tile = recent_positions.back()
	var count = 0
	for pos in recent_positions:
		if pos == current_tile:
			count += 1
	
	return count >= LOOP_DETECTION_THRESHOLD

func _calculate_weighted_direction() -> Vector2:
	var all_directions = [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]
	var best_dir = Vector2.ZERO
	var best_score = -INF
	
	var nearest_player = _find_nearest_player()
	var nearest_powerup = _find_nearest_powerup()
	
	# Pre-calculate target positions if they exist
	var target_back_pos = Vector2.ZERO
	if nearest_player:
		target_back_pos = nearest_player.position - (nearest_player.current_direction * tile_map.tile_set.tile_size.x * 2)
	
	for dir in all_directions:
		if dir == -current_direction: continue
		if not can_move_in_direction(dir): continue
		
		var score = 0.0
		var test_pos = position + (dir * tile_map.tile_set.tile_size.x)
		
		# 1. Pursuit Score (Weight: 1.0)
		if nearest_player:
			var dir_to_target_back = (target_back_pos - position).normalized()
			var alignment = dir.dot(dir_to_target_back)
			score += alignment * 1.0
		
		# 2. Powerup Score (Weight: 1.5 - attractive if close)
		if nearest_powerup:
			var dist_to_powerup = position.distance_to(nearest_powerup.position)
			var powerup_range = tile_map.tile_set.tile_size.x * AI_POWERUP_RANGE_MULTIPLIER
			if dist_to_powerup < powerup_range:
				var dir_to_powerup = (nearest_powerup.position - position).normalized()
				var alignment = dir.dot(dir_to_powerup)
				var distance_factor = 1.0 - (dist_to_powerup / powerup_range)
				score += alignment * 1.5 * distance_factor
		
		# 3. Safety Score (Weight: 2.0 - strong avoidance of immediate danger)
		if _would_be_at_risk_at_position(test_pos, dir):
			score -= 2.0
			
		# 4. Continuity Score (Weight: 0.2) - Slight preference for straight lines to avoid jitter
		if dir == current_direction:
			score += 0.2
			
		if score > best_score:
			best_score = score
			best_dir = dir
			
	return best_dir

func _find_nearest_powerup() -> Area2D:
	# Powerups are children of the World node (game manager), same as players
	var world = get_parent()
	var nearest = null
	var nearest_dist = INF
	
	for child in world.get_children():
		if child is Area2D and child.has_method("apply_effect"): # Identifies it as a Powerup
			var dist = position.distance_to(child.position)
			if dist < nearest_dist:
				nearest_dist = dist
				nearest = child
				
	return nearest

func _find_nearest_player() -> Node2D:
	var players = get_tree().get_nodes_in_group("players")
	var nearest = null
	var nearest_distance = INF
	
	for p in players:
		if p == self or not is_instance_valid(p) or not p.is_inside_tree() or not p.is_moving: continue
		
		var distance = position.distance_to(p.position)
		if distance < nearest_distance:
			nearest_distance = distance
			nearest = p
	
	return nearest

func _calculate_pursuit_direction(target: Node2D) -> Vector2:
	if not target: return Vector2.ZERO
	
	# Calculate direction to get behind the target
	# We want to be behind them, so we aim for a position behind their current position
	var target_back_pos = target.position - (target.current_direction * tile_map.tile_set.tile_size.x * 2)
	
	# Find the best direction that gets us closer to being behind the target
	var all_directions = [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]
	var best_dir = current_direction
	var best_score = -INF
	
	for dir in all_directions:
		if dir == -current_direction: continue
		if not can_move_in_direction(dir): continue
		
		# Score based on:
		# 1. How well this direction moves us toward the target's back
		# 2. How well this direction aligns with getting behind them
		var dir_to_target_back = (target_back_pos - position).normalized()
		var alignment_score = dir.dot(dir_to_target_back)
		
		# Prefer directions that move us toward the target's back
		var score = alignment_score
		
		if score > best_score:
			best_score = score
			best_dir = dir
	
	return best_dir

func _is_at_risk() -> bool:
	var players = get_tree().get_nodes_in_group("players")
	var space_state = get_world_2d().direct_space_state
	var max_threat_distance = tile_map.tile_set.tile_size.x * AI_THREAT_RANGE_MULTIPLIER

	for p in players:
		if p == self or not is_instance_valid(p) or not p.is_inside_tree() or not p.is_moving:
			continue
		
		var to_self = position - p.position
		if to_self.length() > max_threat_distance:
			continue
		
		var angle_from_enemy_to_me = p.current_direction.angle_to(to_self.normalized())
		if abs(angle_from_enemy_to_me) > deg_to_rad(AI_ANGLE_TOLERANCE_CLOSE):
			continue
		
		var dot_product_enemy_to_my_back = p.current_direction.dot(current_direction)
		if dot_product_enemy_to_my_back < AI_DOT_THRESHOLD_DIRECTION:
			continue
		
		var query = PhysicsRayQueryParameters2D.new()
		query.from = p.position
		query.to = position
		query.collide_with_areas = false
		query.collide_with_bodies = true
		query.exclude = [self, p]
		
		var result = space_state.intersect_ray(query)
		
		if result.is_empty():
			return true
	return false

func _has_line_of_sight_to_player_back() -> bool:
	var players = get_tree().get_nodes_in_group("players")
	var space_state = get_world_2d().direct_space_state
	var max_distance = tile_map.tile_set.tile_size.x * AI_SIGHT_RANGE_MULTIPLIER
	
	for p in players:
		if p == self or not is_instance_valid(p) or not p.is_inside_tree() or not p.is_moving:
			continue
		
		var to_player = p.position - position
		var distance = to_player.length()
		if distance > max_distance:
			continue
		
		var max_angle = deg_to_rad(AI_ANGLE_TOLERANCE_CLOSE) if distance < tile_map.tile_set.tile_size.x * AI_POWERUP_RANGE_MULTIPLIER else deg_to_rad(AI_ANGLE_TOLERANCE_FAR)
		var angle_to_player = current_direction.angle_to(to_player.normalized())
		if abs(angle_to_player) > max_angle:
			continue
		
		var min_dot = AI_DOT_THRESHOLD_CLOSE if distance < tile_map.tile_set.tile_size.x * AI_POWERUP_RANGE_MULTIPLIER else AI_DOT_THRESHOLD_FAR
		var dot_product_with_player_dir = to_player.normalized().dot(p.current_direction)
		if dot_product_with_player_dir < min_dot:
			continue
		
		var query = PhysicsRayQueryParameters2D.new()
		query.from = position
		query.to = p.position
		query.collide_with_areas = false
		query.collide_with_bodies = true
		query.exclude = [self, p]
		
		var result = space_state.intersect_ray(query)
		
		if result.is_empty():
			return true
	return false
