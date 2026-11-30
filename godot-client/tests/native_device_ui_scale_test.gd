extends SceneTree

const NativeWindowSettings=preload("res://systems/native_window_settings.gd")
const Policy=preload("res://systems/native_data/video_options_layout.gd")

class Probe extends "res://native_session_world.gd":
	var packets: Array[Dictionary]=[]
	var resets:=0
	func run() -> void: pass
	func reset_session() -> void: resets+=1
	func _send_profiled(value: Dictionary) -> void: packets.append(value.duplicate(true))

func _initialize() -> void:
	call_deferred("check_scale")

func check_scale() -> void:
	var arguments:=OS.get_cmdline_user_args()
	if arguments.size()!=1 or not arguments[0].is_absolute_path():
		printerr("Private preferences path required")
		quit(1)
		return
	var preferences:=ConfigFile.new()
	preferences.set_value("interface","ui_scale",1.3)
	if preferences.save(arguments[0])!=OK:
		printerr("Private preferences could not be saved")
		quit(1)
		return
	root.size=Vector2i(1280,800)
	var settings:=NativeWindowSettings.new()
	root.add_child(settings)
	settings.configure(root,arguments[0])
	var server:=TCPServer.new()
	var client:=Probe.new()
	var errors: Array[String]=[]
	var bound:=server.listen(0,"127.0.0.1")
	if bound!=OK: errors.append("Private loopback listen failed")
	if bound==OK and client.peer.connect_to_host("127.0.0.1",server.get_local_port())!=OK:
		errors.append("Private loopback connect failed")
	var deadline:=Time.get_ticks_msec()+2000
	while errors.is_empty() and not server.is_connection_available() and Time.get_ticks_msec()<deadline:
		client.peer.poll()
		await process_frame
	client.peer.poll()
	var accepted:=server.take_connection()
	if accepted==null or client.peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED:
		errors.append("Private loopback did not connect")
	client.window_settings=settings
	settings.changed.connect(client.publish_ui_scale)
	client.authenticated=true
	client.send({"kind":"hello"})
	client.publish_ui_scale()
	if client.packets.size()!=1 or client.packets[0].kind!="hello" or client.packets[0].connection!=0 or client.packets[0].get("guiScalePercent")!=130:
		errors.append("1.3 configured scale did not appear once in the authenticated hello")
	var applied: Dictionary=Policy.scale_update(root.size.x,root.size.y,Policy.f(1.3),1.0)
	if settings.applied_scale!=float(applied.scale) or root.content_scale_factor!=float(applied.scale):
		errors.append("Canvas sizing departed from the existing float32 policy")
	if not settings.apply_choice(1.0): errors.append("Scale change did not apply")
	settings.changed.emit()
	if client.packets.size()!=2 or client.packets[1]!={"kind":"device-ui-scale","connection":0,"guiScalePercent":100}:
		errors.append("Changed scale was omitted or duplicated")
	client.accept_connection({"kind":"session-reset","connection":1})
	client.publish_ui_scale()
	client.publish_ui_scale()
	if client.resets!=1 or client.packets.size()!=3 or client.packets[2]!={"kind":"device-ui-scale","connection":1,"guiScalePercent":100}:
		errors.append("Reconnect did not reset the reporting scope")
	if client.accept_connection({"kind":"session-reset","connection":0}):
		errors.append("Retired scope was accepted")
	client.args["offline-replay"]="true"
	client.accept_connection({"kind":"session-reset","connection":2})
	client.publish_ui_scale()
	client.send({"kind":"hello"})
	if client.packets.size()!=4 or client.packets[3].kind!="hello" or client.packets[3].connection!=2 or client.packets[3].has("guiScalePercent"):
		errors.append("The offline replay emitted a device property")
	client.peer.disconnect_from_host()
	server.stop()
	settings.queue_free()
	client.free()
	if errors.is_empty():
		print("NWN-179 scale PASS. Saved 1.3 => 130, 1.0 => 100, unique changes, new scope, prior scope rejected, original canvas clamp="+str(applied.scale))
	else:
		for problem in errors: printerr(problem)
	quit(0 if errors.is_empty() else 1)
