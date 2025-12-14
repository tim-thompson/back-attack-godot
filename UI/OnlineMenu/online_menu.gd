extends Control

@onready var host_btn = $VBoxContainer/HostButton
@onready var join_btn = $VBoxContainer/JoinButton
@onready var back_btn = $VBoxContainer/BackButton
@onready var status_label = $StatusLabel

func _ready() -> void:
	host_btn.pressed.connect(_on_host_pressed)
	join_btn.pressed.connect(_on_join_pressed)
	back_btn.pressed.connect(_on_back_pressed)
	
	# Connect to SteamNetwork signals
	SteamNetwork.lobby_created.connect(_on_lobby_created)
	SteamNetwork.lobby_joined.connect(_on_lobby_joined)
	
	# Check if we are already in a lobby (e.g. joined via invite before launching game)
	if SteamNetwork.lobby_id > 0:
		_on_lobby_joined(SteamNetwork.lobby_id)

func _on_host_pressed() -> void:
	status_label.text = "Creating Lobby..."
	host_btn.disabled = true
	join_btn.disabled = true
	SteamNetwork.create_game()

func _on_join_pressed() -> void:
	status_label.text = "Searching for Lobbies..."
	host_btn.disabled = true
	join_btn.disabled = true
	SteamNetwork.search_lobbies()

func _on_back_pressed() -> void:
	get_tree().change_scene_to_file("res://UI/MainMenu/main_menu.tscn")

func _on_lobby_created(lobby_id: int) -> void:
	status_label.text = "Lobby Created!"
	_go_to_lobby()

func _on_lobby_joined(lobby_id: int) -> void:
	status_label.text = "Joined Lobby!"
	_go_to_lobby()

func _go_to_lobby() -> void:
	# Transition to the Lobby Screen (Game Setup)
	# Safely access the tree
	if is_inside_tree():
		get_tree().change_scene_to_file("res://UI/OnlineLobby/online_lobby.tscn")
	else:
		# If for some reason we aren't in the tree (weird race condition), 
		# defer the call until we are processing
		call_deferred("_go_to_lobby_deferred")

func _go_to_lobby_deferred() -> void:
	# Check if we are inside the tree before accessing get_tree()
	if is_inside_tree():
		get_tree().change_scene_to_file("res://UI/OnlineLobby/online_lobby.tscn")
	else:
		# If still not in tree, wait a frame? Or just giving up.
		# This usually means the node is being deleted or not yet added.
		print("Attempted to go to lobby but node is not in tree.")
