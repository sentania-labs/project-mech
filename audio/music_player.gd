class_name MechMusic
extends Node

const DIRECTORY := "res://audio/music"
const FADE_SECONDS := 1.8
const LEVEL_DB := -12.0
# Check the longer battle prefix first.
const STATES := ["battle_intense", "battle", "menu", "victory", "defeat"]

var output_enabled := true
var state := ""
var track_path := ""
var _tracks: Dictionary = {}
var _next: Dictionary = {}
var _players: Dictionary = {}  # Path -> {player, gain}


func _ready() -> void:
	for file in ResourceLoader.list_directory(DIRECTORY):
		if file.get_extension().to_lower() not in ["wav", "ogg", "mp3"]:
			continue
		var stem := file.get_basename()
		for key in STATES:
			if stem == key or stem.begins_with(key + "_"):
				if not _tracks.has(key):
					_tracks[key] = []
				_tracks[key].append(file)
				break
	for key in _tracks:
		var files: Array = _tracks[key]
		files.sort()
		var real_tracks := files.filter(func(file: String) -> bool: return not "_placeholder" in file)
		_tracks[key] = files if real_tracks.is_empty() else real_tracks
	set_process(false)


func set_state(next: String) -> void:
	if state == next:
		return
	state = next
	var key := next
	if key == "battle_intense" and not _tracks.has(key):
		key = "battle"
	var files: Array = _tracks.get(key, [])
	if files.is_empty():
		track_path = ""
		set_process(not _players.is_empty())
		return
	if track_path.get_file() in files:
		return
	var index := int(_next.get(key, 0)) % files.size()
	_next[key] = index + 1
	track_path = DIRECTORY.path_join(files[index])
	if not output_enabled:
		return
	if not _players.has(track_path):
		var stream := (load(track_path) as AudioStream).duplicate() as AudioStream
		if stream is AudioStreamWAV:
			stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
			stream.loop_begin = 0
			stream.loop_end = int(round(stream.get_length() * stream.mix_rate))
		elif stream is AudioStreamOggVorbis or stream is AudioStreamMP3:
			stream.loop = true
		var player := AudioStreamPlayer.new()
		player.bus = &"Music"
		player.stream = stream
		player.volume_db = -80.0
		add_child(player)
		player.play()
		_players[track_path] = {"player": player, "gain": 0.0}
	set_process(true)


func _process(delta: float) -> void:
	var fading := false
	for path in _players.keys():
		var deck: Dictionary = _players[path]
		var target := 1.0 if path == track_path else 0.0
		deck.gain = move_toward(deck.gain, target, delta / FADE_SECONDS)
		if deck.gain == 0.0 and target == 0.0:
			deck.player.stop()
			deck.player.queue_free()
			_players.erase(path)
		else:
			deck.player.volume_db = LEVEL_DB + linear_to_db(maxf(deck.gain, 0.0001))
			fading = fading or deck.gain != target
	set_process(fading)
