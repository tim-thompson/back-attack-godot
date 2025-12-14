extends Control

var players_joined = []
var player_labels = []

func _ready():
	player_labels.append($Panel/VBoxContainer/PlayersContainer/Player1Label)
	player_labels.append($Panel/VBoxContainer/PlayersContainer/Player2Label)
	player_labels.append($Panel/VBoxContainer/PlayersContainer/Player3Label)
	player_labels.append($Panel/VBoxContainer/PlayersContainer/Player4Label)
	update_player_labels()

const MAX_PLAYERS: int = 4

func _input(event: InputEvent) -> void:
	if not event is InputEventJoypadButton or not event.pressed:
		return
	
	var player_idx = event.device
	
	if event.button_index == JOY_BUTTON_A:
		if not players_joined.has(player_idx) and players_joined.size() < MAX_PLAYERS:
			players_joined.append(player_idx)
			update_player_labels()
			print("Player %s joined" % (player_idx + 1))
	elif event.button_index == JOY_BUTTON_START:
		if players_joined.size() > 0 and players_joined[0] == player_idx:
			print("Player 1 pressed start, starting game...")
			_setup_player_config()
			get_tree().change_scene_to_file("res://Levels/World/world.tscn")

func _setup_player_config() -> void:
	PlayerConfig.players.clear()
	for i in range(MAX_PLAYERS):
		if i < players_joined.size():
			PlayerConfig.players.append({"type": "human", "device_id": players_joined[i]})
		else:
			PlayerConfig.players.append({"type": "ai", "device_id": -1})


func update_player_labels() -> void:
	for i in range(MAX_PLAYERS):
		if i < players_joined.size():
			player_labels[i].text = "Player %d: Ready" % (players_joined[i] + 1)
		else:
			player_labels[i].text = "Player %d: Not Ready" % (i + 1)
