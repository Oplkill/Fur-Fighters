extends PanelContainer
## Presents campaign debug actions supplied by the session and reports the selected payload.

## Notifies listeners of the chosen event.
signal chosen(action: Variant)

@onready var title: Label = $Content/Title
@onready var rows: ItemList = $Content/Rows
@onready var notice: Label = $Content/Notice


## Initialize the debug menu after its scene children become available. Connect scene signals.
func _ready() -> void:
	rows.item_activated.connect(_activate)
	rows.gui_input.connect(_click)


## Perform the populate step for the debug menu.
func populate(heading: StringName, entries: Array, message := "") -> void:
	title.text = heading
	notice.text = message
	var selected := rows.get_selected_items()
	var action: Variant = null if selected.is_empty() else rows.get_item_metadata(selected[0])
	rows.clear()
	var next_selection := -1
	for entry: Array in entries:
		var index := rows.add_item(entry[0])
		rows.set_item_metadata(index, entry[1])
		rows.set_item_disabled(index, not entry[2])
		if entry[2] and (next_selection == -1 or (typeof(entry[1]) == typeof(action) and entry[1] == action)):
			next_selection = index
	if next_selection >= 0:
		rows.select(next_selection)
	rows.grab_focus()
	rows.ensure_current_is_visible()


## Perform the activate step for the debug menu.
func _activate(index: int) -> void:
	if not rows.is_item_disabled(index):
		chosen.emit(rows.get_item_metadata(index))


## Perform the click step for the debug menu.
func _click(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		var index := rows.get_item_at_position(event.position, true)
		if index >= 0 and not rows.is_item_disabled(index):
			rows.accept_event()
			if not event.double_click:
				rows.select(index)
				_activate(index)
