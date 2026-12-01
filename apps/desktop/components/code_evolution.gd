extends VBoxContainer
## The cursor indexes the actual snapshots returned for a single ancestry path.

const UI = preload("res://scripts/ui.gd")
signal path_requested(explicit: PackedStringArray, limit: int, stride: int)
signal snapshot_requested(id: String)
var ids := PackedStringArray()
var cursor := -1
var pending_seek := -1
var direction := 1
var playing := false
var waiting := false
var elapsed := 0.0
var slider := HSlider.new()
var caption: Label
var route_summary := ""
var play_button: Button
var reverse: Button
var speed := OptionButton.new()
var path_dialog := ConfirmationDialog.new()
var explicit := TextEdit.new()
var count := SpinBox.new()
var stride := SpinBox.new()

func _ready() -> void:
	var bar := UI.row(4)
	var path_button := UI.button(UI.t("Path…"), _choose_path)
	path_button.icon = UI.icon("branch")
	bar.add_child(path_button)
	reverse = UI.icon_button("reverse", UI.t("Reverse direction"), func() -> void: direction *= -1; _sync())
	reverse.toggle_mode = true
	reverse.tooltip_text = UI.t("Reverse direction")
	bar.add_child(reverse)
	play_button = UI.icon_button("play", UI.t("Play or pause"), toggle)
	play_button.tooltip_text = UI.t("Play or pause")
	bar.add_child(play_button)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.step = 1
	slider.value_changed.connect(func(v: float) -> void:
		pause()
		pending_seek = int(v)
		set_process(true))
	bar.add_child(slider)
	for rate in ["0.5×", "1×", "2×", "4×"]:
		speed.add_item(rate)
	speed.select(1)
	bar.add_child(speed)
	add_child(bar)
	caption = UI.clip(UI.label("", 12, UI.MUTED))
	add_child(caption)
	path_dialog.title = UI.t("Evolution path")
	var body := UI.column()
	body.custom_minimum_size.x = 380
	var options := UI.row()
	for spin: SpinBox in [count, stride]:
		spin.min_value = 1
		spin.max_value = 100000
	count.value = 64
	stride.value = 1
	options.add_child(UI.label(UI.t("Commit limit")))
	options.add_child(count)
	options.add_child(UI.label(UI.t("Stride")))
	options.add_child(stride)
	body.add_child(options)
	var hint := UI.wrap(UI.label(UI.t("Leave blank for first-parent history. For an explicit route, enter consecutive parent and child revisions, oldest first.")))
	hint.custom_minimum_size.x = 370
	body.add_child(hint)
	explicit.custom_minimum_size.y = 110
	body.add_child(explicit)
	path_dialog.add_child(body)
	add_child(path_dialog)
	path_dialog.confirmed.connect(func() -> void:
		var route := PackedStringArray()
		for line in explicit.text.split("\n", false):
			if not line.strip_edges().is_empty():
				route.append(line.strip_edges())
		pause()
		path_requested.emit(route, int(count.value), int(stride.value)))
	reset()

func _choose_path() -> void:
	pause()
	path_dialog.popup_centered(Vector2i(430, 310))

func reset() -> void:
	pause()
	waiting = false
	cursor = -1
	direction = 1
	ids.clear()
	explicit.clear()
	route_summary = UI.t("Choose an ancestry path to start playback.")
	_sync()

func install(data: Dictionary) -> void:
	pause()
	ids = data.ids
	direction = 1
	cursor = -1
	slider.max_value = maxi(0, ids.size() - 1)
	route_summary = "%s · %d / %d · %s %d%s" % [UI.t("Snapshots"), ids.size(), data.walked,
		UI.t("Stride"), data.stride, (" · " + UI.t("Limited range")) if data.truncated else ""]
	_sync()
	if not ids.is_empty():
		seek(0)

func seek(index: int) -> void:
	if index < 0 or index >= ids.size():
		return
	cursor = index
	slider.set_value_no_signal(index)
	waiting = true
	elapsed = 0
	snapshot_requested.emit(ids[index])
	_sync()

func arrived(id: String) -> void:
	waiting = false
	if cursor >= 0 and ids[cursor] != id:
		cursor = ids.find(id)
		pause()
	if cursor >= 0:
		slider.set_value_no_signal(cursor)
	_sync()

func toggle() -> void:
	if playing:
		pause()
	elif ids.size() > 1:
		playing = true
		set_process(true)
		elapsed = 0
		if cursor < 0 or cursor + direction < 0 or cursor + direction >= ids.size():
			seek(0 if direction > 0 else ids.size() - 1)
		_sync()

func pause() -> void:
	pending_seek = -1
	playing = false
	set_process(false)
	if play_button:
		_sync()

func _sync() -> void:
	play_button.icon = UI.icon("pause" if playing else "play")
	play_button.disabled = ids.size() < 2
	reverse.disabled = ids.size() < 2
	speed.disabled = ids.size() < 2
	slider.editable = ids.size() > 1
	reverse.set_pressed_no_signal(direction < 0)
	caption.text = ("%d / %d   ·   " % [cursor + 1, ids.size()] if cursor >= 0 else "") + route_summary
	slider.tooltip_text = ("%d / %d · %s" % [cursor + 1, ids.size(), ids[cursor]]) if cursor >= 0 else ""

func _process(delta: float) -> void:
	if pending_seek >= 0:
		var target := pending_seek
		pending_seek = -1
		set_process(playing)
		seek(target)
		return
	if waiting or not playing:
		return
	elapsed += delta
	if elapsed >= 1.0 / [0.5, 1.0, 2.0, 4.0][speed.selected]:
		var next := cursor + direction
		if next < 0 or next >= ids.size():
			pause()
		else:
			seek(next)

