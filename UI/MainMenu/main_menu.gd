extends Control

# PRELOAD the game world so it's ready to swap instantly
# Make sure this path matches exactly where you moved your World.tscn!
const WORLD_SCENE_PATH = "res://Levels/World/world.tscn"
const PLAYER_SELECTION_SCENE_PATH = "res://UI/PlayerSelection/player_selection.tscn"

@export var settings_menu_scene: PackedScene

func _ready() -> void:
	# Connect buttons dynamically (or do it via Editor Signals if you prefer)
	# Assuming your node structure is VBoxContainer -> Button
	# You might need to adjust paths like $VBoxContainer/PlayButton depending on your names
	
	# Let's assume you named the nodes "PlayButton" and "QuitButton" for clarity
	var play_btn = find_child("PlayButton", true, false)
	var online_btn = find_child("OnlineButton", true, false)
	var quit_btn = find_child("QuitButton", true, false)
	var settings_btn = find_child("SettingsButton", true, false)
	
	if play_btn: 
		play_btn.pressed.connect(_on_play_pressed)
		play_btn.focus_mode = Control.FOCUS_ALL
	if online_btn: 
		online_btn.pressed.connect(_on_online_pressed)
		online_btn.focus_mode = Control.FOCUS_ALL
	if quit_btn: 
		quit_btn.pressed.connect(_on_quit_pressed)
		quit_btn.focus_mode = Control.FOCUS_ALL
	if settings_btn: 
		settings_btn.pressed.connect(_on_settings_pressed)
		settings_btn.focus_mode = Control.FOCUS_ALL
	
	# Set initial focus for controller support
	call_deferred("_set_initial_focus")
	
	# Monitor input to switch between mouse and controller
	set_process_input(true)

func _on_play_pressed() -> void:
	# The Magic Line: Swaps the current scene for the Game World
	get_tree().change_scene_to_file(PLAYER_SELECTION_SCENE_PATH)

func _on_online_pressed() -> void:
	get_tree().change_scene_to_file("res://UI/OnlineMenu/online_menu.tscn")

func _on_quit_pressed() -> void:
	get_tree().quit()

func _on_settings_pressed() -> void:
	var settings_menu = settings_menu_scene.instantiate()
	add_child(settings_menu)

	# Hide the main menu title and buttons
	var vbox = find_child("VBoxContainer", true, false)
	if vbox:
		vbox.visible = false
	
	# Show the main menu again when settings is closed
	settings_menu.back_pressed.connect(_on_settings_closed)

func _on_settings_closed() -> void:
	# Show the main menu title and buttons again
	var vbox = find_child("VBoxContainer", true, false)
	if vbox:
		vbox.visible = true
	
	# Restore focus when returning from settings
	call_deferred("_set_initial_focus")

func _set_initial_focus() -> void:
	# Set focus on the first button for controller navigation
	var play_btn = find_child("PlayButton", true, false)
	if play_btn and play_btn.visible:
		play_btn.grab_focus()

func _input(event: InputEvent) -> void:
	# If controller input is detected, ensure focus is set
	if event is InputEventJoypadButton or event is InputEventJoypadMotion:
		if get_viewport().gui_get_focus_owner() == null:
			_set_initial_focus()
	# If mouse input is detected, release focus to allow mouse interaction
	elif event is InputEventMouseButton or event is InputEventMouseMotion:
		if get_viewport().gui_get_focus_owner() != null:
			# Only release focus if mouse actually moved (not just clicked)
			if event is InputEventMouseMotion:
				get_viewport().gui_release_focus()
