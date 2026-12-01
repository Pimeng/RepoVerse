extends SplitContainer
## Keep the source list and its preview readable when the sidebars narrow the stage.

var horizontal_offset := 0
var vertical_offset := 0

func _ready() -> void:
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	resized.connect(_fit)
	_fit()

func _fit() -> void:
	var stacked := size.x < 540
	if stacked == vertical or get_child_count() < 2:
		return
	var source := get_child(0) as Control
	if stacked:
		horizontal_offset = split_offset
	else:
		vertical_offset = split_offset
	vertical = stacked
	source.custom_minimum_size = Vector2(0, 92) if stacked else Vector2(178, 0)
	source.size_flags_vertical = Control.SIZE_FILL if stacked else Control.SIZE_EXPAND_FILL
	split_offset = vertical_offset if stacked else horizontal_offset
