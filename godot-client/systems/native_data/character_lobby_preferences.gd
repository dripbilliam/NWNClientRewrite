extends RefCounted
# ConfigWindow registers true. CPlayModulePanel previews the value and saves on close.
const SECTION:="game.character-generation"
const KEY:="show-pregenerated"
const DEFAULT:=true
var path:=""
var show_pregenerated:=DEFAULT
var chooser_preview: Variant=null
var failure:=""
var writes:=0
func open_file(value: String, previous_path: String="") -> void:
	path=value; show_pregenerated=DEFAULT; chooser_preview=null; failure=""; writes=0
	var saved:=ConfigFile.new()
	for candidate in [path,previous_path]:
		if candidate.is_empty() or not FileAccess.file_exists(candidate): continue
		if saved.load(candidate)!=OK:
			if candidate==path: failure="Could not read character-list preferences."
			return
		if not saved.has_section_key(SECTION,KEY): continue
		var checked: Variant=saved.get_value(SECTION,KEY)
		if checked is bool: show_pregenerated=checked
		elif candidate==path: failure="Saved pregenerated-character preference is not a boolean."
		return

func chooser_value() -> bool:
	return show_pregenerated if chooser_preview==null else chooser_preview

func save_chooser_preview() -> bool:
	var value:=chooser_value()
	chooser_preview=null
	return value==show_pregenerated or save(value)

func accept_saved(value: bool) -> void:
	show_pregenerated=value
	chooser_preview=null
	if not path.is_empty(): writes+=1

func stage_save(saved: ConfigFile,value: bool) -> Error:
	if not failure.is_empty(): return ERR_INVALID_DATA
	if not saved.get_value(SECTION,KEY,DEFAULT) is bool: return ERR_INVALID_DATA
	saved.set_value(SECTION,KEY,value)
	return OK

func save(value: bool) -> bool:
	if path.is_empty(): accept_saved(value); return true
	# Preserve unrelated settings, including changes made since the chooser opened.
	var saved:=ConfigFile.new()
	var result:=saved.load(path)
	if result==OK or result==ERR_FILE_NOT_FOUND:
		result=stage_save(saved,value)
		if result==OK:
			var target:=ProjectSettings.globalize_path(path)
			var temporary:=target+".%d.chooser.tmp"%OS.get_process_id()
			result=saved.save(temporary)
			if result==OK: result=DirAccess.rename_absolute(temporary,target)
			if result!=OK and FileAccess.file_exists(temporary): DirAccess.remove_absolute(temporary)
	if result!=OK:
		if failure.is_empty(): failure="Could not save character-list preferences. "+error_string(result)
		return false
	accept_saved(value)
	return true
func snapshot() -> Dictionary:
	return {"path":path,"show_pregenerated":show_pregenerated,"failure":failure,"writes":writes,"persistent":not path.is_empty(),"native_only":true}
