extends SceneTree

const Main = preload("res://scripts/main.gd")
const Scene = preload("res://scenes/main.tscn")
const World = preload("res://components/spatial/world.gd")
const Tools = preload("res://components/spatial/workspace_input.gd")
const Overlay = preload("res://components/spatial/workspace_overlay.gd")

var app: Main
var world: World
var child: String
var parent: String
var base: PackedVector3Array
var edge := PackedVector2Array([Vector2(0, 1)])

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var arguments := OS.get_cmdline_user_args()
	var at := arguments.find("--workspace-fixture")
	if at < 0 or at + 1 >= arguments.size():
		_fail("supply --workspace-fixture and the two-commit repository path")
		return
	create_timer(25.0).timeout.connect(func() -> void: _fail("timed out"))
	app = Scene.instantiate()
	root.add_child(app)
	root.size = Vector2i(1440, 900)
	app.open_repository(arguments[at + 1])
	await app.repository_ready
	if app.session.count != 2:
		_fail("expected exactly two commits")
		return
	child = app.bridge.graph_id(0)
	parent = app.bridge.graph_id(1)
	if child.is_empty() or parent.is_empty() or child == parent:
		_fail("the fixture did not provide two stable object IDs")
		return
	var space := app.spatial
	world = space.world
	space.options.reduced_motion = true
	app._show_view(5)
	await space.spatial_ready
	base = world.positions.duplicate()
	space.player.seek(2)
	_frame_camera()
	await process_frame
	if not _drag_undo() or not _select_and_pin():
		return
	if not await _workbench():
		return
	app.queue_free()
	await process_frame
	print("RepoVerse workspace editing passed")
	quit(0)

func _frame_camera() -> void:
	world.camera.heading = 0.67
	world.camera.pitch = 0.29
	world.camera.focus((world.position_for_row(0) + world.position_for_row(1)) * 0.5, 4.0, false)

func _drag_undo() -> bool:
	var space := app.spatial
	var model := space.workspace
	var head := world.screen_position_for_row(0)
	var other := world.screen_position_for_row(1)
	if head == world.NO_POINT or other == world.NO_POINT or head.distance_to(other) < 24.0:
		return _fail("fixture rows did not project separately: %s and %s in %s from %s" % [head, other, world.size, base])
	space.workbench.set_tool(Tools.MOVE)
	world.edit_input.constraint = 1
	_button(head, true)
	if not world.edit_input.pressed or world.edit_input.hit_row != 0 or world.edits.rows != PackedInt32Array([0]):
		return _fail("the Move tool did not pick and detach the real child row")
	var routes := app.bridge.workspace_edges(PackedInt32Array([0]), false)
	if routes.ends != edge or routes.points.size() != 4 or not routes.points[0].is_equal_approx(base[0]) \
			or not routes.points[3].is_equal_approx(base[1]) or world.edits.edge_rows != edge:
		return _fail("the sparse route did not map the actual child and parent positions")
	if not is_instance_valid(world.edits._edges):
		return _fail("the affected parent route did not allocate a batch")
	var batch_id := world.edits._edges.get_instance_id()
	var before := world.camera.transform
	for pixels in [20.0, 42.0, 88.0, 111.0]:
		_motion(head + Vector2(pixels, 0.0))
		if world.edits._edges.get_instance_id() != batch_id or model.can_undo():
			return _fail("a drag sample rebuilt the route or created an undo entry")
	var delta := world.edits.drag
	var shader_delta: Variant = world.edits._edges.material_override.get_shader_parameter("workspace_drag")
	if absf(delta.x) < 0.01 or absf(delta.y) > 0.001 or absf(delta.z) > 0.001 or shader_delta != delta \
			or not world.position_for_row(0).is_equal_approx(base[0] + delta) \
			or not world.position_for_row(1).is_equal_approx(base[1]) \
			or not world.camera.transform.is_equal_approx(before) or world.positions != base:
		return _fail("the X-constrained drag failed to update only the child endpoint")
	_button(head + Vector2(111, 0), false)
	if not model.offset(child).is_equal_approx(delta) or not world.edits.drag.is_zero_approx():
		return _fail("release did not commit the preview displacement")
	if not model.undo() or model.can_undo() or not world.position_for_row(0).is_equal_approx(base[0]):
		return _fail("one undo did not restore the original position after multiple samples")
	if not model.redo() or not world.position_for_row(0).is_equal_approx(base[0] + delta):
		return _fail("redo did not reapply the committed displacement")
	var moved := world.screen_position_for_row(0)
	_button(moved, true)
	_motion(moved + Vector2(-38, 0))
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	world._input(escape)
	if world.edit_input.pressed or not world.edits.drag.is_zero_approx() or not model.offset(child).is_equal_approx(delta):
		return _fail("cancel did not discard the second drag preview")
	if not model.undo() or model.can_undo() or not world.edits.rows.is_empty():
		return _fail("the canceled drag left an undo command or detached node")
	return true

func _select_and_pin() -> bool:
	var space := app.spatial
	var model := space.workspace
	var all_rows := Rect2(Vector2.ZERO, world.size)
	if world.box_rows(all_rows, 10).size() != 2:
		return _fail("box selection did not see the two distinct visible nodes")
	space.player.seek(1)
	if world.box_rows(all_rows, 10) != PackedInt32Array([1]):
		return _fail("box selection included a future node")
	space.player.seek(2)
	model.set_visibility("exclude", [parent])
	if world.box_rows(all_rows, 10) != PackedInt32Array([0]) or (world.edits.flags(1) & Overlay.HIDDEN) == 0:
		return _fail("box selection included a hidden node")
	model.restore_visibility()
	space.workbench.set_tool(Tools.SELECT)
	var a := world.screen_position_for_row(0)
	var b := world.screen_position_for_row(1)
	var box := Rect2(a.min(b), a.max(b) - a.min(b)).grow(20.0)
	_button(box.position, true)
	_motion(box.end)
	_button(box.end, false)
	if not model.selection.has(child) or not model.selection.has(parent) or model.selection.size() != 2:
		return _fail("the Select tool did not map its visible box to full object IDs")
	_button(a, true, true)
	_button(a, false, true)
	if model.selection.size() != 2:
		return _fail("Shift-click toggled an already selected commit")
	_button(b, true, true, true)
	_button(b, false, true, true)
	if model.selection.size() != 1 or model.selection.has(parent):
		return _fail("Ctrl+Shift-click did not remove the commit from selection")
	_button(b, true, true)
	_button(b, false, true)
	if model.selection.size() != 2:
		return _fail("Shift-click did not add the commit back")
	model.set_pins([child], true)
	if (world.edits.flags(0) & Overlay.PINNED) == 0:
		return _fail("the renderer did not mark the pinned child")
	space.workbench.set_tool(Tools.MOVE)
	var from := world.screen_position_for_row(1)
	var to := from + Vector2(56, 0)
	_button(from, true)
	_motion(to)
	_button(to, false)
	if not model.offset(child).is_zero_approx() or model.offset(parent).is_zero_approx() or world.edits.edge_rows != edge:
		return _fail("mixed selection moved its pinned child or failed to move the selected parent and its incoming edge")
	model.undo()
	model.set_pins([child], false)
	return true

func _workbench() -> bool:
	var space := app.spatial
	var model := space.workspace
	space.remember_workspace()
	if not model.create_workspace("Investigation", [child, parent]):
		return _fail("could not extract the fixture commits")
	space.workspace_switched()
	if not world.edits.internal or world.edits.rows.size() != 2 or world.edits.edge_rows != edge:
		return _fail("the workbench did not render its two original rows and real edge")
	var workbench_positions := PackedVector3Array([world.position_for_row(0), world.position_for_row(1)])
	if workbench_positions[0].is_equal_approx(workbench_positions[1]):
		return _fail("workbench positions collapsed onto one point")
	model.create_group("Review", Color.CORAL, [parent])
	if int(world.edits.entries[1][2]) == 0:
		return _fail("the workspace group color did not reach the renderer")
	model.set_group_hidden("Review", true)
	if world.edits.rows != PackedInt32Array([0]) or world.edits.route_count != 0:
		return _fail("hiding a workspace group left its nodes or incident route in the workbench")
	model.set_group_hidden("Review", false)
	var player := space.player
	player.loop_start = 0
	player.loop_end = 2
	player.looping = true
	player.seek(1)
	player.toggle_play()
	space.request_layout(1, false, 1.0)
	while space.loading:
		await process_frame
	if not player.playing or player.count_events() != 2 or world._ranks != player.order.ranks \
			or app.bridge.graph_id(0) != child or app.bridge.graph_id(1) != parent \
			or world.edits.edge_rows != edge or not model.groups.has("Review") \
			or not world.position_for_row(0).is_equal_approx(workbench_positions[0]) \
			or not world.position_for_row(1).is_equal_approx(workbench_positions[1]):
		return _fail("layout switching while playing lost the workbench, playback, or fixed session rows")
	var nodes: WeakRef = weakref(world.edits._nodes)
	var routes: WeakRef = weakref(world.edits._edges)
	space.change_workspace("", true)
	while space.loading:
		await process_frame
	await process_frame
	if not model.active_name.is_empty() or world.edits.internal or not world.edits.rows.is_empty() \
			or nodes.get_ref() != null or routes.get_ref() != null:
		return _fail("closing the workbench did not release its sparse geometry")
	space.change_workspace("Investigation")
	while space.loading:
		await process_frame
	if world.edits.edge_rows != edge or not model.groups.has("Review") or model.can_undo():
		return _fail("reopening did not restore the workbench data and clear its closed undo history")
	app.close_repository()
	await process_frame
	if not world.positions.is_empty() or not world.edits.entries.is_empty() or not world.edits.rows.is_empty() \
			or world.edits._texture != null or is_instance_valid(world.edits._nodes) or is_instance_valid(world.edits._edges) \
			or player.count_events() != 0 or player.playing or not app.jobs.is_empty():
		return _fail("repository close left a workspace batch, session task, or playback state")
	return true

func _button(point: Vector2, pressed: bool, shift := false, ctrl := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.button_index = MOUSE_BUTTON_LEFT
	event.shift_pressed = shift
	event.ctrl_pressed = ctrl
	event.pressed = pressed
	world._gui_input(event)

func _motion(point: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = point
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	world._gui_input(event)

func _fail(message: String) -> bool:
	push_error("RepoVerse workspace editing: " + message)
	quit(1)
	return false
