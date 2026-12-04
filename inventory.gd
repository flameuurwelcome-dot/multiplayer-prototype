extends CanvasLayer

## Tool inventory, laid out like a sandbox game's weapon slots: a row of numbered
## slot columns across the top of the screen. Press a number key (or scroll the
## mouse wheel) to switch tools. The row pops up while you switch and fades out
## again; the tool you're holding and its controls stay in the bottom-right corner.
##
## Only the local player has one (player.gd creates it). Pressing the number of the
## slot you're already in cycles through that slot's tools, if it has more than one.

signal tool_changed(tool_id: String)

const InterfaceTheme := preload("res://interface_theme.tres")

# slot: which numbered column it lives in (0 = key 1).
const TOOLS := [
	{"id": "hands", "name": "Hands", "slot": 0, "hint": "Click: shove a prop"},
	{"id": "grabber", "name": "Grabber", "slot": 1, "hint": "Hold click: grab   Scroll: distance\nRight click while holding: freeze in place"},
	{"id": "launcher", "name": "Launcher", "slot": 2, "hint": "Click: launch a prop\nRight click: pull it toward you"},
	{"id": "remover", "name": "Remover", "slot": 3, "hint": "Click: delete a prop"},
]
const SLOT_COUNT := 4
const SHOW_TIME := 1.6 # seconds the slot row stays up after switching

var settings # shared settings object, set by player.gd
var selected := 1 # index into TOOLS; start with the Grabber

var _slot_row: HBoxContainer
var _current_panel: PanelContainer
var _current_name: Label
var _current_hint: Label
var _hide_timer := 0.0
var _fade: Tween


func _ready() -> void:
	layer = 2 # above the 3D view, below the spawn and pause menus
	var root := Control.new()
	root.theme = InterfaceTheme
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	_slot_row = HBoxContainer.new()
	_slot_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_slot_row.add_theme_constant_override("separation", 6)
	_slot_row.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_slot_row.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_slot_row.offset_top = 22
	root.add_child(_slot_row)
	_slot_row.modulate.a = 0.0

	_current_panel = PanelContainer.new()
	_current_panel.theme_type_variation = &"OverlayPanel"
	_current_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_current_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	_current_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_current_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_current_panel.offset_right = -24
	_current_panel.offset_bottom = -24
	root.add_child(_current_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	_current_panel.add_child(box)
	_current_name = Label.new()
	_current_name.theme_type_variation = &"TechnicalLabel"
	_current_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	box.add_child(_current_name)
	_current_hint = Label.new()
	_current_hint.theme_type_variation = &"MutedLabel"
	_current_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	box.add_child(_current_hint)

	_rebuild()


func current_tool() -> String:
	return TOOLS[selected]["id"]


func _process(delta: float) -> void:
	_current_panel.visible = not settings.menu_open
	if _hide_timer > 0.0:
		_hide_timer -= delta
		if _hide_timer <= 0.0:
			_fade_row(0.0, 0.25)


func _unhandled_input(event: InputEvent) -> void:
	if settings.menu_open or settings.spawn_menu_open:
		return
	var key := event as InputEventKey
	if key and key.pressed and not key.echo:
		var number := key.physical_keycode - KEY_1
		if number >= 0 and number < SLOT_COUNT:
			select_slot(number)
			get_viewport().set_input_as_handled()


# Number key: jump to that slot, or to the next tool in it if you're already there.
func select_slot(slot: int) -> void:
	var in_slot := []
	for i in TOOLS.size():
		if TOOLS[i]["slot"] == slot:
			in_slot.append(i)
	if in_slot.is_empty():
		return
	var next: int = in_slot[0]
	var position_in_slot := in_slot.find(selected)
	if position_in_slot != -1:
		next = in_slot[(position_in_slot + 1) % in_slot.size()]
	_select(next)


# Mouse wheel: step through every tool in order (down = next, up = previous).
func cycle(step: int) -> void:
	_select(posmod(selected + step, TOOLS.size()))


func _select(index: int) -> void:
	var changed := index != selected
	selected = index
	_rebuild()
	_fade_row(1.0, 0.08)
	_hide_timer = SHOW_TIME
	if changed:
		tool_changed.emit(current_tool())


func _fade_row(alpha: float, duration: float) -> void:
	if _fade:
		_fade.kill()
	_fade = create_tween()
	_fade.tween_property(_slot_row, "modulate:a", alpha, duration)


func _rebuild() -> void:
	for child in _slot_row.get_children():
		_slot_row.remove_child(child)
		child.queue_free()
	var selected_slot: int = TOOLS[selected]["slot"]
	for slot in SLOT_COUNT:
		var column := VBoxContainer.new()
		column.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.add_theme_constant_override("separation", 4)
		column.custom_minimum_size.x = 150 if slot == selected_slot else 44
		_slot_row.add_child(column)
		var header := _make_cell(str(slot + 1), slot == selected_slot, &"KeyLabel")
		column.add_child(header)
		if slot != selected_slot:
			continue
		for i in TOOLS.size():
			if TOOLS[i]["slot"] == slot:
				column.add_child(_make_cell(TOOLS[i]["name"], i == selected, &"AccentLabel" if i == selected else &"MutedLabel"))
	_current_name.text = TOOLS[selected]["name"]
	_current_hint.text = TOOLS[selected]["hint"]


func _make_cell(text: String, highlighted: bool, style: StringName) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"OverlayPanel"
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.modulate.a = 1.0 if highlighted else 0.7
	var label := Label.new()
	label.text = text
	label.theme_type_variation = style
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	panel.add_child(label)
	return panel
