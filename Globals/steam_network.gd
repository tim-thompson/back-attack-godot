extends Node

# Signal when P2P handshake is complete or lobby is joined
signal lobby_created(lobby_id)
signal lobby_joined(lobby_id)
signal player_list_changed

# DEV MODE TOGGLE
# Set to false to use ENet (Localhost) for testing 2 instances on one machine.
# Set to true to use Real Steam P2P Networking.
var use_steam: bool = false 

var is_steam_running: bool = false
var lobby_id: int = 0
var steam_username: String = ""
var steam_id: int = 0

# Networking
var multiplayer_peer: MultiplayerPeer

func _ready() -> void:
	if use_steam:
		_initialize_steam()
	else:
		print("DEV MODE: Using Localhost Networking (ENet).")
		steam_username = "DevPlayer"

func _initialize_steam() -> void:
	# Check if Steam is available (GodotSteam is installed)
	if not ClassDB.class_exists("Steam"):
		printerr("GodotSteam not found! Please install the GDExtension.")
		return
		
	var init_response: Dictionary = Steam.steamInitEx(false, 480) # 480 is Spacewar (test app ID)
	if init_response['status'] > 0:
		print("Failed to initialize Steam: %s" % str(init_response))
		return
	
	is_steam_running = true
	steam_id = Steam.getSteamID()
	steam_username = Steam.getPersonaName()
	print("Steam initialized: %s (ID: %s)" % [steam_username, steam_id])
	
	# Connect Steam Signals
	Steam.lobby_created.connect(_on_lobby_created)
	Steam.lobby_joined.connect(_on_lobby_joined)
	Steam.lobby_invite.connect(_on_lobby_invite)
	Steam.lobby_match_list.connect(_on_lobby_match_list)
	Steam.p2p_session_request.connect(_on_p2p_session_request)
	Steam.p2p_session_connect_fail.connect(_on_p2p_session_connect_fail)

func _process(_delta: float) -> void:
	if is_steam_running:
		Steam.run_callbacks()

# --- HOSTING ---

func create_game() -> void:
	if use_steam:
		if not is_steam_running: return
		# Create a lobby: Public, Max 4 players
		Steam.createLobby(Steam.LOBBY_TYPE_PUBLIC, 4)
	else:
		# Dev Mode: Host ENet Server
		_create_host_peer()
		lobby_created.emit(0) # Fake lobby ID

func search_lobbies() -> void:
	if use_steam:
		if not is_steam_running: return
		print("Searching for lobbies...")
		Steam.addRequestLobbyListDistanceFilter(Steam.LOBBY_DISTANCE_FILTER_WORLDWIDE)
		Steam.addRequestLobbyListStringFilter("game", "BackAttack", Steam.LOBBY_COMPARISON_EQUAL)
		Steam.requestLobbyList()
	else:
		# Dev Mode: Just connect to localhost immediately
		print("Dev Mode: Joining localhost...")
		join_game(0)

func _on_lobby_match_list(lobbies: Array) -> void:
	print("Found %s lobbies" % lobbies.size())
	if lobbies.size() > 0:
		# Join the first one for now (Simple "Join Random")
		join_game(lobbies[0])
	else:
		print("No lobbies found.")

func _on_lobby_created(connect: int, created_lobby_id: int) -> void:
	if connect == 1:
		lobby_id = created_lobby_id
		print("Lobby Created: %s" % lobby_id)
		
		# Set Lobby Data
		Steam.setLobbyData(lobby_id, "name", steam_username + "'s Game")
		Steam.setLobbyData(lobby_id, "game", "BackAttack")
		
		# Setup Host Networking
		_create_host_peer()
		lobby_created.emit(lobby_id)
	else:
		printerr("Failed to create lobby")

func _create_host_peer() -> void:
	# Ensure any previous peer is cleaned up
	if multiplayer_peer:
		multiplayer_peer.close()
		
	if use_steam:
		multiplayer_peer = SteamMultiplayerPeer.new()
		var error = multiplayer_peer.create_host(0)
		if error == OK:
			multiplayer.multiplayer_peer = multiplayer_peer
			print("Hosting Steam multiplayer session...")
		else:
			printerr("Failed to create host peer! Error: %s" % error)
	else:
		multiplayer_peer = ENetMultiplayerPeer.new()
		var error = multiplayer_peer.create_server(7777, 4)
		if error == OK:
			multiplayer.multiplayer_peer = multiplayer_peer
			print("Hosting Localhost (ENet) session...")
		else:
			printerr("Failed to create ENet host! Error: %s" % error)

# --- JOINING ---

func join_game(target_lobby_id: int) -> void:
	if use_steam:
		print("Attempting to join lobby: %s" % target_lobby_id)
		Steam.joinLobby(target_lobby_id)
	else:
		# Dev Mode: Join Localhost
		_create_client_peer()
		lobby_joined.emit(0)

func _on_lobby_joined(target_lobby_id: int, _permissions: int, _locked: bool, response: int) -> void:
	if response == 1:
		lobby_id = target_lobby_id
		print("Joined Lobby: %s" % lobby_id)
		
		# CHECK IF WE ARE OWNER (HOST)
		var owner_id = Steam.getLobbyOwner(lobby_id)
		if owner_id == steam_id:
			print("I am the lobby owner. Already acting as Host.")
			# Do NOT create a client peer, we are already the host.
			# But we still emit the signal to change UI
			lobby_joined.emit(lobby_id)
		else:
			# We are a client joining someone else's lobby
			_create_client_peer()
			lobby_joined.emit(lobby_id)
	else:
		printerr("Failed to join lobby. Code: %s" % response)

func _create_client_peer() -> void:
	# Ensure any previous peer is cleaned up
	if multiplayer_peer:
		multiplayer_peer.close()
	
	if use_steam:
		multiplayer_peer = SteamMultiplayerPeer.new()
		var error = multiplayer_peer.create_client(lobby_id)
		if error == OK:
			multiplayer.multiplayer_peer = multiplayer_peer
			print("Client peer created. Connecting to host...")
		else:
			printerr("Failed to create client peer! Error: %s" % error)
	else:
		multiplayer_peer = ENetMultiplayerPeer.new()
		var error = multiplayer_peer.create_client("127.0.0.1", 7777)
		if error == OK:
			multiplayer.multiplayer_peer = multiplayer_peer
			print("Connecting to Localhost (ENet)...")
		else:
			printerr("Failed to create ENet client! Error: %s" % error)

# --- INVITES ---

func _on_lobby_invite(inviter: int, invite_lobby_id: int, game_id: int) -> void:
	print("Received invite from %s to lobby %s" % [inviter, invite_lobby_id])
	# Accept automatically or show UI? For now, let's just log it. 
	# To auto-join: join_game(invite_lobby_id)

# --- P2P HANDSHAKE ---

func _on_p2p_session_request(remote_id: int) -> void:
	# Accept P2P session from anyone (in a real game, validate against lobby members)
	Steam.acceptP2PSessionWithUser(remote_id)

func _on_p2p_session_connect_fail(remote_id: int, session_error: int) -> void:
	printerr("P2P connection failed with user %s. Error: %s" % [remote_id, session_error])

# --- HELPER ---
func open_invite_menu() -> void:
	if is_steam_running:
		Steam.activateGameOverlayInviteDialog(lobby_id)
