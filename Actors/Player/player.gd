extends CharacterBody2D

signal player_eliminated(id)

# --- SETTINGS ---
@export var speed: float = 100.0
@export var tile_map: TileMapLayer 
@export var input_buffer_time: float = 0.75 
@export var player_id: int = 1 
@export var device_id: int = -1 # NEW: Device ID for human players (-1 for AI/unassigned)
@export var bullet_scene: PackedScene 
@export var explosion_vfx: PackedScene
@export var shield_hit_vfx: PackedScene

# --- ONREADY ---
@onready var hitbox: Area2D = $Hitbox
@onready var sprite: Sprite2D = $Sprite2D
@onready var shoot_sound: AudioStreamPlayer2D = $ShootSound
@onready var destruction_sound: AudioStreamPlayer2D = $DestructionSound 

# --- STATE ---
@export var current_direction: Vector2 = Vector2.UP 
var next_direction: Vector2 = Vector2.ZERO   
var is_moving: bool = false
var bounce_cooldown: float = 0.0
var input_locked: bool = true
var is_resolving_collision: bool = false  # Prevent multiple collision resolutions in same frame
var is_ai: bool = false # NEW: Flag for AI players
var recent_positions: Array = [] # To detect loops
var loop_break_cooldown: float = 0.0 # Timer to force random movement

# --- COMBAT STATE ---
var shoot_cooldown: float = 0.0
var can_shoot: bool = true
var recoil_modifier: float = 1.0 # Controls the recoil slowdown
var powerup_modifier: float = 1.0 # NEW: For speed boosts/slows

# --- TIMING ---
var last_input_timestamp: int = 0 
var target_position: Vector2

# --- VFX ---
var impact_tween: Tween
var recoil_tween: Tween 

# --- POWERUPS ---
var speed_boost_timer: Timer

func _ready() -> void:
	snap_to_tile_center()
	target_position = position
	is_moving = false 
	recoil_modifier = 0.0
	process_mode = Node.PROCESS_MODE_PAUSABLE
	if sprite: 
		sprite.rotation = current_direction.angle()
		
	# Preload destruction sound to prevent audio hitching
	# This loads the stream into memory so it plays instantly when needed
	if destruction_sound and destruction_sound.stream:
		destruction_sound.play()
		call_deferred("_stop_destruction_sound_preload")
		
	# Create a timer dynamically in code so we don't clutter the scene tree
	speed_boost_timer = Timer.new()
	speed_boost_timer.one_shot = true
	speed_boost_timer.timeout.connect(_on_speed_boost_ended)
	add_child(speed_boost_timer)

func _physics_process(delta: float) -> void:
	if loop_break_cooldown > 0:
		loop_break_cooldown -= delta

	if is_ai:
		ai_handle_movement(delta)
	else:
		handle_input()
	
	if bounce_cooldown > 0: 
		bounce_cooldown -= delta
	else: 
		check_player_collisions()
	
	if shoot_cooldown > 0: 
		shoot_cooldown -= delta
	
	if is_moving: 
		move_along_rail(delta)
	else: 
		try_to_resume_movement()

# --- INPUT & COMBAT ---

# --- STATE FUNCTIONS ---
func start_round() -> void:
	is_moving = true
	
	# Create a tween to simulate acceleration (0 to 100% speed)
	var tween = create_tween()
	tween.tween_property(self, "recoil_modifier", 1.0, 0.8)\
		.set_trans(Tween.TRANS_QUAD)\
		.set_ease(Tween.EASE_OUT)

func handle_input() -> void:
	if input_locked or is_ai: return # Skip if AI
	var prefix = "p" + str(player_id) + "_"
	
	# Movement Input
	var input = Vector2.ZERO
	if Input.is_action_pressed(prefix + "right"): input = Vector2.RIGHT
	elif Input.is_action_pressed(prefix + "left"): input = Vector2.LEFT
	elif Input.is_action_pressed(prefix + "down"): input = Vector2.DOWN
	elif Input.is_action_pressed(prefix + "up"): input = Vector2.UP
	
	if input != Vector2.ZERO and input != -current_direction:
		next_direction = input
		last_input_timestamp = Time.get_ticks_msec()
		
	# Shooting Input
	if Input.is_action_just_pressed(prefix + "shoot"):
		fire_bullet()

func fire_bullet() -> void:
	if shoot_cooldown > 0 or not bullet_scene: return
	
	shoot_cooldown = 1.0 
	
	# Play shoot sound with pitch variation
	if shoot_sound:
		shoot_sound.pitch_scale = randf_range(0.9, 1.1)
		shoot_sound.play()
	
	# Create Bullet
	var bullet = bullet_scene.instantiate()
	# Spawn slightly ahead so we don't hit ourselves
	bullet.position = position + (current_direction * 40)
	bullet.direction = current_direction
	bullet.shooter_id = player_id
	get_parent().add_child(bullet)

	# Trigger Recoil
	apply_recoil()

func apply_recoil() -> void:
	# 1. Kill existing recoil if user spams shoot
	if recoil_tween and recoil_tween.is_running(): recoil_tween.kill()
	
	# 2. MOVEMENT SLOWDOWN (Subtle)
	# Only drop to 85% speed, not 50%.
	recoil_modifier = 0.85 
	
	recoil_tween = create_tween()
	
	# Ramp back up to 1.0 smoothly over 0.5 seconds
	# TRANS_SINE feels less "snappy" and more like a heavy object recovering momentum
	recoil_tween.tween_property(self, "recoil_modifier", 1.0, 0.5)\
		.set_trans(Tween.TRANS_SINE)\
		.set_ease(Tween.EASE_IN_OUT)
	
	# 3. VISUAL KICKBACK (Subtle Nudge)
	if sprite:
		# Reduced kick distance to 4 pixels for subtlety
		var kick_vector = -current_direction * 4.0 
		
		# Quick snap back...
		recoil_tween.parallel().tween_property(sprite, "position", kick_vector, 0.05)\
			.set_trans(Tween.TRANS_QUART)\
			.set_ease(Tween.EASE_OUT)
		
		# ...and a slower, smoother return to center
		recoil_tween.tween_property(sprite, "position", Vector2.ZERO, 0.2)\
			.set_trans(Tween.TRANS_SINE)\
			.set_ease(Tween.EASE_OUT)

# --- DAMAGE LOGIC ---

func handle_hit(bullet_direction: Vector2) -> bool:
	var dot = current_direction.dot(bullet_direction)
	
	# Hit in Back (Elimination)
	if dot > 0.5:
		eliminate_player()
		return true 
	# Hit in Front/Side (Deflect)
	else:
		trigger_impact_vfx(false) 
		spawn_vfx(shield_hit_vfx, position, bullet_direction.angle() + 180)
		return true 

func eliminate_player() -> void:
	print("Player ", player_id, " Eliminated!")
	player_eliminated.emit(player_id)
	
	# Play destruction sound immediately (preloaded in _ready to prevent hitching)
	if destruction_sound:
		destruction_sound.play()
	
	# Use shorter hitstop for eliminations to reduce hitching
	trigger_impact_vfx(true)
	spawn_vfx(explosion_vfx, position)
	is_moving = false
	set_physics_process(false)
	hitbox.queue_free() 
	sprite.modulate = Color(0.2, 0.2, 0.2, 0.5) 

# --- MOVEMENT ---

func move_along_rail(delta: float) -> void:
	# APPLY RECOIL MODIFIER HERE
	var final_speed = speed * recoil_modifier * powerup_modifier
	var move_step = final_speed * delta
	
	position = position.move_toward(target_position, move_step)
	
	if position.is_equal_approx(target_position):
		position = target_position # Ensure exact snap to target position
		
		# Snap to tile center after reaching target, before determining next move
		snap_to_tile_center()
		
		# 1. Buffered Turn
		if is_input_fresh() and next_direction != Vector2.ZERO and can_move_in_direction(next_direction):
			start_moving_in_direction(next_direction)
		
		# 2. Continue Straight
		elif can_move_in_direction(current_direction):
			pass 
		
		# 3. Auto-Corner or Stop
		else:
			var forced_dir = get_forced_turn_direction()
			if forced_dir != Vector2.ZERO:
				start_moving_in_direction(forced_dir)
			else:
				is_moving = false
				return 

		target_position = position + (current_direction * tile_map.tile_set.tile_size.x)

func try_to_resume_movement() -> void:
	# 1. Try Buffered Input
	if is_input_fresh() and next_direction != Vector2.ZERO and can_move_in_direction(next_direction):
		start_moving_in_direction(next_direction)
	# 2. Try Forced Turn (e.g. at a corner dead stop)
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
	# Ensure we're perfectly aligned to tile center before starting a new direction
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
	if not is_moving or is_resolving_collision or bounce_cooldown > 0: return
	var areas = hitbox.get_overlapping_areas()
	for area in areas:
		var other_player = area.get_parent()
		if other_player != self and other_player.has_method("apply_bounce") and not other_player.is_resolving_collision and other_player.bounce_cooldown <= 0:
			var dot = current_direction.dot(other_player.current_direction)
			if other_player.is_moving:
				# Same direction collision (catching up from behind)
				if dot > 0.5:
					if self.get_instance_id() < other_player.get_instance_id():
						is_resolving_collision = true
						other_player.is_resolving_collision = true
						resolve_same_direction_collision(self, other_player)
						is_resolving_collision = false
						other_player.is_resolving_collision = false
						return  # Exit early after resolving collision
				# Opposite or perpendicular directions (rebound)
				elif dot < -0.9 or abs(dot) < 0.1:
					if self.get_instance_id() < other_player.get_instance_id():
						is_resolving_collision = true
						other_player.is_resolving_collision = true
						resolve_both_moving_collision(self, other_player)
						is_resolving_collision = false
						other_player.is_resolving_collision = false
						return  # Exit early after resolving collision
			else:
				if dot < -0.5:
					is_resolving_collision = true
					other_player.is_resolving_collision = true
					resolve_bump_collision(self, other_player)
					is_resolving_collision = false
					other_player.is_resolving_collision = false
					return  # Exit early after resolving collision
				elif abs(dot) < 0.1:
					is_resolving_collision = true
					other_player.is_resolving_collision = true
					resolve_side_collision(self, other_player)
					is_resolving_collision = false
					other_player.is_resolving_collision = false
					return  # Exit early after resolving collision

func resolve_both_moving_collision(p1, p2) -> void:
	# Set cooldowns immediately to prevent multiple triggers
	p1.bounce_cooldown = 0.5
	p2.bounce_cooldown = 0.5
	
	# Play rebound sound at world level (only once per collision)
	var game_manager = p1._get_game_manager()
	if game_manager and game_manager.has_method("play_rebound_sound"):
		game_manager.play_rebound_sound((p1.position + p2.position) / 2.0)
	
	# Disable hitstop for rebounds to prevent hitching - just visual shake
	p1.trigger_impact_vfx(false) 
	p2.trigger_impact_vfx(false)
	
	p1.apply_bounce()
	p2.apply_bounce()

func resolve_bump_collision(mover, stopper) -> void:
	# Set cooldowns immediately to prevent multiple triggers
	mover.bounce_cooldown = 0.5
	stopper.bounce_cooldown = 0.5
	
	# Play rebound sound at world level (only once per collision)
	var game_manager = mover._get_game_manager()
	if game_manager and game_manager.has_method("play_rebound_sound"):
		game_manager.play_rebound_sound((mover.position + stopper.position) / 2.0)
	
	# Disable hitstop for rebounds to prevent hitching - just visual shake
	mover.trigger_impact_vfx(false)
	stopper.trigger_impact_vfx(false)
	
	mover.apply_bounce()
	var reverse_dir = -stopper.current_direction
	if stopper.can_move_in_direction(reverse_dir): stopper.apply_bounce()

func resolve_side_collision(mover, stopper) -> void:
	# Set cooldowns immediately to prevent multiple triggers
	mover.bounce_cooldown = 0.5
	stopper.bounce_cooldown = 0.5
	
	# Play rebound sound at world level (only once per collision)
	var game_manager = mover._get_game_manager()
	if game_manager and game_manager.has_method("play_rebound_sound"):
		game_manager.play_rebound_sound((mover.position + stopper.position) / 2.0)
	
	# Disable hitstop for rebounds to prevent hitching - just visual shake
	mover.trigger_impact_vfx(false)
	stopper.trigger_impact_vfx(false)
	
	var push_direction = mover.current_direction
	mover.apply_bounce()
	if stopper.can_move_in_direction(push_direction): stopper.apply_push(push_direction)

func resolve_same_direction_collision(p1, p2) -> void:
	# Determine which player is behind by checking position relative to direction
	var dir = p1.current_direction
	var to_p2 = (p2.position - p1.position).normalized()
	var behind_dot = dir.dot(to_p2)
	
	var player_behind = p1
	var player_front = p2
	
	# If p2 is actually behind p1, swap them
	if behind_dot < 0:
		player_behind = p2
		player_front = p1
	
	# Set cooldowns to prevent multiple triggers
	player_behind.bounce_cooldown = 0.3
	player_front.bounce_cooldown = 0.3
	
	# When a player touches the back of another, eliminate the front player
	# This simulates being "shot" in the back through collision
	player_front.eliminate_player()

func apply_bounce() -> void:
	# Note: bounce_cooldown is now set in collision resolution functions to prevent multiple triggers
	# This prevents duplicate cooldown assignment but keeps the logic here for clarity
	if bounce_cooldown <= 0:
		bounce_cooldown = 0.5
	current_direction = -current_direction
	update_sprite_rotation() 
	var tile_size = tile_map.tile_set.tile_size.x
	if is_moving: target_position = target_position + (current_direction * tile_size)
	else: target_position = position + (current_direction * tile_size)
	next_direction = Vector2.ZERO
	is_moving = true

func apply_push(new_direction: Vector2) -> void:
	# Note: bounce_cooldown is now set in collision resolution functions to prevent multiple triggers
	# This prevents duplicate cooldown assignment but keeps the logic here for clarity
	if bounce_cooldown <= 0:
		bounce_cooldown = 0.5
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
	if not sprite: return
	var target_angle = current_direction.angle()
	var current_rot = sprite.rotation
	var diff = wrapf(target_angle - current_rot, -PI, PI)
	var final_rot = current_rot + diff
	var tween = create_tween()
	tween.tween_property(sprite, "rotation", final_rot, 0.15).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

func trigger_impact_vfx(manage_hitstop: bool) -> void:
	# Reduce hitstop duration for rebounds to prevent hitching (was 0.06, now 0.03)
	if manage_hitstop:
		# Use call_deferred to avoid pausing during collision resolution
		call_deferred("_apply_hitstop")
	if not sprite: return
	if impact_tween and impact_tween.is_running(): impact_tween.kill()
	impact_tween = create_tween()
	# Reduce number of shake iterations for better performance
	for i in range(3):
		var offset = Vector2(randf_range(-6, 6), randf_range(-6, 6))
		impact_tween.tween_property(sprite, "position", offset, 0.03).set_trans(Tween.TRANS_ELASTIC)
	impact_tween.tween_property(sprite, "position", Vector2.ZERO, 0.03)

func _apply_hitstop() -> void:
	# Only apply hitstop if game is not already paused and we're still in the scene tree
	# Reduced duration to minimize hitching (0.015 seconds = 1 frame at 60fps)
	if not get_tree().paused and is_inside_tree():
		get_tree().paused = true
		var timer = get_tree().create_timer(0.015, true, false, true)  # Very short hitstop
		timer.timeout.connect(func(): 
			if is_inside_tree() and get_tree():
				get_tree().paused = false
		)
	
func spawn_vfx(scene: PackedScene, pos: Vector2, rot: float = 0.0) -> void:
	if not scene: return
	var vfx = scene.instantiate()
	vfx.position = pos
	vfx.rotation = rot
	get_parent().add_child(vfx)

func add_speed_effect(multiplier: float, time: float) -> void:
	powerup_modifier = multiplier
	speed_boost_timer.start(time)
	
	# VISUALS: Maybe turn the player gold?
	sprite.modulate = Color(1, 1, 0.5) 
	print("Speed Boost Activated!")

func _on_speed_boost_ended() -> void:
	powerup_modifier = 1.0
	sprite.modulate = Color.WHITE # Reset color
	print("Speed Boost Ended.")

func _stop_destruction_sound_preload() -> void:
	if destruction_sound:
		destruction_sound.stop()

func _play_destruction_sound() -> void:
	if destruction_sound:
		destruction_sound.play()

func _get_game_manager() -> Node:
	# Get the game manager (World node) - players are direct children of World
	return get_parent()

func ai_handle_movement(_delta: float) -> void:
	if input_locked: return
	
	var is_at_risk = _is_at_risk()
	var can_turn = not is_moving or position.is_equal_approx(target_position) or position.distance_to(target_position) < 1.0

	# Loop Detection Logic
	if can_turn and is_moving:
		_update_position_history()
		if _detect_loop():
			loop_break_cooldown = 2.0 # Force random movement for 2 seconds
			recent_positions.clear() # Reset history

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
	var max_threat_distance = tile_map.tile_set.tile_size.x * 10
	
	for p in players:
		if p == self or not is_instance_valid(p) or not p.is_inside_tree() or not p.is_moving: continue
		
		var to_test_pos = test_pos - p.position
		if to_test_pos.length() > max_threat_distance: continue
		
		var angle_from_enemy = p.current_direction.angle_to(to_test_pos.normalized())
		if abs(angle_from_enemy) > deg_to_rad(15): continue
		
		var dot_product = p.current_direction.dot(test_dir)
		if dot_product < 0.7: continue
		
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
	if recent_positions.size() > 10: # Keep track of last 10 tiles
		recent_positions.pop_front()

func _detect_loop() -> bool:
	if recent_positions.size() < 10: return false
	
	# Check if we have visited the same tile multiple times recently
	# Simple heuristic: if we have visited 3 unique tiles in the last 10 steps, we might be looping
	# Better heuristic: Check for repeating sub-sequences?
	# Let's try: Count how many times the current tile appears in history
	var current_tile = recent_positions.back()
	var count = 0
	for pos in recent_positions:
		if pos == current_tile:
			count += 1
	
	return count >= 3 # If we've been here 3 times recently, assume loop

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
			if dist_to_powerup < tile_map.tile_set.tile_size.x * 10: # Only care if reasonably close
				var dir_to_powerup = (nearest_powerup.position - position).normalized()
				var alignment = dir.dot(dir_to_powerup)
				# Increase attraction as we get closer
				var distance_factor = 1.0 - (dist_to_powerup / (tile_map.tile_set.tile_size.x * 10))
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
	var max_threat_distance = tile_map.tile_set.tile_size.x * 10 # How far to look for threats

	for p in players:
		if p == self or not is_instance_valid(p) or not p.is_inside_tree() or not p.is_moving: continue
		
		# 1. Check if the other player is behind me and facing me (threat position)
		var to_self = position - p.position
		if to_self.length() > max_threat_distance: continue
		
		var angle_from_enemy_to_me = p.current_direction.angle_to(to_self.normalized())
		if abs(angle_from_enemy_to_me) > deg_to_rad(15): continue # Enemy not facing me directly
		
		var dot_product_enemy_to_my_back = p.current_direction.dot(current_direction) # If > 0, enemy is facing my back
		if dot_product_enemy_to_my_back < 0.7: continue # Enemy is not aiming at my back
		
		# 2. Raycast to check for obstructions between the enemy player and my back
		var query = PhysicsRayQueryParameters2D.new()
		query.from = p.position
		query.to = position # Aim for my center
		query.collide_with_areas = false
		query.collide_with_bodies = true
		query.exclude = [self, p] # Exclude self and enemy player
		
		var result = space_state.intersect_ray(query)
		
		if result.is_empty(): # No obstruction, I'm at risk!
			return true
	return false

func _has_line_of_sight_to_player_back() -> bool:
	var players = get_tree().get_nodes_in_group("players")
	var space_state = get_world_2d().direct_space_state
	var max_distance = tile_map.tile_set.tile_size.x * 25 # Increased range for AI sight (was 15)
	
	for p in players:
		if p == self or not is_instance_valid(p) or not p.is_inside_tree() or not p.is_moving: continue # Only target active, moving players
		
		# 1. Check if the player is roughly in front of me and within a reasonable range
		var to_player = p.position - position
		var distance = to_player.length()
		if distance > max_distance: continue
		
		# Adjust angle tolerance based on distance (more lenient for far targets)
		var max_angle = deg_to_rad(15) if distance < tile_map.tile_set.tile_size.x * 10 else deg_to_rad(25)
		var angle_to_player = current_direction.angle_to(to_player.normalized())
		if abs(angle_to_player) > max_angle: continue
		
		# 2. Check if the player is showing their back
		# If player's direction is roughly the same as the vector from me to them, they're moving away (showing back)
		# More lenient for far-away targets
		var min_dot = 0.5 if distance < tile_map.tile_set.tile_size.x * 10 else 0.3
		var dot_product_with_player_dir = to_player.normalized().dot(p.current_direction)
		if dot_product_with_player_dir < min_dot: continue # Player must be moving away from me (dot product should be positive and high)
		
		# 3. Raycast to check for obstructions (walls) between this AI and the target player
		var query = PhysicsRayQueryParameters2D.new()
		query.from = position
		query.to = p.position
		query.collide_with_areas = false
		query.collide_with_bodies = true
		query.exclude = [self, p] # Exclude self and target player
		
		var result = space_state.intersect_ray(query)
		
		if result.is_empty(): # No obstruction, clear shot to their back!
			return true
	return false
