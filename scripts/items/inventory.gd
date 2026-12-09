extends CanvasLayer

## Your hotbar inventory, laid out like a sandbox game's weapon slots: a row of
## numbered slot columns along the bottom of the screen. You spawn with the full
## loadout and start on Hands. Press E to pick up a tool into its slot; G drops
## the tool you're holding. Number keys or the mouse wheel switch between the tools
## you have. The row pops up while you switch and fades out again.
## The Multi-Tool is one item with several modes: hold Ctrl and scroll to step through
## them (its column lists them, and so does the screen on the tool itself).
##
## Only the local player has one (player.gd creates it). The tools themselves are
## listed in items.gd.

signal tool_changed(tool_id: String)

const InterfaceTheme := preload("res://assets/ui/interface_theme.tres")
const Items := preload("res://scripts/items/items.gd")

const SLOT_COUNT := 9
const SHOW_TIME := 1.6 # seconds the slot row stays up after switching

var settings # shared settings object, set by player.gd
var owned: Array[String] = [] # in slot order
var selected := "hands"
var mode := "gravity" # which of the Multi-Tool's modes is up

@onready var _slot_row: HBoxContainer = %SlotRow
var _hide_timer := 0.0
var _fade: Tween


func _ready() -> void:
	owned.assign(Items.LOADOUT)
	_rebuild()


# What is in your hands: the selected item, or the Multi-Tool's current mode.
func current_tool() -> String:
	return mode if selected == "tool" else selected


# Ctrl + mouse wheel with the Multi-Tool out: next or previous mode.
func cycle_mode(step: int) -> void:
	if selected != "tool":
		return
	mode = Items.MODE_IDS[posmod(Items.MODE_IDS.find(mode) + step, Items.MODE_IDS.size())]
	_rebuild()
	_fade_row(1.0, 0.08)
	_hide_timer = SHOW_TIME
	tool_changed.emit(mode)


func has_tool(tool_id: String) -> bool:
	return owned.has(tool_id)


func reset_loadout() -> void:
	owned.assign(Items.LOADOUT)
	_select("hands")


# Picked something up: put it in its slot and switch to it.
func add_tool(tool_id: String) -> void:
	if not Items.TOOLS.has(tool_id):
		return
	if not owned.has(tool_id):
		owned.append(tool_id)
		owned.sort_custom(func(a: String, b: String) -> bool: return Items.TOOLS[a]["slot"] < Items.TOOLS[b]["slot"])
	_select(tool_id)


# Dropped something: take it out and go back to Hands.
func remove_tool(tool_id: String) -> void:
	if tool_id == "hands" or not owned.has(tool_id):
		return
	owned.erase(tool_id)
	_select("hands" if selected == tool_id else selected)


func _process(delta: float) -> void:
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


# Number key: switch to the tool in that slot, if you have one there.
func select_slot(slot: int) -> void:
	for tool_id in owned:
		if Items.TOOLS[tool_id]["slot"] == slot:
			_select(tool_id)
			return


# Mouse wheel: step through the tools you have (down = next, up = previous).
func cycle(step: int) -> void:
	_select(owned[posmod(owned.find(selected) + step, owned.size())])


func _select(tool_id: String) -> void:
	var changed := tool_id != selected
	selected = tool_id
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
	var selected_slot: int = Items.TOOLS[selected]["slot"]
	var visible_slots := 6
	for id in owned:
		visible_slots = maxi(visible_slots, Items.TOOLS[id].slot + 1)
	for slot in visible_slots:
		var tools_here := owned.filter(func(id: String) -> bool: return Items.TOOLS[id]["slot"] == slot)
		var column := VBoxContainer.new()
		column.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.add_theme_constant_override("separation", 4)
		column.alignment = BoxContainer.ALIGNMENT_END # the numbers line up along the bottom
		column.custom_minimum_size.x = 150 if slot == selected_slot else 44
		_slot_row.add_child(column)
		var active := slot == selected_slot
		if active:
			var tray := PanelContainer.new()
			tray.theme_type_variation = &"OverlayPanel"
			tray.mouse_filter = Control.MOUSE_FILTER_IGNORE
			var details := VBoxContainer.new()
			details.mouse_filter = Control.MOUSE_FILTER_IGNORE
			column.add_child(tray)
			tray.add_child(details)
			details.add_child(_caption(Items.TOOLS[selected].name, &"OverlayHeading"))
			if selected == "tool":
				for mode_id: String in Items.MODE_IDS:
					var label: String = Items.MODES[mode_id].name
					var current := mode_id == mode
					details.add_child(_caption("› " + label if current else "  " + label,
						&"OverlayLabel" if current else &"OverlayMutedLabel"))
				details.add_child(_caption("Ctrl + scroll", &"OverlayMutedLabel"))
		var header := PanelContainer.new()
		header.mouse_filter = Control.MOUSE_FILTER_IGNORE
		header.theme_type_variation = &"ActiveSlot" if active else &"Slot"
		var number := _caption(str(slot + 1), &"TechnicalLabel" if active else &"OverlayNumber")
		number.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		header.add_child(number)
		if tools_here.is_empty():
			header.modulate.a = 0.48
		column.add_child(header)


func _caption(text: String, style: StringName) -> Label:
	var label := Label.new()
	label.text = text
	label.theme_type_variation = style
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label
