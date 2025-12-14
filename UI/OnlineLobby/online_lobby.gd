extends Control

@onready var player_list = $Panel/VBoxContainer/PlayerList
@onready var start_button = $Panel/VBoxContainer/StartButton
@onready var invite_button = $Panel/VBoxContainer/InviteButton
@onready var title_label = $Panel/VBoxContainer/TitleLabel
@onready var friends_panel = $FriendsPanel
@onready var friends_list = $FriendsPanel/VBoxContainer/FriendsList
@onready var friends_close_button = $FriendsPanel/VBoxContainer/CloseButton

var players_ready = {}

func _ready() -> void:
	start_button.pressed.connect(_on_start_pressed)
	invite_button.pressed.connect(_on_invite_pressed)
	friends_close_button.pressed.connect(_on_close_friends_pressed)
	
	# Connect Multiplayer Signals
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	
	# Hide friends panel initially
	if friends_panel:
		friends_panel.visible = false
	
	# Clear previous player data when entering lobby
	PlayerConfig.players.clear()
	
	# Initial Setup
	if multiplayer.is_server():
		start_button.visible = true
		start_button.disabled = false 
		title_label.text = "LOBBY (HOST)"
		_register_self()
	else:
		start_button.visible = false
		title_label.text = "LOBBY (CLIENT)"
		# If we are already connected (joined via invite), register self
		if multiplayer.multiplayer_peer and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
			_register_self()
		else:
			print("Client not yet connected to server...")

func _on_invite_pressed() -> void:
	_show_friends_list()

func _on_close_friends_pressed() -> void:
	if friends_panel:
		friends_panel.visible = false

func _show_friends_list() -> void:
	if not friends_panel:
		printerr("Friends panel not found!")
		return
	
	# Only host can invite
	if not multiplayer.is_server():
		print("Only the host can invite friends")
		return
	
	# Clear existing friends list
	for child in friends_list.get_children():
		child.queue_free()
	
	# Get friends from Steam
	var friends = SteamNetwork.get_friends_list()
	
	if friends.is_empty():
		var no_friends_label = Label.new()
		no_friends_label.text = "No online friends found"
		no_friends_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		friends_list.add_child(no_friends_label)
	else:
		for friend in friends:
			var friend_container = HBoxContainer.new()
			
			var friend_label = Label.new()
			friend_label.text = friend["name"]
			friend_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			friend_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			friend_container.add_child(friend_label)
			
			var invite_btn = Button.new()
			invite_btn.text = "Invite"
			invite_btn.pressed.connect(_on_invite_friend.bind(friend["steam_id"]))
			friend_container.add_child(invite_btn)
			
			friends_list.add_child(friend_container)
	
	# Show the panel
	friends_panel.visible = true

func _on_invite_friend(friend_steam_id: int) -> void:
	SteamNetwork.invite_friend_to_lobby(friend_steam_id)
	print("Invited friend with Steam ID: %s" % friend_steam_id)

func _on_start_pressed() -> void:
	# Tell everyone to start the game
	rpc("start_game")

@rpc("any_peer", "call_local", "reliable")
func start_game() -> void:
	# Transition to the Game World
	# Note: In a real project, we'd use a MultiplayerSpawner for the world, 
	# but for simplicity we'll just switch scenes simultaneously.
	get_tree().change_scene_to_file("res://Levels/World/world.tscn")

# --- PLAYER REGISTRATION ---

func _register_self() -> void:
	var my_info = {
		"name": SteamNetwork.steam_username,
		"steam_id": SteamNetwork.steam_id,
		"peer_id": multiplayer.get_unique_id()
	}
	# Register myself locally
	_add_player_to_list(my_info)
	# Tell others about me
	rpc("register_player", my_info)

func _on_peer_connected(id: int) -> void:
	print("Peer connected: %s" % id)
	# If I am the host, I should send the current player list to the new guy?
	# Or let them register themselves first.
	pass

func _on_connected_to_server() -> void:
	print("Connected to server!")
	_register_self()

func _on_peer_disconnected(id: int) -> void:
	print("Peer disconnected: %s" % id)
	_remove_player_from_list(id)

@rpc("any_peer", "reliable")
func register_player(info: Dictionary) -> void:
	var sender_id = multiplayer.get_remote_sender_id()
	# Verify the info matches the sender? (Skip for now)
	
	print("Player registered: %s" % info["name"])
	
	# Store in PlayerConfig so the game knows about them
	_add_player_to_list(info)
	
	# If I am the host, I should ensure this new player knows about everyone else
	# AND ensure everyone else knows about the new player
	if multiplayer.is_server():
		# 1. Send existing players TO the new player
		for p in PlayerConfig.players:
			if p.get("peer_id") != sender_id:
				rpc_id(sender_id, "register_player", p)
		
		# 2. Send the new player TO existing players
		for p in PlayerConfig.players:
			var pid = p.get("peer_id")
			if pid != sender_id and pid != 1: # Don't send to self (Host) or back to sender
				rpc_id(pid, "register_player", info)

func _add_player_to_list(info: Dictionary) -> void:
	# Check if already exists
	for p in PlayerConfig.players:
		if p.get("peer_id") == info["peer_id"]:
			return
			
	# Add to PlayerConfig
	# Adapt format to match PlayerConfig expectations
	var player_data = {
		"type": "human",
		"peer_id": info["peer_id"],
		"steam_id": info["steam_id"],
		"name": info["name"],
		"device_id": -1 # Not a local device
	}
	
	PlayerConfig.players.append(player_data)
	_update_ui()

func _remove_player_from_list(peer_id: int) -> void:
	var to_remove = -1
	for i in range(PlayerConfig.players.size()):
		if PlayerConfig.players[i].get("peer_id") == peer_id:
			to_remove = i
			break
	
	if to_remove != -1:
		PlayerConfig.players.remove_at(to_remove)
		_update_ui()

func _update_ui() -> void:
	# Clear list
	for child in player_list.get_children():
		child.queue_free()
	
	# Rebuild list
	for p in PlayerConfig.players:
		var label = Label.new()
		label.text = p.get("name", "Unknown")
		player_list.add_child(label)

