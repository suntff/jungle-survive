extends AudioStreamPlayer

var tracks = []

func _ready():
	randomize()
	load_tracks()
	finished.connect(_on_finished)
	play_random_track()

func load_tracks():
	var dir = DirAccess.open("res://assets/audio/seamless_loop/")
	if not dir:
		print("Directory not found")
		return
	dir.list_dir_begin()
	var file_name = dir.get_next()
	while file_name != "":
		if dir.current_is_dir():
			file_name = dir.get_next()
			continue
		if file_name.to_lower().ends_with(".ogg"):
			var path = "res://assets/audio/seamless_loop/"+file_name
			var audio = load(path)
			if audio:
				tracks.append(audio)
			else:
				print("Failed to load:", path)
		file_name = dir.get_next()
	dir.list_dir_end()
	print("Tracks loaded:", tracks.size())

func play_random_track():
	if tracks.size()==0:
		print("No tracks loaded")
		return
	stream = tracks[randi()%tracks.size()]
	play()

func _on_finished():
	play_random_track()
