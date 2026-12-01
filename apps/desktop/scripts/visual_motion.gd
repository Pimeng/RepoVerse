extends Node

const Tokens = preload("res://scripts/visual_tokens.gd")
const TWEEN_META := &"_repoverse_feedback"
const INHERITED_THEME := &"_repoverse_window_theme"
static var strength := 1.0
var app: Control
var shade: ColorRect
var dialogs := {}

static func install(root: Control) -> void:
	var motion := new()
	motion.app = root
	root.add_child(motion)

func _ready() -> void:
	shade = ColorRect.new()
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shade.color = Color("#080c13")
	shade.z_index = 100
	shade.modulate.a = 0
	shade.hide()
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	app.add_child(shade)
	var pending: Array[Node] = [app]
	while not pending.is_empty():
		var current: Node = pending.pop_back()
		_watch(current)
		pending.append_array(current.get_children(true))
	get_tree().node_added.connect(_watch)

func _watch(node: Node) -> void:
	# Godot creates tooltips under the viewport, outside the application Control.
	if node is PopupPanel and node.theme_type_variation == &"TooltipPanel":
		var hovered := app.get_viewport().gui_get_hovered_control()
		if app.is_ancestor_of(node) or (node.get_parent() == app.get_window() and
				is_instance_valid(hovered) and (hovered == app or app.is_ancestor_of(hovered))):
			node.theme = app.theme
			_observe(node.visibility_changed, _popup_changed.bind(node))
		return
	if not (node is BaseButton or node is Tree or node is ItemList or node is Window):
		return
	if not app.is_ancestor_of(node):
		return
	if node is BaseButton:
		_observe(node.mouse_entered, _hover.bind(node))
		_observe(node.button_down, _button_down.bind(node))
	elif node is Tree:
		_observe(node.item_selected, _pulse.bind(node, 0.94, Tokens.HOVER_TIME))
		_observe(node.multi_selected, _pulse.bind(node, 0.94, Tokens.HOVER_TIME).unbind(3))
	elif node is ItemList:
		_observe(node.item_selected, _pulse.bind(node, 0.94, Tokens.HOVER_TIME).unbind(1))
		_observe(node.multi_selected, _pulse.bind(node, 0.94, Tokens.HOVER_TIME).unbind(2))
	elif node is Window:
		# Dialogs added below plain Nodes (e.g. preferences) lose Control theme inheritance.
		if not node.theme or node.theme.get_instance_id() == node.get_meta(INHERITED_THEME, 0):
			node.theme = app.theme
			node.set_meta(INHERITED_THEME, app.theme.get_instance_id())
		if node is PopupMenu or node is PopupPanel:
			_observe(node.visibility_changed, _popup_changed.bind(node))
		elif not node.has_meta(&"custom_modal_motion") and not node is FileDialog:
			_observe(node.visibility_changed, _dialog_changed.bind(node))
			node.tree_exiting.connect(_forget_dialog.bind(node.get_instance_id()), CONNECT_ONE_SHOT)

# Reparenting a view emits node_added again. Disconnect on exit so the next
# shell can subscribe exactly once, even if the former shell remains alive.
func _observe(event: Signal, callback: Callable) -> void:
	if not event.is_connected(callback):
		event.connect(callback)
		var sender := event.get_object() as Node
		sender.tree_exiting.connect(func() -> void: event.disconnect(callback), CONNECT_ONE_SHOT)

func _hover(control: BaseButton) -> void:
	if not control.disabled:
		_pulse(control, 0.95, Tokens.HOVER_TIME)

func _button_down(control: BaseButton) -> void:
	_pulse(control, 0.86, Tokens.PRESS_TIME)

func _pulse(control: Control, opacity: float, seconds: float) -> void:
	# Keep input, geometry and list selection immediate. Only the control's ink fades.
	if strength <= 0 or not control.is_visible_in_tree():
		return
	_stop(control)
	control.self_modulate.a = opacity
	_animate(control, "self_modulate:a", 1.0, seconds)

func _popup_changed(popup: Window) -> void:
	if not popup.visible or strength <= 0:
		return
	# Deferring a child addition avoids mutating engine popup layout during its notification.
	_open_popup.call_deferred(popup.get_instance_id())

func _open_popup(id: int) -> void:
	var popup := instance_from_id(id) as Window
	if not is_instance_valid(popup) or not popup.visible or not popup.is_inside_tree():
		return
	var veil := popup.get_node_or_null("SurfaceOpening") as ColorRect
	if not veil:
		veil = ColorRect.new()
		veil.name = "SurfaceOpening"
		veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
		veil.z_index = 100
		veil.color = Tokens.FLOAT
		popup.add_child(veil)
		veil.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stop(veil)
	veil.modulate.a = 0.28
	_animate(veil, "modulate:a", 0.0, Tokens.HOVER_TIME)

func _dialog_changed(window: Window) -> void:
	var id := window.get_instance_id()
	if window.visible and (window is AcceptDialog or window.exclusive):
		dialogs[id] = true
		_shade()
	else:
		_forget_dialog(id)

func _forget_dialog(id: int) -> void:
	if dialogs.erase(id) and is_instance_valid(shade) and not app.is_queued_for_deletion():
		_shade()

func _shade() -> void:
	_stop(shade)
	shade.show()
	var target := 0.42 if not dialogs.is_empty() else 0.0
	if strength <= 0:
		shade.modulate.a = target
		shade.visible = target > 0
		return
	var tween := _animate(shade, "modulate:a", target, Tokens.TRANSITION)
	if dialogs.is_empty():
		tween.tween_callback(shade.hide)

static func reveal(control: Control) -> void:
	_stop(control)
	if strength <= 0 or not control.is_visible_in_tree():
		control.modulate.a = 1.0
		return
	control.modulate.a = 0.80
	_animate(control, "modulate:a", 1.0, Tokens.TRANSITION)

static func fade_out(control: Control, finished: Callable) -> void:
	_stop(control)
	if strength <= 0 or not control.is_visible_in_tree():
		finished.call()
		return
	_animate(control, "modulate:a", 0.0, Tokens.HOVER_TIME).tween_callback(finished)

static func _stop(control: Control) -> void:
	if control.has_meta(TWEEN_META):
		var previous: Tween = control.get_meta(TWEEN_META)
		previous.kill()
		control.remove_meta(TWEEN_META)

static func _animate(control: Control, property: NodePath, value: float, seconds: float) -> Tween:
	var tween := control.create_tween().set_trans(Tokens.CURVE).set_ease(Tokens.EASING)
	control.set_meta(TWEEN_META, tween)
	tween.finished.connect(_finish.bind(control, tween.get_instance_id()), CONNECT_ONE_SHOT)
	tween.tween_property(control, property, value, seconds * strength)
	return tween


static func _finish(control: Control, tween_id: int) -> void:
	if is_instance_valid(control) and control.has_meta(TWEEN_META):
		var current: Tween = control.get_meta(TWEEN_META)
		if current.get_instance_id() == tween_id:
			control.remove_meta(TWEEN_META)
