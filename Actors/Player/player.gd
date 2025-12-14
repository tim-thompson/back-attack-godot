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
var effect_tween: Tween

# --- UI ---
var identity_label: Label
var name_label: Label
var player_name: String = ""

# --- STATE EXTENSION ---
var is_eliminated: bool = false

# --- POWERUPS ---
var speed_boost_timer: Timer

func _ready() -> void:
	print("Player _ready: ID=%s, Dir=%s, Authority=%s" % [player_id, current_direction, get_multiplayer_authority()])
	_setup_networking()
	
	# Defer UI setup to ensure properties (player_id, authority) are synced
	call_deferred("_setup_visuals_deferred")
	
	if not tile_map:
		printerr("Player %s has no tile_map assigned!" % name)
		return

	snap_to_tile_center()
	target_position = position
	# Initialize target_position based on direction to prevent initial jitter
	if is_moving:
		target_position = position + (current_direction * tile_map.tile_set.tile_size.x)
	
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

func _setup_visuals_deferred() -> void:
	_setup_identity_label()
	_setup_name_label()
	_apply_player_tint()

	# Networking Init
	sync_position = position
	sync_direction = current_direction

func _setup_networking() -> void:
	# Add MultiplayerSynchronizer dynamically
	var synchronizer = MultiplayerSynchronizer.new()
	synchronizer.replication_interval = 0.05 # 20 times per second
	synchronizer.delta_interval = 0.05
	
	var config = SceneReplicationConfig.new()
	config.add_property(".:sync_position")
	config.add_property(".:sync_direction")
	config.add_property(".:is_moving")
	config.add_property(".:input_locked")
	
	synchronizer.replication_config = config
	
	# IMPORTANT: Set authority of the synchronizer to match the player!
	# This ensures the client (if they are the player authority) sends the data.
	synchronizer.set_multiplayer_authority(get_multiplayer_authority())
	
	add_child(synchronizer)
	
	# Initial sync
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
	# Show name label for OTHER players (not local player)
	# Use the player_name that was set during spawn
	# For AI players, always show "AI Player" if name is empty
	var display_name = player_name
	if display_name == "" and is_ai:
		display_name = "AI Player"
	
	# Debug: Print info about label setup
	print("[Name Label] Player %s: is_ai=%s, authority=%s, player_name='%s', display_name='%s'" % [player_id, is_ai, is_multiplayer_authority(), player_name, display_name])
	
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
		
		# Position above player (slightly lower than "YOU" label)
		# Adjust X offset based on text length for better centering
		var text_width = display_name.length() * 8 # Approximate width
		name_label.position = Vector2(-text_width / 2, -55)
		name_label.z_index = 99 # Below "YOU" label but still visible
		
		add_child(name_label)

func _get_player_color() -> Color:
	match player_id:
		1: return Color(0.2, 0.6, 1.0) # Blue
		2: return Color(1.0, 0.2, 0.2) # Red
		3: return Color(0.2, 1.0, 0.2) # Green
		4: return Color(1.0, 1.0, 0.2) # Yellow
		_: return Color(randf(), randf(), randf()) # Random for >4 or errors

func _apply_player_tint() -> void:
	if not sprite: return
	if is_eliminated: return # Don't reset color if dead
	
	# Mix with white to keep it readable but tinted
	# 50% tint intensity (Use lerp if you want less saturation, but direct assign is what we had)
	sprite.modulate = _get_player_color()

# Networked Properties for smoothing
var sync_position: Vector2 = Vector2.ZERO
var sync_direction: Vector2 = Vector2.ZERO

func _physics_process(delta: float) -> void:
	if loop_break_cooldown > 0:
		loop_break_cooldown -= delta

	# AI Logic: Only run on Authority (likely Host)
	if is_ai and is_multiplayer_authority():
		ai_handle_movement(delta)
	# Human Logic: Only run on Authority (Local Player)
	elif not is_ai and is_multiplayer_authority():
		handle_input()
	
	# COLLISION LOGIC: 
	# Run collision checks locally on Authority for immediate feedback (Prediction)
	# Also run on Server for arbitration (Eliminations/Push)
	if is_multiplayer_authority() or multiplayer.is_server():
		if bounce_cooldown > 0: 
			bounce_cooldown -= delta
		else: 
			check_player_collisions()
	
	if shoot_cooldown > 0: 
		shoot_cooldown -= delta
	
	# MOVEMENT:
	if is_multiplayer_authority():
		# Authority runs physics simulation
		if is_moving: 
			move_along_rail(delta)
		else:
			try_to_resume_movement()
			
		# Update sync vars to send to others
		sync_position = position
		sync_direction = current_direction
	else:
		# Non-Authority: Interpolate visuals
		_handle_network_interpolation(delta)

func _handle_network_interpolation(delta: float) -> void:
	# 1. Smoothly move to synced position
	# Use a lerp factor that depends on delta to be framerate independent
	# 15.0 is a snappy but smooth factor
	position = position.lerp(sync_position, 15.0 * delta)
	
	# 2. Handle Rotation (Snap when direction changes)
	if current_direction != sync_direction:
		current_direction = sync_direction
		update_sprite_rotation()
	
	# 3. Snap if too far (teleport fix)
	if position.distance_to(sync_position) > tile_map.tile_set.tile_size.x * 2:
		position = sync_position

# --- INPUT & COMBAT ---

# --- STATE FUNCTIONS ---
func start_round() -> void:
	is_moving = true
	
	# Fade out identity label
	if identity_label:
		var fade_tween = create_tween()
		fade_tween.tween_property(identity_label, "modulate:a", 0.0, 1.0).set_ease(Tween.EASE_OUT)
		fade_tween.tween_callback(identity_label.queue_free)
		identity_label = null
	
	# Fade out name label
	if name_label:
		var fade_tween = create_tween()
		fade_tween.tween_property(name_label, "modulate:a", 0.0, 1.0).set_ease(Tween.EASE_OUT)
		fade_tween.tween_callback(name_label.queue_free)
		name_label = null
	
	# Create a tween to simulate acceleration (0 to 100% speed)
	var tween = create_tween()
	tween.tween_property(self, "recoil_modifier", 1.0, 0.8)\
		.set_trans(Tween.TRANS_QUAD)\
		.set_ease(Tween.EASE_OUT)

func handle_input() -> void:
	if is_ai: return 
	
	if input_locked: 
		# Debug print only once per second to avoid spam
		if Time.get_ticks_msec() % 1000 < 20:
			print("Player %s input locked!" % player_id)
		return
	
	var prefix = "p" + str(player_id) + "_"
	
	# If Online and I am the authority (meaning I am this player), 
	# use local P1 controls (since I am the only player on this machine)
	# Note: This assumes 1 player per client for online.
	if multiplayer.has_multiplayer_peer() and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		prefix = "p1_"
	
	# Movement Input
	var input = Vector2.ZERO
	# prevent immediate reversal during bounce cooldown
	if bounce_cooldown > 0.2:
		# If we just bounced, ignore input that would reverse us back into the collision
		# Allow input that is perpendicular (e.g. turning), but block reverse-reverse
		pass
	else:
		if Input.is_action_pressed(prefix + "right"): input = Vector2.RIGHT
		elif Input.is_action_pressed(prefix + "left"): input = Vector2.LEFT
		elif Input.is_action_pressed(prefix + "down"): input = Vector2.DOWN
		elif Input.is_action_pressed(prefix + "up"): input = Vector2.UP
	
	if input != Vector2.ZERO and input != -current_direction:
		next_direction = input
		last_input_timestamp = Time.get_ticks_msec()
		
	# Shooting Input
	if Input.is_action_just_pressed(prefix + "shoot"):
		# Request server to fire bullet
		rpc_id(1, "fire_bullet_server")

@rpc("any_peer", "call_local", "reliable")
func fire_bullet_server() -> void:
	# Only the server spawns the bullet
	if multiplayer.is_server():
		fire_bullet()

func fire_bullet() -> void:
	if shoot_cooldown > 0 or not bullet_scene: return
	
	shoot_cooldown = 1.0 
	
	# Create Bullet via Object Spawner (Host Only)
	if multiplayer.is_server():
		var game_manager = _get_game_manager()
		if game_manager and game_manager.object_spawner:
			var spawn_pos = position + (current_direction * 40)
			
			# We need to pass custom properties (shooter_id, direction)
			# But spawn_function only takes one data argument.
			# So we must modify _spawn_world_object in game_manager to handle extra properties
			# OR just spawn it and set properties via RPC?
			# Better: Pass properties in the data dictionary.
			
			game_manager.object_spawner.spawn({
				"scene_path": bullet_scene.resource_path,
				"position": spawn_pos,
				"direction": current_direction,
				"shooter_id": player_id
			})
	
	# Trigger Recoil on ALL clients (including myself)
	# If server, broadcast. If client, request server to broadcast?
	# Better: Since fire_bullet() runs on Server, Server can RPC everyone.
	# But wait, fire_bullet is called locally too? 
	# No, fire_bullet is ONLY called if multiplayer.is_server() (line 219)
	# So we can just RPC from here.
	rpc("apply_recoil")

@rpc("any_peer", "call_local", "reliable")
func apply_recoil() -> void:
	# Play shoot sound with pitch variation
	if shoot_sound:
		shoot_sound.pitch_scale = randf_range(0.9, 1.1)
		shoot_sound.play()
		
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
		# Call RPC so everyone sees the elimination
		rpc("eliminate_player")
		return true 
	# Hit in Front/Side (Deflect)
	else:
		trigger_impact_vfx(false) 
		spawn_vfx(shield_hit_vfx, position, bullet_direction.angle() + 180)
		rpc("trigger_impact_vfx_client")
		return true 

@rpc("any_peer", "call_local", "reliable")
func trigger_impact_vfx_client() -> void:
	trigger_impact_vfx(false) 

@rpc("any_peer", "call_local", "reliable")
func eliminate_player() -> void:
	# Check if already eliminated or destroyed to prevent double-kills/errors
	if not is_inside_tree() or is_queued_for_deletion() or is_eliminated: 
		return

	is_eliminated = true
	
	# Stop powerup effects immediately
	speed_boost_timer.stop()
	if effect_tween: effect_tween.kill()

	# Server authority check should technically be done by caller, but safe to check here
	# However, if we make this RPC "call_local", the Server calls it on itself and everyone else.
	
	print("Player ", player_id, " Eliminated!")
	player_eliminated.emit(player_id)
	
	# Play destruction sound immediately (preloaded in _ready to prevent hitching)
	if destruction_sound:
		destruction_sound.play()
	
	# Use shorter hitstop for eliminations to reduce hitching
	trigger_impact_vfx(true)
	spawn_vfx(explosion_vfx, position)
	is_moving = false
	
	# Disable physics/input locally
	set_physics_process(false)
	input_locked = true
	
	if hitbox:
		hitbox.queue_free() 
	
	if sprite:
		# Keep player color but make transparent
		var dead_col = _get_player_color()
		dead_col.a = 0.3 # Transparent
		sprite.modulate = dead_col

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
			
			# Safety check for overlapping "stuck" players
			var dist_sq = position.distance_squared_to(other_player.position)
			# If very close (overlapping center), force a bounce to separate them
			if dist_sq < 100.0: # 10px radius
				is_resolving_collision = true
				other_player.is_resolving_collision = true
				resolve_both_moving_collision(self, other_player)
				is_resolving_collision = false
				other_player.is_resolving_collision = false
				return
			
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
	
	# Determine bounce directions
	var p1_bounce_dir = -p1.current_direction
	var p2_bounce_dir = -p2.current_direction

	# CLIENT PREDICTION + SERVER ENFORCEMENT
	# P1
	if p1.is_multiplayer_authority(): 
		p1.apply_bounce(p1_bounce_dir)
	elif multiplayer.is_server(): 
		p1.rpc("apply_bounce", p1_bounce_dir)
	
	# P2
	if p2.is_multiplayer_authority(): 
		p2.apply_bounce(p2_bounce_dir)
	elif multiplayer.is_server(): 
		p2.rpc("apply_bounce", p2_bounce_dir)

func resolve_bump_collision(mover, stopper) -> void:
	# Set cooldowns immediately to prevent multiple triggers
	mover.bounce_cooldown = 0.5
	stopper.bounce_cooldown = 0.5
	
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
	# Set cooldowns immediately to prevent multiple triggers
	mover.bounce_cooldown = 0.5
	stopper.bounce_cooldown = 0.5
	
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
		# Pushes must be arbitrated by server usually, as 'mover' can't push 'stopper' locally
		if multiplayer.is_server(): stopper.rpc("apply_push", push_direction)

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
	
	# KILL LOGIC: Only Server decides kills
	if multiplayer.is_server():
		# This simulates being "shot" in the back through collision
		player_front.rpc("eliminate_player")

@rpc("any_peer", "call_local", "reliable")
func apply_bounce(bounce_dir: Vector2) -> void:
	print("[Bounce] Player %s (Auth: %s) received apply_bounce(%s). Cooldown: %s" % [player_id, is_multiplayer_authority(), bounce_dir, bounce_cooldown])

	# Idempotency check: If we already bounced to this direction recently, ignore.
	if bounce_cooldown > 0 and current_direction == bounce_dir:
		print("[Bounce] Ignoring duplicate bounce.")
		return

	# Note: bounce_cooldown is now set in collision resolution functions to prevent multiple triggers
	# This prevents duplicate cooldown assignment but keeps the logic here for clarity
	# FORCE Reset cooldown if it's low (e.g. from previous minor hit) to ensure full protection
	if bounce_cooldown <= 0.1:
		bounce_cooldown = 0.5
	
	current_direction = bounce_dir
	update_sprite_rotation() 
	var tile_size = tile_map.tile_set.tile_size.x
	if is_moving: target_position = target_position + (current_direction * tile_size)
	else: target_position = position + (current_direction * tile_size)
	next_direction = Vector2.ZERO
	is_moving = true

@rpc("any_peer", "call_local", "reliable")
func apply_push(new_direction: Vector2) -> void:
	# Idempotency check
	if bounce_cooldown > 0 and current_direction == new_direction:
		return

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
	# If called on server, replicate to clients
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
