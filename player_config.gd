extends Node

# Stores an array of dictionaries
# For Local: { "type": "human", "device_id": 0, "peer_id": 1 }
# For Online: { "type": "human", "steam_id": 12345, "peer_id": 12345, "name": "PlayerName" }
var players = [] 

# Add a helper to get player by peer_id
func get_player_by_peer(peer_id: int) -> Dictionary:
	for p in players:
		if p.get("peer_id") == peer_id:
			return p
	return {}
