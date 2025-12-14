extends Node

# Signal when P2P handshake is complete or lobby is joined
signal lobby_created(lobby_id)
signal lobby_joined(lobby_id)
signal player_list_changed
signal friends_list_updated(friends_list)

# DEV MODE TOGGLE
# Set to false to use ENet (Localhost) for testing 2 instances on one machine.
# Set to true to use Real Steam P2P Networking.
var use_steam: bool = true 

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

func _create_steam_appid_file() -> void:
	# Only create the file in exported builds, not in the editor
	if OS.has_feature("editor"):
		return
	
	# Get the executable directory path
	var exe_path = OS.get_executable_path()
	if exe_path.is_empty():
		printerr("Could not determine executable path for steam_appid.txt")
		return
		
	var exe_dir = exe_path.get_base_dir()
	var appid_file_path = exe_dir.path_join("steam_appid.txt")
	
	# Check if file already exists
	if FileAccess.file_exists(appid_file_path):
		return
	
	# Create the file with the app ID (480 is Spacewar test app ID)
	var file = FileAccess.open(appid_file_path, FileAccess.WRITE)
	if file:
		file.store_string("480")
		file.close()
		print("Created steam_appid.txt at: %s" % appid_file_path)
	else:
		printerr("Failed to create steam_appid.txt at: %s" % appid_file_path)

func _initialize_steam() -> void:
	# Check if Steam is available (GodotSteam is installed)
	if not ClassDB.class_exists("Steam"):
		printerr("GodotSteam not found! Please install the GDExtension.")
		printerr("Make sure the GDExtension DLLs are included in your export.")
		return
	
	# Ensure steam_appid.txt exists in the executable directory (required for exported builds)
	_create_steam_appid_file()
		
	print("Initializing Steam...")
	var init_response: Dictionary = Steam.steamInitEx(false, 480) # 480 is Spacewar (test app ID)
	if init_response['status'] > 0:
		printerr("Failed to initialize Steam: %s" % str(init_response))
		printerr("Make sure:")
		printerr("  1. Steam is running")
		printerr("  2. steam_appid.txt exists in the executable directory")
		printerr("  3. Steam API DLLs (steam_api64.dll) are in the executable directory")
		return
	
	is_steam_running = true
	steam_id = Steam.getSteamID()
	steam_username = Steam.getPersonaName()
	print("Steam initialized successfully: %s (ID: %s)" % [steam_username, steam_id])
	
	# Check if overlay is available (note: overlay doesn't work in editor)
	if OS.has_feature("editor"):
		print("NOTE: Steam overlay does not work in the editor. It will work in exported builds.")
	else:
		var overlay_enabled = Steam.isOverlayEnabled()
		print("Steam overlay enabled: %s" % overlay_enabled)
		if not overlay_enabled:
			print("WARNING: Steam overlay is disabled. Enable it in Steam Settings > In-Game")
	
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

# --- FRIENDS LIST ---

func get_friends_list() -> Array:
	# Returns an array of friend dictionaries: { "steam_id": int, "name": String, "state": int }
	if not is_steam_running:
		return []
	
	var friends = []
	var friend_count = Steam.getFriendCount(Steam.FRIEND_FLAG_IMMEDIATE)
	
	for i in range(friend_count):
		var friend_id = Steam.getFriendByIndex(i, Steam.FRIEND_FLAG_IMMEDIATE)
		var friend_name = Steam.getFriendPersonaName(friend_id)
		var friend_state = Steam.getFriendPersonaState(friend_id)
		
		# Only show friends who are online/away/busy (not offline)
		if friend_state != Steam.PERSONA_STATE_OFFLINE:
			friends.append({
				"steam_id": friend_id,
				"name": friend_name,
				"state": friend_state
			})
	
	return friends

func invite_friend_to_lobby(friend_steam_id: int) -> void:
	if not is_steam_running:
		printerr("Cannot invite friend: Steam is not running!")
		return
	
	if lobby_id == 0:
		printerr("Cannot invite friend: No active lobby!")
		return
	
	print("Inviting friend %s to lobby %s" % [friend_steam_id, lobby_id])
	
	# Try inviteUserToGame - this sends a game invite with connection info
	# The connection string format: "lobby_id:XXXXX" or just the lobby ID as string
	var connect_string = "lobby:" + str(lobby_id)
	
	# Check if the function exists
	if Steam.has_method("inviteUserToGame"):
		var result = Steam.inviteUserToGame(friend_steam_id, connect_string)
		if result:
			print("Invite sent successfully to friend via inviteUserToGame")
		else:
			printerr("Failed to send invite via inviteUserToGame")
	else:
		printerr("inviteUserToGame function not available in GodotSteam!")
		printerr("Your GodotSteam version might be outdated or missing Friends API.")

# --- HELPER ---
func open_invite_menu() -> void:
	print("=== Invite Menu Debug ===")
	print("Steam running: %s" % is_steam_running)
	print("Lobby ID: %s" % lobby_id)
	print("Steam username: %s" % steam_username)
	
	if not is_steam_running:
		printerr("Cannot open invite menu: Steam is not running!")
		return
	
	if lobby_id == 0:
		printerr("Cannot open invite menu: No active lobby! (lobby_id is 0)")
		printerr("Make sure you've created or joined a lobby first.")
		printerr("Try creating a new game or joining an existing one.")
		return
	
	# Check if overlay is available
	if not OS.has_feature("editor"):
		var overlay_enabled = Steam.isOverlayEnabled()
		if not overlay_enabled:
			printerr("WARNING: Steam overlay is disabled!")
			printerr("Please enable it in: Steam > Settings > In-Game > Enable Steam Overlay")
			# Try to open overlay anyway, sometimes it still works
		else:
			print("Steam overlay is enabled")
	
	print("Attempting to open invite dialog for lobby: %s" % lobby_id)
	Steam.activateGameOverlayInviteDialog(lobby_id)
	print("✓ Invite dialog call completed")
	print("If you don't see the invite dialog:")
	print("  1. Try pressing Shift+Tab to open the Steam overlay manually")
	print("  2. Make sure Steam overlay is enabled in Steam Settings > In-Game")
	print("  3. Check that you're in a valid lobby (lobby_id: %s)" % lobby_id)
	print("  4. Restart Steam if the overlay still doesn't work")

func open_steam_overlay() -> void:
	if not is_steam_running:
		printerr("Cannot open Steam overlay: Steam is not running!")
		return
	
	if OS.has_feature("editor"):
		printerr("Steam overlay does not work in the editor. Export the game to test overlay functionality.")
		return
	
	var overlay_enabled = Steam.isOverlayEnabled()
	if not overlay_enabled:
		printerr("WARNING: Steam overlay is disabled!")
		printerr("Please enable it in: Steam > Settings > In-Game > Enable Steam Overlay")
	
	print("Opening Steam overlay...")
	Steam.activateGameOverlay("")
	print("✓ Steam overlay call completed")
	print("If you don't see the overlay:")
	print("  1. Make sure Steam overlay is enabled in Steam Settings > In-Game")
	print("  2. Try pressing Shift+Tab manually")
	print("  3. Check if other games can open the overlay")
	print("  4. Restart Steam if needed")
