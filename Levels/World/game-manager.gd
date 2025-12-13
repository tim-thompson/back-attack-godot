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

# STATE
var active_players: Array = []
var is_game_active: bool = false

func _ready() -> void:
	# Connect UI buttons
	if play_again_btn:
		play_again_btn.pressed.connect(_on_play_again_pressed)
	if quit_btn:
		quit_btn.pressed.connect(_on_quit_pressed)

	# Preload rebound sound to prevent audio hitching
	if rebound_sound and rebound_sound.stream:
		rebound_sound.play()
		call_deferred("_stop_rebound_sound_preload")
	
	# Start the loop immediately when the game runs
	start_new_round()
	$PowerupSpawnTimer.timeout.connect(spawn_random_powerup)

func _input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		print("Back to menu")
		# Go back to menu
		get_tree().change_scene_to_file("res://UI/MainMenu/main_menu.tscn")

func start_new_round() -> void:
	# 0. UI CLEANUP
	ui_label.hide()
	game_over_menu.visible = false
	
	# 1. CLEANUP: Remove old players if any exist
	get_tree().call_group("players", "queue_free")
	active_players.clear()
	
	# 1.5. CLEANUP: Remove all powerups & Reset Timer
	for child in get_children():
		if child is Powerup:
			child.queue_free()
	
	$PowerupSpawnTimer.stop()
	$PowerupSpawnTimer.start()
	
	# 2. SPAWN PLAYERS
	var markers = spawns.get_children()
	
	for i in range(PlayerConfig.players.size()): # Iterate based on configured players
		var player_data = PlayerConfig.players[i]
		var marker = markers[i]
		var p_id = i + 1
		
		var player
		if player_data.type == "human":
			player = player_scene.instantiate()
			player.device_id = player_data.device_id
			# Set input for human players
			player.input_locked = true # Lock initially, unlocked after countdown
		elif player_data.type == "ai":
			# For now, AI players will also use the same player scene, but without input. 
			# We will implement actual AI logic later.
			player = player_scene.instantiate()
			player.is_ai = true # Custom property to identify AI players
			player.input_locked = true # AI players are also locked initially
			print("Spawning AI player %d" % p_id)
		
		player.position = marker.position
		
		# Set Up Player Data
		player.player_id = p_id
		player.current_direction = Vector2.from_angle(marker.rotation).round() # Use Marker rotation!
		player.tile_map = tile_map # Give them the map reference
		player.add_to_group("players") # Add to group for easy cleanup
		
		# Connect Signal
		player.player_eliminated.connect(_on_player_eliminated)
		
		add_child(player)
		active_players.append(p_id)

	# 3. COUNTDOWN SEQUENCE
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
	
	# Play game start sound if not already playing
	if not $MusicPlayer.playing:
		$MusicPlayer.play()

	# Unlock all players
	get_tree().call_group("players", "set", "input_locked", false)
	get_tree().call_group("players", "start_round") # Calls the function we just made
	
	# Hide text after a moment
	await get_tree().create_timer(1.0).timeout
	ui_label.hide()

func _on_player_eliminated(id: int) -> void:
	if not is_game_active: return
	
	# Remove from active list
	active_players.erase(id)
	
	# CHECK WIN CONDITION
	if active_players.size() <= 1:
		end_round()

func end_round() -> void:
	is_game_active = false
	
	# Lock inputs immediately to prevent accidental actions during menu
	get_tree().call_group("players", "set", "input_locked", true)
	
	var winner_text = "DRAW!"
	if active_players.size() == 1:
		winner_text = "PLAYER " + str(active_players[0]) + " WINS!"
		
	ui_label.text = winner_text
	ui_label.show()
	
	# Show Game Over Menu after a delay
	await get_tree().create_timer(2.0).timeout
	game_over_menu.visible = true
	play_again_btn.grab_focus()

func _on_play_again_pressed() -> void:
	start_new_round()

func _on_quit_pressed() -> void:
	get_tree().change_scene_to_file("res://UI/MainMenu/main_menu.tscn")

func spawn_random_powerup() -> void:
	if powerup_scenes.is_empty(): return
	
	# 1. Get all used cells (track positions)
	# This gives us an array of Vector2i coordinates where tiles exist
	var valid_cells = tile_map.get_used_cells()
	
	if valid_cells.is_empty(): return
	
	# 2. Pick a random cell
	var random_cell = valid_cells.pick_random()
	
	# 3. Convert grid coord to world position (center of tile)
	var spawn_pos = tile_map.map_to_local(random_cell)
	
	# 4. Spawn it
	var powerup_scene = powerup_scenes.pick_random()
	var powerup = powerup_scene.instantiate()
	powerup.position = spawn_pos
	add_child(powerup)

func _stop_rebound_sound_preload() -> void:
	if rebound_sound:
		rebound_sound.stop()

func play_rebound_sound(sound_position: Vector2) -> void:
	# Play rebound sound at world level to avoid duplicate playback (preloaded in _ready)
	if rebound_sound and rebound_sound.stream:
		rebound_sound.position = sound_position
		if not rebound_sound.playing:
			rebound_sound.play()
