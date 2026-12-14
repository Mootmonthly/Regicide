extends Control
## Title screen: pick a name, then host, join, or run a dedicated server.

var _name: LineEdit
var _address: LineEdit
var _port: SpinBox
var _team_fill: SpinBox
var _password: LineEdit
var _practice_bots: SpinBox
var _overlay: Control


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var bg := TextureRect.new()
	bg.texture = preload("res://assets/highlands/regicide.png")
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var shade := GradientTexture2D.new()
	shade.gradient = Gradient.new()
	shade.gradient.offsets = PackedFloat32Array([0.0, 0.65, 1.0])
	shade.gradient.colors = PackedColorArray([Color("07111df5"), Color("081522e6"), Color("08152200")])
	var wash := TextureRect.new()
	wash.texture = shade
	wash.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	wash.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	wash.offset_right = 640
	add_child(wash)

	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	scroll.offset_right = 462
	scroll.follow_focus = true
	add_child(scroll)
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(center)
	var col := VBoxContainer.new()
	col.theme = _menu_theme()
	col.custom_minimum_size = Vector2(380, 0)
	col.add_theme_constant_override("separation", 9)
	center.add_child(col)

	var title := Label.new()
	title.text = "REGICIDE"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var lettering := FontVariation.new()
	lettering.base_font = preload("res://assets/highlands/Cinzel.ttf")
	lettering.variation_opentype = { "wght": 650 }
	lettering.spacing_glyph = 2
	title.add_theme_font_override("font", lettering)
	title.add_theme_font_size_override("font_size", 66)
	title.add_theme_color_override("font_color", Color("ffdc96"))
	col.add_child(title)
	var sub := Label.new()
	sub.text = "Steal their crown. Defend your own."
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.add_theme_color_override("font_color", Color("ebdbba"))
	col.add_child(sub)
	col.add_child(HSeparator.new())

	var saved_name := str(Settings.get_value("general", "name"))
	_name = _field(col, "Name", saved_name if saved_name != "" else Net.player_name)
	_address = _field(col, "Server address", str(Settings.get_value("general", "address")))
	_password = _field(col, "Password", "")
	_password.secret = true
	_password.placeholder_text = "only if the server has one"
	var port_row := HBoxContainer.new()
	col.add_child(port_row)
	var port_label := Label.new()
	port_label.text = "Port"
	port_label.custom_minimum_size.x = 130
	port_row.add_child(port_label)
	_port = SpinBox.new()
	_port.min_value = 1024
	_port.max_value = 65535
	_port.value = int(Settings.get_value("general", "port"))
	_port.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	port_row.add_child(_port)

	var fill_row := HBoxContainer.new()
	col.add_child(fill_row)
	var fill_label := Label.new()
	fill_label.text = "Test bots"
	fill_label.custom_minimum_size.x = 130
	fill_label.tooltip_text = "For testing: when hosting, bots fill each team up to this many players. Leave at 0 for real matches."
	fill_row.add_child(fill_label)
	_team_fill = SpinBox.new()
	_team_fill.min_value = 0
	_team_fill.max_value = GameData.TEAM_SIZE
	_team_fill.value = Net.team_fill
	_team_fill.suffix = "per team"
	_team_fill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fill_row.add_child(_team_fill)

	# Single-player practice: host a match against bots.
	var practice := HBoxContainer.new()
	practice.add_theme_constant_override("separation", 8)
	col.add_child(practice)
	var play_bots := Button.new()
	play_bots.text = "Play vs Bots"
	play_bots.add_theme_stylebox_override("normal", _frame("e8bd70", "ffe1a4"))
	play_bots.add_theme_stylebox_override("hover", _frame("ffdb94", "fff0c9"))
	play_bots.add_theme_color_override("font_color", Color("152034"))
	play_bots.add_theme_color_override("font_hover_color", Color("152034"))
	play_bots.add_theme_color_override("font_focus_color", Color("152034"))
	play_bots.tooltip_text = "A practice match on your own computer, with bots on both teams."
	play_bots.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	play_bots.custom_minimum_size.y = 40
	play_bots.pressed.connect(func() -> void:
		_remember()
		Net.password = ""
		Net.player_name = _name.text.strip_edges()
		Net.port = int(_port.value)
		Net.team_fill = int(_practice_bots.value)
		Net.play(Net.Mode.HOST))
	practice.add_child(play_bots)
	_practice_bots = SpinBox.new()
	_practice_bots.min_value = 1
	_practice_bots.max_value = GameData.TEAM_SIZE
	_practice_bots.value = 10
	_practice_bots.suffix = "per team"
	_practice_bots.custom_minimum_size.x = 150
	_practice_bots.tooltip_text = "How many players each team has, counting you."
	practice.add_child(_practice_bots)
	col.add_child(HSeparator.new())

	_button(col, "Host & Play", Net.Mode.HOST)
	_button(col, "Join", Net.Mode.JOIN)
	_button(col, "Dedicated Server (no player)", Net.Mode.DEDICATED)
	col.add_child(HSeparator.new())
	var extras := HBoxContainer.new()
	extras.add_theme_constant_override("separation", 8)
	col.add_child(extras)
	for entry: Array in [["How to play", func() -> void: _open(HelpPanel.new())], ["Settings", func() -> void: _open(SettingsPanel.new())]]:
		var b := Button.new()
		b.text = entry[0]
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(entry[1])
		extras.add_child(b)
	var quit := Button.new()
	quit.text = "Quit"
	quit.pressed.connect(get_tree().quit)
	col.add_child(quit)

	if Net.last_error != "":
		var err := Label.new()
		err.text = Net.last_error
		err.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		err.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		err.add_theme_color_override("font_color", Color(1, 0.45, 0.4))
		col.add_child(err)


## Keep the name, address and port for next time (not the password).
func _remember() -> void:
	Settings.values["general"]["name"] = _name.text.strip_edges()
	Settings.values["general"]["address"] = _address.text.strip_edges()
	Settings.values["general"]["port"] = int(_port.value)
	Settings.save_settings()


func _open(panel: Control) -> void:
	if is_instance_valid(_overlay):
		_overlay.queue_free()
	_overlay = panel
	add_child(panel)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("release_mouse") and is_instance_valid(_overlay):
		_overlay.queue_free()
		_overlay = null
		get_viewport().set_input_as_handled()


func _field(parent: Control, label_text: String, value: String) -> LineEdit:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var l := Label.new()
	l.text = label_text
	l.custom_minimum_size.x = 130
	row.add_child(l)
	var edit := LineEdit.new()
	edit.text = value
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(edit)
	return edit


func _button(parent: Control, text: String, mode: Net.Mode) -> void:
	var b := Button.new()
	b.text = text
	b.pressed.connect(func() -> void:
		_remember()
		Net.password = _password.text
		Net.player_name = _name.text.strip_edges()
		Net.address = _address.text.strip_edges()
		Net.port = int(_port.value)
		Net.team_fill = int(_team_fill.value)
		Net.play(mode))
	parent.add_child(b)


func _frame(fill: String, border: String) -> StyleBoxFlat:
	var frame := StyleBoxFlat.new()
	frame.bg_color = Color(fill)
	frame.border_color = Color(border)
	frame.set_border_width_all(1)
	frame.set_corner_radius_all(3)
	frame.set_content_margin_all(6)
	return frame


func _menu_theme() -> Theme:
	var skin := Theme.new()
	skin.set_stylebox("normal", "Button", _frame("192d40ed", "867557"))
	skin.set_stylebox("hover", "Button", _frame("30465b", "efcc87"))
	skin.set_stylebox("pressed", "Button", _frame("112237", "ffdc96"))
	skin.set_color("font_color", "Button", Color("fff0ce"))
	skin.set_stylebox("normal", "LineEdit", _frame("08131fc9", "425466"))
	skin.set_stylebox("focus", "LineEdit", _frame("0a192b", "f3cc7e"))
	skin.set_color("font_color", "Label", Color("e1e6ed"))
	var rule := StyleBoxLine.new()
	rule.color = Color("c49d5e9c")
	skin.set_stylebox("separator", "HSeparator", rule)
	return skin
