extends Control

signal back_pressed

@onready var res_option = $Panel/VBoxContainer/ResOptionButton
@onready var fullscreen_checkbox = $Panel/VBoxContainer/FullscreenCheckBox
@onready var master_slider = $Panel/VBoxContainer/MasterSlider
@onready var music_slider = $Panel/VBoxContainer/MusicSlider
@onready var sfx_slider = $Panel/VBoxContainer/SFXSlider

# Common resolutions to check against available screen size
const COMMON_RESOLUTIONS = [
	Vector2i(3840, 2160),  # 4K
	Vector2i(2560, 1440),  # 1440p
	Vector2i(1920, 1080),  # 1080p
	Vector2i(1680, 1050),  # WSXGA+
	Vector2i(1600, 900),   # HD+
	Vector2i(1440, 900),   # WXGA+
	Vector2i(1366, 768),   # WXGA
	Vector2i(1280, 720),   # 720p
	Vector2i(1152, 648),   # Custom
	Vector2i(1024, 768),   # XGA
	Vector2i(800, 600),    # SVGA
]

var available_resolutions: Array[Vector2i] = []

func _ready() -> void:
	populate_available_resolutions()
	add_resolutions()
	init_sliders()
	init_fullscreen_checkbox()
	setup_focus()
	
	# Connect Signals
	res_option.item_selected.connect(_on_resolution_selected)
	fullscreen_checkbox.toggled.connect(_on_fullscreen_toggled)
	master_slider.value_changed.connect(_on_master_volume_changed)
	music_slider.value_changed.connect(_on_music_volume_changed)
	sfx_slider.value_changed.connect(_on_sfx_volume_changed)
	$Panel/VBoxContainer/BackButton.pressed.connect(_on_back_pressed)
	
	# Set initial focus for controller support
	call_deferred("_set_initial_focus")
	
	# Monitor input to switch between mouse and controller
	set_process_input(true)

func populate_available_resolutions() -> void:
	# Get the primary screen size
	var screen_size = DisplayServer.screen_get_size(0)
	
	# Filter common resolutions to only include those that fit on the screen
	available_resolutions.clear()
	for res in COMMON_RESOLUTIONS:
		if res.x <= screen_size.x and res.y <= screen_size.y:
			available_resolutions.append(res)

func add_resolutions() -> void:
	# Add windowed resolutions only
	for res in available_resolutions:
		res_option.add_item("%dx%d" % [res.x, res.y])

func init_sliders() -> void:
	# Ensure sliders have correct min/max range (0-1) and small step for smooth sliding
	master_slider.min_value = 0.0
	master_slider.max_value = 1.0
	master_slider.step = 0.01
	music_slider.min_value = 0.0
	music_slider.max_value = 1.0
	music_slider.step = 0.01
	sfx_slider.min_value = 0.0
	sfx_slider.max_value = 1.0
	sfx_slider.step = 0.01
	
	# Get current volumes to set slider positions
	# Check if busses are muted - if so, set slider to 0, otherwise convert db to linear
	var master_db = AudioServer.get_bus_volume_db(0)
	var master_muted = AudioServer.is_bus_mute(0)
	master_slider.value = 0.0 if master_muted else db_to_linear(master_db)
	
	var music_bus_index = AudioServer.get_bus_index("Music")
	if music_bus_index >= 0:
		var music_db = AudioServer.get_bus_volume_db(music_bus_index)
		var music_muted = AudioServer.is_bus_mute(music_bus_index)
		music_slider.value = 0.0 if music_muted else db_to_linear(music_db)
	else:
		music_slider.value = 1.0  # Default to full volume if bus doesn't exist
	
	var sfx_bus_index = AudioServer.get_bus_index("SFX")
	if sfx_bus_index >= 0:
		var sfx_db = AudioServer.get_bus_volume_db(sfx_bus_index)
		var sfx_muted = AudioServer.is_bus_mute(sfx_bus_index)
		sfx_slider.value = 0.0 if sfx_muted else db_to_linear(sfx_db)
	else:
		sfx_slider.value = 1.0  # Default to full volume if bus doesn't exist

func init_fullscreen_checkbox() -> void:
	# Set checkbox state based on current window mode
	var current_mode = DisplayServer.window_get_mode()
	var is_fullscreen = current_mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN or current_mode == DisplayServer.WINDOW_MODE_FULLSCREEN
	fullscreen_checkbox.button_pressed = is_fullscreen

func _on_resolution_selected(index: int) -> void:
	# Only apply resolution if not in fullscreen mode
	if not fullscreen_checkbox.button_pressed:
		if index < available_resolutions.size():
			var selected_res = available_resolutions[index]
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			get_window().size = selected_res

func _on_fullscreen_toggled(button_pressed: bool) -> void:
	if button_pressed:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)
	else:
		# Return to windowed mode with the selected resolution
		var selected_index = res_option.selected
		if selected_index >= 0 and selected_index < available_resolutions.size():
			var selected_res = available_resolutions[selected_index]
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			get_window().size = selected_res

# --- VOLUME LOGIC ---
# AudioServer uses Decibels (db). Sliders use Linear (0 to 1).
# We must convert between them!

func _on_master_volume_changed(value: float) -> void:
	set_volume(0, value)

func _on_music_volume_changed(value: float) -> void:
	var bus_index = AudioServer.get_bus_index("Music")
	set_volume(bus_index, value)

func _on_sfx_volume_changed(value: float) -> void:
	var bus_index = AudioServer.get_bus_index("SFX")
	set_volume(bus_index, value)

func set_volume(bus_index: int, value: float) -> void:
	# If slider is 0, mute it completely (db doesn't go to true 0)
	if value <= 0.05:
		AudioServer.set_bus_mute(bus_index, true)
	else:
		AudioServer.set_bus_mute(bus_index, false)
		AudioServer.set_bus_volume_db(bus_index, linear_to_db(value))

func setup_focus() -> void:
	# Enable focus on all interactive elements for controller support
	res_option.focus_mode = Control.FOCUS_ALL
	fullscreen_checkbox.focus_mode = Control.FOCUS_ALL
	master_slider.focus_mode = Control.FOCUS_ALL
	music_slider.focus_mode = Control.FOCUS_ALL
	sfx_slider.focus_mode = Control.FOCUS_ALL
	$Panel/VBoxContainer/BackButton.focus_mode = Control.FOCUS_ALL

func _set_initial_focus() -> void:
	# Set focus on the first interactive element (resolution dropdown)
	if res_option.visible:
		res_option.grab_focus()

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

func _on_back_pressed() -> void:
	back_pressed.emit()
	queue_free() # Close the menu
