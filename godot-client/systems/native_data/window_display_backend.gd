extends RefCounted
# Windows broker for the current Godot HWND. Its pipe keeps the display lease
# alive, and kernel handle cleanup restores the display if the client exits.
const DIRECTORY := "res://.cache/native-window"
const BINARY := "nwn-window-modes.exe"
const SOURCE := "native/window_modes.c"
const BUILDER := "tools/build-window-modes.ps1"
const TIMEOUT_MS := 5000
const INSTALLED_DISCOVERY_SHA := "28464543d739580b003b0db4055ef159fc2450b4f6f4aa78ccb6e4649faa0258"

var executable := ""
var pipe: FileAccess
var pid := 0
var receive := ""
var deadline := 0

static func query(directory: String) -> Dictionary:
	var path := ProjectSettings.globalize_path(directory.path_join(BINARY))
	if not FileAccess.file_exists(path): return {"error":"Native display mode service is not built"}
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(directory.path_join("build-manifest.json")))
	var binary := FileAccess.get_sha256(path)
	if not manifest is Dictionary or str(manifest.get("binary","")) != binary:
		return {"error":"Native display mode service needs rebuilding"}
	var compiled_for_current_source := (str(manifest.get("source","")) == FileAccess.get_sha256("res://"+SOURCE)
		and str(manifest.get("builder","")) == FileAccess.get_sha256("res://"+BUILDER))
	if not compiled_for_current_source and binary != INSTALLED_DISCOVERY_SHA:
		return {"error":"Native display mode service needs rebuilding"}
	var output: Array=[]
	var code:=OS.execute(path,[],output,false,false)
	var value: Variant=JSON.parse_string("".join(output))
	if code!=0 or not value is Dictionary or not value.get("readOnly",false) or int(value.get("errors",1))!=0:
		return {"error":"Native display mode discovery failed"}
	return {
		"error":"",
		"screens":value.get("screens",[]),
		"sources":{SOURCE:manifest.source,BUILDER:manifest.builder},
		"binary":manifest.binary,
		"executable":path if compiled_for_current_source else ""
	}

func open(window: Window) -> bool:
	if pipe!=null: return true
	var hwnd := DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE,window.get_window_id())
	if hwnd==0 or executable.is_empty(): return false
	var child := OS.execute_with_pipe(executable,["--lease",str(hwnd),str(OS.get_process_id())],false)
	pid=int(child.get("pid",0))
	pipe=child.get("stdio")
	return pipe!=null and pid>0

func send(command: String) -> bool:
	if pipe==null or deadline!=0: return false
	if not pipe.store_string(command+"\n"):
		close()
		return false
	deadline=Time.get_ticks_msec()+TIMEOUT_MS
	return true

func select(row: Dictionary) -> bool:
	return send("set %d %d %d %d %s"%[row.width,row.height,row.refresh,row.depth,row.device])

func poll() -> Dictionary:
	if pipe==null or deadline==0: return {}
	if not OS.is_process_running(pid): return failed("The display mode service ended")
	var available := pipe.get_length()
	if available>0:
		receive+=pipe.get_buffer(mini(available,2048)).get_string_from_utf8()
		var newline:=receive.find("\n")
		if newline>=0:
			var response: Variant=JSON.parse_string(receive.left(newline))
			receive=receive.substr(newline+1)
			deadline=0
			if response is Dictionary and response.has("status") and response.has("leased"): return response
			return failed("Invalid response from the display mode service")
	if Time.get_ticks_msec()>=deadline:
		return failed("The display mode service did not finish")
	return {}

func failed(message: String) -> Dictionary:
	close()
	return {"status":-1,"leased":false,"error":message,"service_lost":true}

func close() -> void:
	# Release the pipe, never terminate the broker while it owns a monitor.
	pipe=null
	pid=0
	deadline=0
	receive=""
