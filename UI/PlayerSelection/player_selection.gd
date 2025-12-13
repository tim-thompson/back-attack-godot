extends Control

var players_joined = []
var player_labels = []

func _ready():
	player_labels.append($Panel/VBoxContainer/PlayersContainer/Player1Label)
	player_labels.append($Panel/VBoxContainer/PlayersContainer/Player2Label)
	player_labels.append($Panel/VBoxContainer/PlayersContainer/Player3Label)
	player_labels.append($Panel/VBoxContainer/PlayersContainer/Player4Label)
	update_player_labels()

func _input(event):
	if event is InputEventJoypadButton and event.pressed:
		var player_idx = event.device
		# Check if the 'A' button (or cross on PlayStation, B on Xbox) is pressed
		if event.button_index == JOY_BUTTON_A:
			if not players_joined.has(player_idx):
				if players_joined.size() < 4:
					players_joined.append(player_idx)
					update_player_labels()
					print("Player %s joined" % (player_idx + 1))
		elif event.button_index == JOY_BUTTON_START:
			if players_joined.size() > 0 and players_joined[0] == player_idx:
				# Player 1 pressed start, proceed to game
				print("Player 1 pressed start, starting game...")
				
				# Populate PlayerConfig with joined players and AI players
				PlayerConfig.players.clear()
				for i in range(4):
					if i < players_joined.size():
						PlayerConfig.players.append({"type": "human", "device_id": players_joined[i]})
					else:
						PlayerConfig.players.append({"type": "ai", "device_id": -1}) # -1 for AI players
				
				get_tree().change_scene_to_file("res://Levels/World/world.tscn")


func update_player_labels():
	for i in range(4):
		if i < players_joined.size():
			player_labels[i].text = "Player %d: Ready" % (players_joined[i] + 1)
		else:
			player_labels[i].text = "Player %d: Not Ready" % (i + 1)
