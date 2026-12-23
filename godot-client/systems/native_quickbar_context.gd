extends CanvasLayer
## This layer only orders modal input. CX owns the edit document and Examine.
var desktop
var edit
var scope: Dictionary={}
var macro: Dictionary={}
var stage:=""
var closed:=false

func configure(owner) -> void:
	desktop=owner
	layer=101
	edit=preload("res://tools/alloy/cx_edit_popup.gd").new()
	add_child(edit)
	edit.configure(self)
	edit.finished.connect(edited)

func clear() -> void:
	if is_instance_valid(edit):edit.dismiss()
	if is_instance_valid(desktop) and is_instance_valid(desktop.owner_ui):
		var panel=desktop.owner_ui.examine
		if is_instance_valid(panel) and panel.state.get("type")=="shortcut":panel.reset()
	scope.clear();macro.clear();stage=""

func information_icon(value: Dictionary,model: Dictionary) -> String:
	if int(value.binding.get("type",0))==10:return str(desktop.shortcut_row(value.binding).icon)
	return str(model.get("icon",""))

func examine(value: Dictionary,model: Dictionary) -> void:
	clear()
	if closed or model.is_empty() or not desktop.shortcut_scope_valid(value):return
	desktop.owner_ui.examine.present_shortcut(value,model)

func edit_macro(value: Dictionary,part: String="new") -> void:
	clear()
	if closed or not desktop.shortcut_scope_valid(value):return
	scope=value.duplicate(true);macro=value.binding.duplicate(true) if int(value.binding.get("type",0))==18 else {"type":18,"commandLine":"","commandLabel":""}
	stage="new-label" if part=="new" else "line" if part=="line" else "label";show_edit()

func identity() -> Array:return [scope.get("generation"),scope.get("area"),scope.get("actor"),scope.get("index"),stage]

func show_edit() -> void:
	var line:=stage=="line"
	var value:=str(macro.get("commandLine" if line else "commandLabel",""))
	var prompt:=6628 if line else 6679
	edit.open_stage(value,prompt,identity())

func edited(accepted: bool,value: String,ticket: Array) -> void:
	if closed or scope.is_empty() or ticket!=identity() or not desktop.shortcut_scope_valid(scope):clear();return
	if not accepted:clear();return
	macro["commandLine" if stage=="line" else "commandLabel"]=value
	if stage=="new-label":stage="line";show_edit();return
	var index:=int(scope.index);var binding:=macro.duplicate(true);clear();desktop.assign(index,binding)

func _process(_delta: float) -> void:
	if not scope.is_empty() and not desktop.shortcut_scope_valid(scope):clear()

func blocks_pointer(point: Vector2) -> bool:
	return not closed and is_instance_valid(edit) and edit.pick(point)>=0

func close() -> void:
	if closed:return
	clear();closed=true
	if is_instance_valid(edit):edit.close()
	desktop=null

func _exit_tree() -> void:close()
