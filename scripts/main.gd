extends Node2D

const DIFFICULTY_NAMES := ["VERY EASY", "EASY", "NORMAL", "HARD", "EXPERT"]
const DIFFICULTY_DETAILS := [
    "Few spikes, frequent coins and plenty of time to react.",
    "Light pressure, extra coins and a forgiving pace.",
    "Balanced mix of coins and hazards.",
    "Frequent spikes, longer hazard windows and fewer coins.",
    "Dense hazards, scarce coins and very little room for mistakes."
]

@onready var ui: CanvasLayer = $UI
@onready var background: ParallaxBackground = $ParallaxBackground
@onready var menu: Control = $UI/Menu
@onready var game: Node2D = $Game
@onready var player: CharacterBody2D = $Game/Player
@onready var start_btn: Button = $UI/Menu/StartButton
@onready var difficulty_btn: Button = $UI/Menu/DifficultyButton
@onready var leaderboard_btn: Button = $UI/Menu/LeaderboardButton
@onready var exit_btn: Button = $UI/Menu/EndButton
@onready var game_over_label: Label = $UI/GameOverLabel
@onready var health_bar: CanvasLayer = $UI/HealthBar
@onready var volume_slider: HSlider = $UI/VolumeSlider
@onready var click_sound: AudioStreamPlayer2D = $Audio/Sounds/ClickSound
@onready var game_over_sound: AudioStreamPlayer2D = $Audio/Sounds/GameOverSound
@onready var audio_root: Node = $Audio

var _difficulty_level := 3
var _master_volume_db := -3.0
var _save_records_enabled := true
var _records: Array = []
var _last_run: Dictionary = {}
var _game_over_sequence := false
var _game_running := false
var _ui_font: Font
var _difficulty_overlay: Control
var _leaderboard_overlay: Control
var _pause_overlay: Control
var _leaderboard_list: VBoxContainer
var _record_toggle_button: Button
var _difficulty_buttons: Array[Button] = []
var _pause_buttons: Array[Button] = []
var _difficulty_back_button: Button
var _leaderboard_back_button: Button

func _ready() -> void:
    # Main handles pause input while the game world remains explicitly pausable.
    process_mode = Node.PROCESS_MODE_ALWAYS
    ui.process_mode = Node.PROCESS_MODE_ALWAYS
    menu.mouse_filter = Control.MOUSE_FILTER_IGNORE
    background.process_mode = Node.PROCESS_MODE_PAUSABLE
    game.process_mode = Node.PROCESS_MODE_PAUSABLE
    audio_root.process_mode = Node.PROCESS_MODE_PAUSABLE
    _ui_font = load("res://assets/fonts/TinyAndChunkyRegular-m2Dz5.ttf")

    _load_saved_data()
    _build_audio_controls()
    volume_slider.value_changed.connect(_on_master_volume_changed)
    volume_slider.process_mode = Node.PROCESS_MODE_ALWAYS
    volume_slider.visible = true
    ui.move_child(volume_slider, ui.get_child_count() - 1)
    start_btn.pressed.connect(_start_game)
    difficulty_btn.pressed.connect(_open_difficulty_menu)
    leaderboard_btn.pressed.connect(_open_leaderboard)
    exit_btn.pressed.connect(_exit_game)
    _style_button(start_btn, true)
    _style_button(difficulty_btn)
    _style_button(leaderboard_btn)
    _style_button(exit_btn)
    _update_difficulty_button()
    player.died.connect(_on_player_died)
    $Game/SpawnController.set_difficulty(_difficulty_level)
    _build_popups()
    _show_menu()

func _build_popups() -> void:
    # Create all modal windows before _show_menu() accesses their visibility.
    _build_difficulty_popup()
    _build_leaderboard_popup()
    _build_pause_popup()

func _input(event: InputEvent) -> void:
    if _handle_button_navigation(event):
        get_viewport().set_input_as_handled()
        return

    if not event.is_action_pressed("ui_cancel"):
        return
    if _difficulty_overlay != null and _difficulty_overlay.visible:
        _close_difficulty_popup()
        get_viewport().set_input_as_handled()
    elif _leaderboard_overlay != null and _leaderboard_overlay.visible:
        _close_leaderboard()
        get_viewport().set_input_as_handled()
    elif game_over_label.visible:
        # Allow the result screen to be dismissed immediately. _show_menu()
        # also invalidates the pending result flow so it cannot hide a new run.
        click_sound.play()
        _show_menu()
        get_viewport().set_input_as_handled()
    elif _game_running:
        if get_tree().paused:
            _resume_game()
        else:
            _pause_game()
        get_viewport().set_input_as_handled()

func _get_active_buttons() -> Array[Button]:
    var buttons: Array[Button] = []
    if _difficulty_overlay != null and _difficulty_overlay.visible:
        buttons.append_array(_difficulty_buttons)
        if is_instance_valid(_difficulty_back_button):
            buttons.append(_difficulty_back_button)
    elif _leaderboard_overlay != null and _leaderboard_overlay.visible:
        if is_instance_valid(_record_toggle_button):
            buttons.append(_record_toggle_button)
        if is_instance_valid(_leaderboard_back_button):
            buttons.append(_leaderboard_back_button)
    elif _pause_overlay != null and _pause_overlay.visible:
        buttons.append_array(_pause_buttons)
    elif menu.visible:
        buttons = [start_btn, difficulty_btn, leaderboard_btn, exit_btn]

    var visible_buttons: Array[Button] = []
    for button in buttons:
        if is_instance_valid(button) and button.is_visible_in_tree() and not button.disabled:
            visible_buttons.append(button)
    return visible_buttons

func _focus_first_active_button() -> void:
    var buttons := _get_active_buttons()
    if not buttons.is_empty():
        buttons[0].grab_focus()

func _handle_button_navigation(event: InputEvent) -> bool:
    var buttons := _get_active_buttons()
    if buttons.is_empty() or not event.is_pressed():
        return false
    if event is InputEventKey and (event as InputEventKey).echo:
        return false

    var direction := 0
    if event.is_action_pressed("ui_down") or event.is_action_pressed("ui_right") or event.is_action_pressed("ui_focus_next"):
        direction = 1
    elif event.is_action_pressed("ui_up") or event.is_action_pressed("ui_left") or event.is_action_pressed("ui_focus_prev"):
        direction = -1
    if direction == 0:
        return false

    var focused := get_viewport().gui_get_focus_owner()
    var current_index := -1
    if focused is Button:
        current_index = buttons.find(focused as Button)

    var next_index := 0 if direction > 0 else buttons.size() - 1
    if current_index >= 0:
        next_index = posmod(current_index + direction, buttons.size())
    buttons[next_index].grab_focus()
    return true

func _load_saved_data() -> void:
    var saved_state: Dictionary = DatabaseManager.load_state()
    _difficulty_level = clampi(int(saved_state.get("difficulty", 3)), 1, 5)
    _master_volume_db = clampf(float(saved_state.get("master_db", -3.0)), -24.0, 0.0)
    _save_records_enabled = bool(saved_state.get("save_records", true))
    _last_run = saved_state.get("last_run", {})
    _records = DatabaseManager.get_top_records(5)

    if not DatabaseManager.is_available():
        push_warning("Persistent storage is unavailable. Check that the user data directory is writable.")


func _save_data() -> void:
    if not DatabaseManager.save_settings(_difficulty_level, _master_volume_db, _save_records_enabled):
        if DatabaseManager.is_available():
            push_warning("Could not save settings to the SQLite database.")

func _build_audio_controls() -> void:
    # One master-volume slider is available in both the menu and the game HUD.
    volume_slider.min_value = -24.0
    volume_slider.max_value = 0.0
    volume_slider.step = 1.0
    volume_slider.tooltip_text = "MASTER VOLUME"
    volume_slider.value = _master_volume_db
    _apply_audio_volume()

func _apply_audio_volume() -> void:
    var master_bus := AudioServer.get_bus_index("Master")
    if master_bus >= 0:
        AudioServer.set_bus_volume_db(master_bus, _master_volume_db)
    else:
        push_warning("Master audio bus is missing; volume slider cannot be applied.")

func _on_master_volume_changed(value: float) -> void:
    _master_volume_db = clampf(value, -24.0, 0.0)
    _apply_audio_volume()
    _save_data()

func _create_popup(title_text: String, panel_height: float) -> Dictionary:
    var overlay := Control.new()
    overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    overlay.mouse_filter = Control.MOUSE_FILTER_STOP
    overlay.process_mode = Node.PROCESS_MODE_ALWAYS
    overlay.visible = false
    ui.add_child(overlay)

    var shade := ColorRect.new()
    shade.color = Color(0.015, 0.025, 0.02, 0.86)
    shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    shade.mouse_filter = Control.MOUSE_FILTER_STOP
    overlay.add_child(shade)

    var panel := PanelContainer.new()
    var panel_style := StyleBoxFlat.new()
    panel_style.bg_color = Color(0.025, 0.075, 0.045, 0.98)
    panel_style.border_color = Color(0.36, 0.56, 0.31, 0.95)
    panel_style.set_border_width_all(2)
    panel_style.set_corner_radius_all(18)
    panel_style.shadow_color = Color(0.0, 0.0, 0.0, 0.48)
    panel_style.shadow_size = 12
    panel_style.shadow_offset = Vector2(0, 5)
    panel.add_theme_stylebox_override("panel", panel_style)
    panel.anchor_left = 0.5
    panel.anchor_right = 0.5
    panel.anchor_top = 0.5
    panel.anchor_bottom = 0.5
    panel.offset_left = -310.0
    panel.offset_right = 310.0
    panel.offset_top = -panel_height / 2.0
    panel.offset_bottom = panel_height / 2.0
    panel.custom_minimum_size = Vector2(620.0, panel_height)
    overlay.add_child(panel)

    var margin := MarginContainer.new()
    margin.add_theme_constant_override("margin_left", 24)
    margin.add_theme_constant_override("margin_right", 24)
    margin.add_theme_constant_override("margin_top", 22)
    margin.add_theme_constant_override("margin_bottom", 22)
    panel.add_child(margin)

    var column := VBoxContainer.new()
    column.add_theme_constant_override("separation", 12)
    margin.add_child(column)

    var title := Label.new()
    title.text = title_text
    title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    title.add_theme_font_size_override("font_size", 30)
    _apply_font(title)
    column.add_child(title)
    return {"root": overlay, "column": column}

func _apply_font(control: Control, font_size: int = 20) -> void:
    if _ui_font:
        control.add_theme_font_override("font", _ui_font)
    control.add_theme_font_size_override("font_size", font_size)

func _make_button_style(background: Color, border: Color, shadow_size: int = 5) -> StyleBoxFlat:
    var style := StyleBoxFlat.new()
    style.bg_color = background
    style.border_color = border
    style.set_border_width_all(2)
    style.set_corner_radius_all(11)
    style.content_margin_left = 16.0
    style.content_margin_right = 16.0
    style.content_margin_top = 8.0
    style.content_margin_bottom = 8.0
    style.shadow_color = Color(0.0, 0.0, 0.0, 0.32)
    style.shadow_size = shadow_size
    style.shadow_offset = Vector2(0, 3)
    return style

func _style_button(button: Button, primary: bool = false) -> void:
    button.focus_mode = Control.FOCUS_ALL
    button.add_theme_stylebox_override("normal", _make_button_style(
        Color(0.13, 0.25, 0.15, 0.98) if not primary else Color(0.22, 0.34, 0.14, 0.99),
        Color(0.34, 0.52, 0.29, 1.0) if not primary else Color(0.82, 0.68, 0.31, 1.0)
    ))
    button.add_theme_stylebox_override("hover", _make_button_style(Color(0.20, 0.34, 0.19, 1.0), Color(0.91, 0.76, 0.38, 1.0), 7))
    button.add_theme_stylebox_override("pressed", _make_button_style(Color(0.07, 0.15, 0.09, 1.0), Color(0.70, 0.59, 0.31, 1.0), 2))
    button.add_theme_stylebox_override("focus", _make_button_style(Color(0.18, 0.31, 0.17, 1.0), Color(1.0, 0.83, 0.42, 1.0), 7))
    button.add_theme_stylebox_override("disabled", _make_button_style(Color(0.10, 0.13, 0.10, 0.75), Color(0.25, 0.30, 0.23, 0.6), 0))
    button.add_theme_color_override("font_color", Color(0.92, 0.95, 0.82, 1.0))
    button.add_theme_color_override("font_hover_color", Color(1.0, 0.91, 0.60, 1.0))
    button.add_theme_color_override("font_pressed_color", Color(0.86, 0.90, 0.73, 1.0))
    button.add_theme_color_override("font_focus_color", Color(1.0, 0.92, 0.66, 1.0))
    button.add_theme_color_override("font_disabled_color", Color(0.55, 0.59, 0.51, 0.7))

func _add_popup_button(column: VBoxContainer, title: String, callback: Callable, min_height: float = 48.0) -> Button:
    var button := Button.new()
    button.text = title
    button.custom_minimum_size = Vector2(0.0, min_height)
    _apply_font(button, 19)
    _style_button(button)
    button.pressed.connect(callback)
    column.add_child(button)
    return button

func _build_difficulty_popup() -> void:
    var popup := _create_popup("SELECT DIFFICULTY", 560.0)
    _difficulty_overlay = popup.root
    var column: VBoxContainer = popup.column
    var help := Label.new()
    help.text = "Choose one of five challenge levels. Your choice is saved automatically."
    help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    _apply_font(help, 15)
    column.add_child(help)

    column.add_theme_constant_override("separation", 6)
    _difficulty_buttons.clear()
    for level in range(1, 6):
        var level_button := Button.new()
        level_button.text = "%d  |  %s" % [level, DIFFICULTY_NAMES[level - 1]]
        level_button.custom_minimum_size = Vector2(0.0, 42.0)
        _apply_font(level_button, 17)
        _style_button(level_button, level == _difficulty_level)
        level_button.pressed.connect(_on_difficulty_selected.bind(level))
        column.add_child(level_button)
        _difficulty_buttons.append(level_button)

        var detail := Label.new()
        detail.text = DIFFICULTY_DETAILS[level - 1]
        detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        _apply_font(detail, 12)
        column.add_child(detail)

    _difficulty_back_button = _add_popup_button(column, "BACK", _close_difficulty_popup, 38.0)

func _build_leaderboard_popup() -> void:
    var popup := _create_popup("TOP 5 RECORDS", 470.0)
    _leaderboard_overlay = popup.root
    var column: VBoxContainer = popup.column
    var info := Label.new()
    info.text = "Best runs are saved locally on this device."
    info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    _apply_font(info, 15)
    column.add_child(info)

    _leaderboard_list = VBoxContainer.new()
    _leaderboard_list.add_theme_constant_override("separation", 8)
    column.add_child(_leaderboard_list)

    _record_toggle_button = _add_popup_button(column, "SAVE RECORDS: ON", _toggle_record_saving, 44.0)
    _leaderboard_back_button = _add_popup_button(column, "BACK", _close_leaderboard, 42.0)

func _build_pause_popup() -> void:
    var popup := _create_popup("PAUSED", 300.0)
    _pause_overlay = popup.root
    var column: VBoxContainer = popup.column
    _pause_buttons.clear()
    _pause_buttons.append(_add_popup_button(column, "CONTINUE", _resume_game))
    _pause_buttons.append(_add_popup_button(column, "RESTART RUN", _restart_run))
    _pause_buttons.append(_add_popup_button(column, "RETURN TO MENU", _return_to_menu_from_pause))

func _open_difficulty_menu() -> void:
    click_sound.play()
    _update_difficulty_button()
    for index in range(_difficulty_buttons.size()):
        var level := index + 1
        var selected_suffix := "  [SELECTED]" if level == _difficulty_level else ""
        _difficulty_buttons[index].text = "%d  |  %s%s" % [level, DIFFICULTY_NAMES[index], selected_suffix]
        _style_button(_difficulty_buttons[index], level == _difficulty_level)
    _difficulty_overlay.visible = true
    call_deferred("_focus_first_active_button")

func _close_difficulty_popup() -> void:
    _difficulty_overlay.visible = false
    if menu.visible:
        difficulty_btn.grab_focus()

func _on_difficulty_selected(level: int) -> void:
    _difficulty_level = clampi(level, 1, 5)
    $Game/SpawnController.set_difficulty(_difficulty_level)
    _update_difficulty_button()
    _save_data()
    click_sound.play()
    _close_difficulty_popup()

func _update_difficulty_button() -> void:
    difficulty_btn.text = "DIFFICULTY: %d/5" % _difficulty_level

func _open_leaderboard() -> void:
    click_sound.play()
    _refresh_leaderboard()
    _leaderboard_overlay.visible = true
    call_deferred("_focus_first_active_button")

func _refresh_leaderboard() -> void:
    if DatabaseManager.is_available():
        _records = DatabaseManager.get_top_records(5)
    for child in _leaderboard_list.get_children():
        child.queue_free()

    if _records.is_empty():
        var empty_label := Label.new()
        empty_label.text = "No records yet. Start a run and set the first one!"
        empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        _apply_font(empty_label, 17)
        _leaderboard_list.add_child(empty_label)
    else:
        for index in range(_records.size()):
            var record: Dictionary = _records[index]
            var record_label := Label.new()
            var level := clampi(int(record.get("difficulty", 3)), 1, 5)
            var date_text := String(record.get("date", ""))
            if date_text.length() > 10:
                date_text = date_text.substr(0, 10)
            record_label.text = "#%d    %d COINS    |    LVL %d %s    |    %s" % [index + 1, int(record.get("score", 0)), level, DIFFICULTY_NAMES[level - 1], date_text]
            record_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
            record_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
            _apply_font(record_label, 15)
            _leaderboard_list.add_child(record_label)

    if not _last_run.is_empty():
        var last_label := Label.new()
        var last_level := clampi(int(_last_run.get("difficulty", 3)), 1, 5)
        last_label.text = "LAST RUN: %d coins  |  LEVEL %d" % [int(_last_run.get("score", 0)), last_level]
        last_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
        _apply_font(last_label, 14)
        _leaderboard_list.add_child(last_label)

    _record_toggle_button.text = "SAVE RECORDS: %s" % ("ON" if _save_records_enabled else "OFF")

func _toggle_record_saving() -> void:
    _save_records_enabled = not _save_records_enabled
    _save_data()
    _refresh_leaderboard()
    click_sound.play()

func _close_leaderboard() -> void:
    _leaderboard_overlay.visible = false
    if menu.visible:
        leaderboard_btn.grab_focus()

func _pause_game() -> void:
    if not _game_running or _game_over_sequence:
        return
    _pause_overlay.visible = true
    click_sound.play()
    get_tree().paused = true
    call_deferred("_focus_first_active_button")

func _resume_game() -> void:
    get_tree().paused = false
    _pause_overlay.visible = false
    get_viewport().gui_release_focus()
    click_sound.play()

func _restart_run() -> void:
    get_tree().paused = false
    _pause_overlay.visible = false
    get_viewport().gui_release_focus()
    click_sound.play()
    _begin_run()

func _return_to_menu_from_pause() -> void:
    get_tree().paused = false
    _pause_overlay.visible = false
    get_viewport().gui_release_focus()
    click_sound.play()
    $Game/SpawnController.stop_spawning_and_clear()
    _show_menu()

func _begin_run() -> void:
    get_tree().paused = false
    _game_over_sequence = false
    _game_running = true
    game.process_mode = Node.PROCESS_MODE_PAUSABLE
    game.visible = true
    menu.visible = false
    game_over_label.visible = false
    health_bar.visible = true
    $Game/SpawnController.set_difficulty(_difficulty_level)
    $Game/SpawnController.reset_for_new_game()
    player.reset_for_new_game()
    _save_data()

func _start_game() -> void:
    click_sound.play()
    _begin_run()

func _show_menu() -> void:
    get_tree().paused = false
    _game_running = false
    game.process_mode = Node.PROCESS_MODE_DISABLED
    game.visible = false
    health_bar.visible = false
    menu.visible = true
    game_over_label.visible = false
    _difficulty_overlay.visible = false
    _leaderboard_overlay.visible = false
    _pause_overlay.visible = false
    _game_over_sequence = false
    _update_difficulty_button()
    call_deferred("_focus_first_active_button")

func _exit_game() -> void:
    click_sound.play()
    _save_data()
    DatabaseManager.close_database()
    get_tree().quit()

func _on_player_died(final_coins: int) -> void:
    if _game_over_sequence:
        return

    # The signal is emitted from a physics callback (spike body_entered).
    # Defer the full game-over transition so no CollisionObject is disabled
    # while the physics server is flushing query results.
    _game_over_sequence = true
    call_deferred("_finish_player_death", final_coins)

func _finish_player_death(final_coins: int) -> void:
    _game_running = false
    health_bar.visible = false

    var spawn_controller := get_node_or_null("Game/SpawnController")
    if spawn_controller != null:
        spawn_controller.stop_spawning_and_clear()

    # This disables the gameplay tree only after the physics callback ended.
    game.process_mode = Node.PROCESS_MODE_DISABLED
    _last_run = {
        "score": final_coins,
        "difficulty": _difficulty_level,
        "date": Time.get_datetime_string_from_system()
    }
    var record_info := _store_score(final_coins)
    _save_data()
    await _show_result(final_coins, record_info)
    # Escape can dismiss the result and begin another run while this timer is
    # still pending. Do not let the old coroutine replace that newer screen.
    if _game_over_sequence:
        _show_menu()

func _store_score(score: int) -> Dictionary:
    var previous_best := DatabaseManager.get_best_score()
    var is_new_record := _save_records_enabled and score > previous_best
    var played_at := str(_last_run.get("date", Time.get_datetime_string_from_system()))
    var saved := DatabaseManager.record_run(
        score,
        _difficulty_level,
        played_at,
        _save_records_enabled
    )

    _records = DatabaseManager.get_top_records(5)
    var rank := 0
    if saved:
        for index in range(_records.size()):
            var record: Dictionary = _records[index]
            var same_run := (
                int(record.get("score", -1)) == score
                and int(record.get("difficulty", -1)) == _difficulty_level
                and str(record.get("date", "")) == played_at
            )
            if same_run:
                rank = index + 1
                break

    return {
        "new_record": is_new_record and saved,
        "rank": rank,
        "saved": saved
    }

func _show_result(coins: int, record_info: Dictionary) -> void:
    game_over_sound.play()
    var result_text: String = "GAME OVER\nCOINS: %d\n\nPRESS ESC TO RETURN TO MENU" % coins
    var is_new_record := bool(record_info.get("new_record", false))
    if is_new_record:
        result_text += "\nNEW RECORD!"
    game_over_label.text = result_text
    game_over_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    game_over_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
    game_over_label.visible = true
    # Give a record announcement more reading time than a normal result.
    var display_time: float = 6.0 if is_new_record else 4.5
    await get_tree().create_timer(display_time).timeout

func _is_record_better(a: Dictionary, b: Dictionary) -> bool:
    var score_a := int(a.get("score", 0))
    var score_b := int(b.get("score", 0))
    if score_a == score_b:
        return int(a.get("difficulty", 3)) > int(b.get("difficulty", 3))
    return score_a > score_b
