extends SceneTree
const Labels=preload("res://systems/native_render/protocol_profile_labels.gd")
const Profile=preload("res://systems/native_render/frame_profile.gd")
var checks:=0
var failures: Array=[]
func _initialize() -> void:call_deferred("run")
func check(value: bool,label: String) -> void:
	checks+=1
	if not value:failures.append(label)
func run() -> void:
	var report:=""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="):report=arg.substr(9)
	if report.is_empty() or FileAccess.file_exists(report):quit(2);return
	check(Labels.message_kind("replay-movement-input")=="replay-movement-input","Replay preview work has its own label")
	check(Labels.message_kind("movement")=="movement" and Labels.message_kind("drive-ack")=="drive-ack","Live movement and acknowledgments stay distinct")
	check(Labels.message_kind("native-clock-protocol")=="native-clock-protocol" and Labels.message_kind("raw-tile-visibility")=="raw-tile-visibility","Clock and visibility work stay distinct")
	var unexpected: Dictionary={}
	for id in 200:unexpected[Labels.message_kind("untrusted-"+str(id))]=true
	check(unexpected.keys()==["other"] and Labels.message_kind("")=="other","Arbitrary message names cannot grow metric cardinality")
	check(Labels.outgoing_encode_labels("observed") != Labels.outgoing_encode_labels("drive")
		and Labels.outgoing_encode_labels("raw-world-accepted") != Labels.outgoing_encode_labels("raw-world-motion-accepted"),
		"Outbound observations, drive and both acknowledgements have distinct labels")
	check(Labels.outgoing_encode_labels("untrusted-123") == Labels.outgoing_encode_labels("")
		and Labels.outgoing_encode_labels("untrusted-456") == Labels.outgoing_encode_labels("other"),
		"Unexpected outbound kinds use the finite fallback group")
	var profile:=Profile.new();profile.viewport=root
	Profile.enabled=true;Profile.phase_frame=Engine.get_process_frames()
	Profile.phases={"callback_root":2.0,"protocol_apply":1.5,"protocol_message_replay-movement-input_ms":1.2,"protocol_message_movement_ms":.3,"callback_light_history":3.0,"light_history_registry":2.0,"light_history_view_ms":.1,"light_history_input_poll_ms":1.7,"light_history_input_apply_ms":.2,"light_history_solver":.4,"light_history_publication":.6}
	Profile.collected_frame = -1
	Profile.phases.root_post_receive_ms = 0.3
	Profile.phases.root_post_receive_visibility_ms = 0.2
	Profile.phases.instance_ready_signal_ms = 17.384
	Profile.phases.instance_ready_visibility_model_ms = 0.18
	Profile.phases.count_instance_ready_signals = 2
	Profile.postdraw_phases.instance_ready_effect_texture_ms = 0.12
	Profile.finish_protocol_encode("observed", Time.get_ticks_usec() - 800, 2048)
	Profile.finish_protocol_encode("untrusted-123", Time.get_ticks_usec() - 400, 19)
	var now:=Time.get_ticks_usec();profile.previous=now-10000;profile.frame_started=now-6000
	var row:=profile.collect(now)
	check(is_equal_approx(row.accounted_callback_ms,5.0) and is_equal_approx(row.unattributed_callback_ms,1.0),"New child spans do not inflate disjoint callback totals")
	check(is_equal_approx(row.light_history_view_ms+row.light_history_input_poll_ms+row.light_history_input_apply_ms,row.light_history_registry),"Registry boundary children survive collection")
	check(is_equal_approx(row["protocol_message_replay-movement-input_ms"]+row.protocol_message_movement_ms,row.protocol_apply),"Replay and live message children survive separately")
	check(is_equal_approx(row.root_post_receive_ms, 0.3) and is_equal_approx(row.root_post_receive_visibility_ms, 0.2),
		"Post-receive and its visibility child survive collection")
	check(is_equal_approx(row.protocol_encode, row.protocol_encode_observed_ms + row.protocol_encode_other_ms),
		"Outbound child times sum to the original aggregate")
	check(row.count_protocol_encode_observed == 1 and row.protocol_encoded_observed_bytes == 2048
		and row.count_protocol_encode_other == 1 and row.protocol_encoded_other_bytes == 19,
		"Outbound summaries retain encoded byte and message counts")
	profile.retain_hitch(row, now - 10000, now, 10.0)
	var hitch: Dictionary = profile.hitch_snapshot().latest
	check(hitch.protocol_outgoing.observed.bytes == 2048 and hitch.protocol_outgoing.other.count == 1
		and hitch.phases.all(func(span): return not str(span.phase).begins_with("protocol_encode_")),
		"Hitches expose outbound categories without duplicating their aggregate in ranked phases")
	check(hitch.instance_registration.instance_ready_signal_ms == 17.384
		and hitch.instance_registration.count_instance_ready_signals == 2
		and hitch.instance_registration.instance_ready_visibility_model_ms == 0.18
		and hitch.instance_registration.postdraw_instance_ready_effect_texture_ms == 0.12
		and hitch.phases.all(func(span): return str(span.phase) != "instance_ready_visibility_model_ms"),
		"Hitch evidence retains small registration listeners and separates the post-draw interval")
	for name in hitch.instance_registration:
		row.erase(name)
	profile.retain_hitch(row, now - 10000, now, 10.0)
	check(not profile.hitch_snapshot().latest.has("instance_registration"),
		"Frames without instance registration do not attach an empty breakdown")
	Profile.finish_protocol_encode("drive", Time.get_ticks_usec() - 200, 50)
	check(Profile.postdraw_phases.get("protocol_encoded_drive_bytes") == 50 and not Profile.phases.has("protocol_encoded_drive_bytes"),
		"Encoding after collection is retained with the post-draw spans")
	Profile.enabled=false;Profile.phases.clear();Profile.postdraw_phases.clear()
	Profile.finish("light_history_input_poll_ms",Profile.begin())
	Profile.finish_protocol_encode("observed", Time.get_ticks_usec() - 100, 2048)
	check(Profile.phases.is_empty() and Profile.postdraw_phases.is_empty(),"Disabled instrumentation publishes no new timing data")
	profile.free()
	var result:={"success":failures.is_empty(),"checks":checks,"failures":failures,"publicConnections":0,"scope":"Finite message attribution and overlapping child-span accounting; no gameplay or FPS claim"}
	var file:=FileAccess.open(report,FileAccess.WRITE);file.store_string(JSON.stringify(result));file.close();print(JSON.stringify(result));quit(0 if failures.is_empty() else 1)
