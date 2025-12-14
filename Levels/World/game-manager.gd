extends Node2D

# SETTINGS
@export var player_scene: PackedScene # Drag player.tscn here!
@export var tile_map: TileMapLayer    # Assign your TileMapLayer here!
@export var powerup_scenes: Array[PackedScene] # Drag SpeedBoost.tscn here

# NODES
@onready var spawns: Node2D = $Spawns
@onready var ui_label: Label = $"CanvasLayer/Message Label"
@onready var rebound_sound: AudioStreamPlayer2D = $ReboundSound
@onready var game_over_menu: VBoxContainer = $CanvasLayer/GameOverMenu
@onready var play_again_btn: Button = $CanvasLayer/GameOverMenu/PlayAgainButton
@onready var quit_btn: Button = $CanvasLayer/GameOverMenu/QuitButton

# UI STATE
var waiting_label: Label

# STATE
var active_players: Array = []
var is_game_active: bool = false
var players_ready_for_game: Dictionary = {}
var expected_player_count: int = 0
var player_spawner: MultiplayerSpawner
var object_spawner: MultiplayerSpawner

func _ready() -> void:
	# Connect UI buttons
	if play_again_btn:
		play_again_btn.pressed.connect(_on_play_again_pressed)
	if quit_btn:
		quit_btn.pressed.connect(_on_quit_pressed)
	
	# Create waiting label for clients
	waiting_label = Label.new()
	waiting_label.text = "Waiting for host..."
	waiting_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	waiting_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	game_over_menu.add_child(waiting_label)
	waiting_label.visible = false
	
	# Set initial button visibility based on server status
	if play_again_btn:
		play_again_btn.visible = multiplayer.is_server()
	if quit_btn:
		quit_btn.visible = multiplayer.is_server()

	# Preload rebound sound to prevent audio hitching
	if rebound_sound and rebound_sound.stream:
		rebound_sound.play()
		call_deferred("_stop_rebound_sound_preload")
	
	_setup_network_spawners()
	
	# Initial setup for expected players
	expected_player_count = PlayerConfig.players.size()
	print("Game Manager: Expecting %s players." % expected_player_count)
	
	# Notify server we are loaded
	rpc_id(1, "client_ready_for_game")

@rpc("any_peer", "call_local", "reliable")
func client_ready_for_game() -> void:
	if not multiplayer.is_server(): return
	
	var sender_id = multiplayer.get_remote_sender_id()
	print("Player %s is ready for game." % sender_id)
	
	players_ready_for_game[sender_id] = true
	_check_start_condition()

func _check_start_condition() -> void:
	if not multiplayer.is_server(): return
	
	# We need to know how many peers we expect.
	# PlayerConfig.players contains all players (including host).
	# We should verify that we have a 'ready' signal from every peer involved.
	
	var all_ready = true
	
	# Check if all connected peers are ready
	# Note: This simple check assumes all peers in PlayerConfig are distinct networked peers.
	# If using local multiplayer (multiple players on one machine), we track by peer_id.
	
	var required_peers = []
	for p_data in PlayerConfig.players:
		var pid = p_data.get("peer_id")
		if pid not in required_peers:
			required_peers.append(pid)
			
	for pid in required_peers:
		if not players_ready_for_game.has(pid):
			all_ready = false
			break
			
	if all_ready and not is_game_active and active_players.is_empty():
		print("All players ready! Starting round...")
		start_new_round()
		$PowerupSpawnTimer.timeout.connect(spawn_random_powerup)

func _setup_network_spawners() -> void:
	# 1. PLAYER SPAWNER (Uses spawn_function for custom init)
	player_spawner = MultiplayerSpawner.new()
	# Spawn players as children of the World (this node) for cleaner hierarchy
	# ".." relative to the spawner (which is a child of World) is World.
	player_spawner.spawn_path = NodePath("..")
	player_spawner.spawn_function = _spawn_player_custom
	add_child(player_spawner)
	
	# 2. OBJECT SPAWNER (Simple scene replication for bullets/powerups)
	# Reuse the class variable
	object_spawner = MultiplayerSpawner.new()
	# Spawn objects as children of the World (this node)
	object_spawner.spawn_path = NodePath("..")
	object_spawner.spawn_function = _spawn_world_object
	add_child(object_spawner)
	
	print("Network spawners setup complete.")

func _spawn_world_object(data: Dictionary) -> Node:
	var scene_path = data.get("scene_path")
	var pos = data.get("position")
	var rot = data.get("rotation", 0.0)
	
	if not scene_path:
		printerr("Spawn object missing scene_path!")
		return null
		
	var scene = load(scene_path)
	if not scene:
		printerr("Failed to load scene: %s" % scene_path)
		return null
		
	var instance = scene.instantiate()
	instance.position = pos
	instance.rotation = rot
	
	# Apply optional properties if they exist on the instance
	if "direction" in data and "direction" in instance:
		instance.direction = data["direction"]
	if "shooter_id" in data and "shooter_id" in instance:
		instance.shooter_id = data["shooter_id"]
	
	return instance

func _spawn_player_custom(data: Variant) -> Node:
	# data comes from the spawn() call
	var p_id = data["player_id"]
	var peer_id = data["peer_id"]
	var spawn_pos = data["position"]
	var direction = data["direction"]
	var p_type = data["type"]
	var dev_id = data["device_id"]
	var p_name = data.get("player_name", "Player " + str(p_id))
	
	var player = player_scene.instantiate()
	player.name = "Player_" + str(p_id)
	player.set_multiplayer_authority(peer_id)
	
	player.player_id = p_id
	player.player_name = p_name
	player.position = spawn_pos
	player.current_direction = direction
	player.tile_map = tile_map
	player.add_to_group("players")
	
	if p_type == "human":
		player.device_id = dev_id
		player.input_locked = true
	elif p_type == "ai":
		player.is_ai = true
		player.input_locked = true
		
	player.player_eliminated.connect(_on_player_eliminated)
	
	return player

func _input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		print("Back to menu")
		get_tree().change_scene_to_file("res://UI/MainMenu/main_menu.tscn")

func start_new_round() -> void:
	# 0. UI CLEANUP
	rpc("update_ui_state", "ready")
	
	# 1. CLEANUP: Remove old players if any exist
	get_tree().call_group("players", "queue_free")
	active_players.clear()
	
	# 1.5. CLEANUP: Remove all powerups & Reset Timer
	if multiplayer.is_server():
		# Use group for cleaner removal
		get_tree().call_group("powerups", "queue_free")
		
		# Ensure we catch any that might not be in the group yet or were missed (fallback)
		for child in get_children():
			if child is Powerup:
				child.queue_free()
		
		$PowerupSpawnTimer.stop()
		$PowerupSpawnTimer.start()
	
	# 2. SPAWN PLAYERS (HOST ONLY)
	if multiplayer.is_server():
		_spawn_players_via_spawner()

	# 3. COUNTDOWN SEQUENCE
	rpc("start_countdown")

func _spawn_players_via_spawner() -> void:
	var markers = spawns.get_children()
	var human_count = PlayerConfig.players.size()
	
	# Fill remaining slots with AI players to always have 4 players
	var players_to_spawn = PlayerConfig.players.duplicate()
	for i in range(human_count, 4):
		players_to_spawn.append({
			"type": "ai",
			"peer_id": 1, # AI runs on server (host)
			"device_id": -1,
			"name": "AI Player"
		})
	
	print("Spawning players... Human: %s, Total: %s" % [human_count, players_to_spawn.size()])
	
	for i in range(players_to_spawn.size()):
		var player_data = players_to_spawn[i]
		var marker = markers[i]
		var p_id = i + 1
		
		var player_type = player_data.get("type", "human")
		var peer_id = player_data.get("peer_id", 1)
		
		print("Spawning Player %s (Type: %s, Peer: %s)" % [p_id, player_type, peer_id])
		
		var initial_dir = Vector2.from_angle(marker.rotation).round()
		
		var spawn_data = {
			"player_id": p_id,
			"peer_id": peer_id,
			"position": marker.position,
			"direction": initial_dir,
			"type": player_type,
			"device_id": player_data.get("device_id", -1),
			"player_name": player_data.get("name", "Player " + str(p_id))
		}
		
		# Spawn via MultiplayerSpawner
		# This automatically replicates to all clients and calls _spawn_player_custom on them
		var _player_node = player_spawner.spawn(spawn_data)
		active_players.append(p_id)

@rpc("call_local", "reliable")
func update_ui_state(state: String) -> void:
	match state:
		"ready":
			ui_label.hide()
			game_over_menu.visible = false
		"game_over":
			game_over_menu.visible = true
			
			# Only host sees buttons, clients see waiting message
			if multiplayer.is_server():
				play_again_btn.visible = true
				quit_btn.visible = true
				if waiting_label:
					waiting_label.visible = false
				play_again_btn.grab_focus()
			else:
				play_again_btn.visible = false
				quit_btn.visible = false
				if waiting_label:
					waiting_label.visible = true

@rpc("call_local", "reliable")
func start_countdown() -> void:
	is_game_active = false
	ui_label.text = "READY?"
	ui_label.show()
	
	await get_tree().create_timer(1.0).timeout
	ui_label.text = "3"
	await get_tree().create_timer(1.0).timeout
	ui_label.text = "2"
	await get_tree().create_timer(1.0).timeout
	ui_label.text = "1"
	await get_tree().create_timer(1.0).timeout
	
	# 4. START GAME
	ui_label.text = "GO!"
	is_game_active = true
	
	# Play game start sound
	if not $MusicPlayer.playing:
		$MusicPlayer.play()

	# Unlock inputs
	if multiplayer.is_server():
		rpc("unlock_inputs")
	
	await get_tree().create_timer(1.0).timeout
	ui_label.hide()

@rpc("call_local", "reliable")
func unlock_inputs() -> void:
	get_tree().call_group("players", "set", "input_locked", false)
	get_tree().call_group("players", "start_round")

func _on_player_eliminated(id: int) -> void:
	if not is_game_active: return
	
	# Remove from active list
	active_players.erase(id)
	
	# CHECK WIN CONDITION
	if active_players.size() <= 1:
		end_round()

func end_round() -> void:
	if not multiplayer.is_server(): return
	
	# Stop spawning powerups during game over
	$PowerupSpawnTimer.stop()
	
	rpc("trigger_game_over", active_players)

@rpc("call_local", "reliable")
func trigger_game_over(final_players: Array) -> void:
	is_game_active = false
	get_tree().call_group("players", "set", "input_locked", true)
	
	var winner_text = "DRAW!"
	if final_players.size() == 1:
		winner_text = "PLAYER " + str(final_players[0]) + " WINS!"
		
	ui_label.text = winner_text
	ui_label.show()
	
	await get_tree().create_timer(2.0).timeout
	update_ui_state("game_over")

func _on_play_again_pressed() -> void:
	if multiplayer.is_server():
		start_new_round()

func _on_quit_pressed() -> void:
	get_tree().change_scene_to_file("res://UI/MainMenu/main_menu.tscn")

func spawn_random_powerup() -> void:
	if powerup_scenes.is_empty(): return
	
	var valid_cells = tile_map.get_used_cells()
	if valid_cells.is_empty(): return
	
	var random_cell = valid_cells.pick_random()
	var spawn_pos = tile_map.map_to_local(random_cell)
	
	var powerup_scene = powerup_scenes.pick_random()
	
	# Spawn via Object Spawner
	if object_spawner:
		object_spawner.spawn({
			"scene_path": powerup_scene.resource_path,
			"position": spawn_pos
		})

func _stop_rebound_sound_preload() -> void:
	if rebound_sound:
		rebound_sound.stop()

func play_rebound_sound(sound_position: Vector2) -> void:
	if rebound_sound and rebound_sound.stream:
		rebound_sound.position = sound_position
		if not rebound_sound.playing:
			rebound_sound.play()
