extends RefCounted
# Base styles for NWNAnalog's custom tools and windows.
const WHITE:=Color("eee6d2")
const GOLD:=Color("ac824a")
const DIM:=Color("777268")
const PICKER_GOLD=Color("d8b676")
const PICKER_IVORY=Color("eee5d1")
static func flat(fill: Color,border: Color=Color.TRANSPARENT,padding: float=0) -> StyleBoxFlat:
	var style:=StyleBoxFlat.new(); style.bg_color=fill; style.border_color=border; style.set_border_width_all(1 if border.a>0 else 0); style.set_content_margin_all(padding); return style
static func style_option_headings(headings: Array[Label]) -> void:
	var header_style := flat(Color("1a1b16"), Color("565043"), 6)
	for heading in headings:
		heading.add_theme_stylebox_override("normal", header_style)
		heading.add_theme_color_override("font_color", Color("e4c890"))
static func base_theme() -> Theme:
	var result:=Theme.new(); result.default_font_size=14
	for kind in ["Button","OptionButton","CheckBox","CheckButton","Label","LineEdit","TextEdit","PopupMenu","Tree","TabBar","TabContainer","RichTextLabel","ProgressBar","TooltipLabel"]:
		for name in ["font_color","font_hover_color","font_pressed_color","font_focus_color","font_hover_pressed_color","font_selected_color","default_color"]: result.set_color(name,kind,WHITE)
		result.set_color("font_disabled_color",kind,DIM); result.set_color("font_unselected_color",kind,Color("b9ac91"))
		result.set_color("font_shadow_color",kind,Color.BLACK); result.set_constant("shadow_offset_x",kind,1); result.set_constant("shadow_offset_y",kind,1)
	for kind in ["Button","OptionButton"]:
		for state in ["normal","hover","pressed","disabled","focus"]:
			result.set_stylebox(state,kind,flat(Color("100d09"),GOLD if state in ["hover","focus"] else Color("665030"),8))
	for kind in ["PanelContainer","PopupMenu","TooltipPanel"]: result.set_stylebox("panel",kind,flat(Color("090a08f5"),GOLD,16 if kind=="PanelContainer" else 8))
	for kind in ["LineEdit","TextEdit"]:
		for state in ["normal","focus","read_only"]: result.set_stylebox(state,kind,flat(Color("070906"),GOLD if state=="focus" else Color("645334"),8))
		result.set_color("caret_color",kind,WHITE); result.set_color("selection_color",kind,Color("61502d"))
	for state in ["panel","tab_selected","tab_unselected","tab_hovered","tab_disabled","tab_focus"]: result.set_stylebox(state,"TabContainer",flat(Color("11120e") if state=="tab_selected" else Color("080a07"),GOLD if state in ["tab_selected","tab_focus"] else Color("55462e"),10))
	result.set_stylebox("panel","Tree",flat(Color("070906"),Color("645334"),6)); result.set_stylebox("selected","Tree",flat(Color("3f3521"),GOLD,2)); result.set_stylebox("selected_focus","Tree",flat(Color("4e4027"),GOLD,2))
	result.set_stylebox("background","ProgressBar",flat(Color("080a07"),Color("645334"),2)); result.set_stylebox("fill","ProgressBar",flat(Color("98733d")))
	for kind in ["HScrollBar","VScrollBar"]:
		result.set_stylebox("scroll",kind,flat(Color("100d09"),Color("55462e"),2))
		for state in ["grabber","grabber_highlight","grabber_pressed"]: result.set_stylebox(state,kind,flat(Color("98733d"),GOLD,4))
	for kind in ["CheckBox","CheckButton"]:
		for state in ["normal","hover","pressed","hover_pressed","disabled","focus"]: result.set_stylebox(state,kind,flat(Color.TRANSPARENT,Color.TRANSPARENT,4))
	result.set_constant("separation","VBoxContainer",12); result.set_constant("separation","HBoxContainer",12)
	result.set_stylebox("separator","HSeparator",flat(Color("655132")))
	return result
static func picker_box(color: Color,border: Color=Color.TRANSPARENT,radius: int=8) -> StyleBoxFlat:
	var style:=flat(color,border,16); style.set_corner_radius_all(radius); return style
static func picker_theme() -> Theme:
	# The user-approved immediate picker has its own named design variants;
	# controls still come from the common builder and styling lives here.
	var result:=Theme.new()
	for variant in ["PickerButton","PickerPrimary","PickerRow","PickerSelectedRow"]:
		result.set_type_variation(variant,"Button")
		var primary: bool=variant=="PickerPrimary"; var row: bool=variant in ["PickerRow","PickerSelectedRow"]; var selected: bool=variant=="PickerSelectedRow"
		result.set_stylebox("normal",variant,picker_box(Color("293f49") if selected else Color("14222d") if row else Color("a77b38") if primary else Color("182630"),PICKER_GOLD if selected else Color.TRANSPARENT if row else Color("d0aa69") if primary else Color("35444c"),5))
		result.set_stylebox("hover",variant,picker_box(Color("2b424f") if row else Color("c3944b") if primary else Color("243a46"),PICKER_GOLD,5))
		result.set_stylebox("pressed",variant,picker_box(Color("334a53") if row else Color("6f4b22") if primary else Color("10202a"),PICKER_GOLD,5))
		result.set_stylebox("disabled",variant,picker_box(Color("101b24") if row else Color("171e24"),Color.TRANSPARENT if row else Color("30373b"),5))
		if not row:
			result.set_color("font_color",variant,Color("19150f") if primary else PICKER_IVORY); result.set_color("font_disabled_color",variant,Color("727a7e")); result.set_font_size("font_size",variant,16)
	return result
