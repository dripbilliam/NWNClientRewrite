extends "res://native_session_world.gd"

# Exercise the regular local stream without initializing a game, HUD, or renderer.
# Only this test owns the two ends of the loopback connection.
var _errors: Array[String] = []
var _deliveries: Array[String] = []
var _writer: StreamPeerTCP
var _post_receive := 0

func native_clock_post_receive() -> void:
	_post_receive += 1
	super.native_clock_post_receive()

func _initialize() -> void:
	call_deferred("_check_link")

func fail(reason: String) -> void:
	report.failure = reason
	closing = true

func receive_ui_protocol(message: Dictionary) -> void:
	_deliveries.append(message.message.text)

func _expect(value: bool, context: String) -> void:
	if not value: _errors.append(context)

func _pair() -> bool:
	if _writer != null:
		_writer.disconnect_from_host()
		_writer = null
	peer.disconnect_from_host()
	var server := TCPServer.new()
	var listen_error := server.listen(0, "127.0.0.1")
	if listen_error != OK:
		_errors.append("Private listener failed: " + error_string(listen_error))
		return false
	peer = StreamPeerTCP.new()
	frames = Frames.new()
	protocol_input_bytes = 0
	protocol_output = preload("res://systems/native_protocol_output.gd").new()
	report = {}
	closing = false
	finish_acknowledged = false
	_finish_last_byte = 0
	session_connection = 7
	authenticated = false
	var expected := "1".repeat(64)
	ticket = {"port":server.get_local_port(), "token":expected}
	var dial := peer.connect_to_host("127.0.0.1", ticket.port)
	if dial != OK:
		_errors.append("Private dial failed: " + error_string(dial))
		return false
	# Let the live client send its hello. A connected peer alone is not
	# evidence that this listener accepted the connection or got the ticket.
	var deadline := Time.get_ticks_msec() + 6000
	var bytes := PackedByteArray()
	while not closing and Time.get_ticks_msec() < deadline:
		_profile_tick()
		if _writer == null and server.is_connection_available():
			_writer = server.take_connection()
			server.stop()
			if _writer == null:
				_errors.append("Private accept failed")
				return false
		if _writer != null and _writer.get_available_bytes() > 0:
			var part := _writer.get_partial_data(_writer.get_available_bytes())
			if part[0] != OK:
				_errors.append("Cannot read client hello")
				return false
			bytes.append_array(part[1])
			if bytes.has(10):
				var hello: Variant = JSON.parse_string(bytes.get_string_from_utf8())
				if hello is Dictionary and hello.get("kind") == "hello" and hello.get("token") == expected \
						and hello.get("connection") == session_connection and hello.get("runtimeFeatures") is Dictionary \
						and authenticated and ticket.is_empty():
					return true
				_errors.append("Wrong local session hello or retained launch ticket")
				return false
		OS.delay_msec(1)
	_errors.append("Missing hello (status %d, accepted %s, bytes %d, authenticated %s, output %s, failure %s)" % [
		peer.get_status(), _writer != null, bytes.size(), authenticated, protocol_output.snapshot(), report.get("failure", "")])
	return false

func _transfer(bytes: PackedByteArray) -> bool:
	if _writer.put_data(bytes) != OK: return false
	for attempt in 1000:
		if peer.get_available_bytes() >= bytes.size(): return true
		OS.delay_msec(1)
	return false

func _test_refused_startup() -> void:
	# Use an ephemeral listener only to allocate a local destination. Close
	# it before dialing so the real StreamPeerTCP refusal arrives on poll.
	var server := TCPServer.new()
	if server.listen(0, "127.0.0.1") != OK:
		_errors.append("Cannot reserve a private startup endpoint")
		return
	var port := server.get_local_port()
	server.stop()
	ticket = {"port":port, "token":"0".repeat(64)}
	# This process owns the test. Shorten only this dial and restore the
	# runtime setting before any other connection or assertion.
	const TIMEOUT := "network/limits/tcp/connect_timeout_seconds"
	var original: int = ProjectSettings.get_setting(TIMEOUT)
	ProjectSettings.set_setting(TIMEOUT, 1)
	peer = StreamPeerTCP.new()
	var dial := peer.connect_to_host("127.0.0.1", port)
	ProjectSettings.set_setting(TIMEOUT, original)
	if dial != OK:
		_errors.append("Cannot exercise a deferred local connection failure")
		return
	var deadline := Time.get_ticks_msec() + 6000
	while peer.get_status() == StreamPeerTCP.STATUS_CONNECTING and not closing and Time.get_ticks_msec() < deadline:
		_profile_tick()
		if peer.get_status() == StreamPeerTCP.STATUS_CONNECTING: OS.delay_msec(1)
	_expect(peer.get_status() in [StreamPeerTCP.STATUS_ERROR, StreamPeerTCP.STATUS_NONE], "No loopback refusal")
	_expect(closing and report.get("failure") == "Local protocol peer is unavailable", "Refused startup stayed open")
	_expect(not authenticated and ticket.is_empty(), "Failed startup retained its admission ticket")
	var loss: Dictionary = report.get("protocol_disconnect", {})
	_expect(loss.get("status") == peer.get_status() and loss.get("output", {}).get("enqueued") == 0, "Refusal lost status or sent a hello")
	ticket.clear()

func _check_link() -> void:
	_test_refused_startup()
	if not _pair():
		_errors.append("Cannot create the private stream")
	else:
		_test_live()
		_test_read_boundary()
		_test_finish()
		await _test_delayed_finish()
		_test_output_failure()
		_test_peer_write_loss()
	if _writer != null: _writer.disconnect_from_host()
	peer.disconnect_from_host()
	for message in _errors: push_error(message)
	if _errors.is_empty(): print("Local HUD stream checks passed")
	quit(0 if _errors.is_empty() else 1)

func _test_live() -> void:
	var line := (JSON.stringify({"connection":session_connection, "kind":"ui-protocol", "message":{"kind":"chat", "text":"Étoile"}}) + "\n").to_utf8_buffer()
	var cut := line.find(0xc3) + 1
	_expect(cut > 1 and _transfer(line.slice(0, cut)), "First part of UTF-8 message")
	_profile_tick()
	_expect(_deliveries.is_empty() and frames.pending.size() == cut, "Delivered an incomplete UI message")
	for tick in 8: _profile_tick()
	_expect(not closing and _deliveries.is_empty() and frames.pending.size() == cut, "Idle socket retired or consumed a partial UTF-8 frame")
	_expect(_transfer(line.slice(cut) + line + line.slice(0, cut)), "Complete and partial messages")
	_profile_tick()
	_expect(_deliveries == ["Étoile", "Étoile"] and frames.pending.size() == cut, "Fragmented UI message lost or duplicated")
	_writer.disconnect_from_host()
	for attempt in 1000:
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED: break
		OS.delay_msec(1)
	_expect(protocol_output.enqueue(line) == OK, "Cannot queue test output")
	_profile_tick()
	var loss: Dictionary = report.get("protocol_disconnect", {})
	_expect(closing and loss.get("incomplete_frame_bytes") == cut, "Missing partial frame at disconnect")
	_expect(loss.get("input_bytes") == 2 * line.size() + cut, "Partial HUD input was lost or counted twice")
	_expect(loss.get("output", {}).get("queued_bytes") == line.size(), "Missing queued output at disconnect")
	_expect(_deliveries.size() == 2 and not finish_acknowledged, "Closed peer delivered stale data")
	print("LOOPBACK_DROP ", JSON.stringify(loss))

func _closed_read() -> bool:
	_writer.disconnect_from_host()
	# Use production frame and finish handling. A real EOF must come from recv.
	for attempt in 1000:
		if closing:
			if not _poll_protocol_finish(): return true
		else:
			_profile_tick()
			if closing: return true
		OS.delay_msec(1)
	return false

func _test_read_boundary() -> void:
	if not _pair():
		_errors.append("Cannot reconnect for read check")
		return
	var line := (JSON.stringify({"connection":session_connection, "kind":"ui-protocol", "message":{"kind":"chat", "text":"Rivière"}}) + "\n").to_utf8_buffer()
	var partial := line.slice(0, line.size() - 1)
	var before := _deliveries.size()
	_expect(_transfer(partial) and _receive_protocol_input(line.size()), "Read short of the availability estimate")
	_expect(frames.pending == partial and _deliveries.size() == before, "Short read changed or dispatched the prefix")
	_expect(_transfer("\n".to_utf8_buffer()) and _receive_protocol_input(2), "Cannot complete the partial line")
	_expect(frames.pending.is_empty() and _deliveries.size() == before + 1 and _deliveries.back() == "Rivière", "Short read lost or padded valid bytes")
	_expect(_transfer(partial) and _receive_protocol_input(line.size()), "Cannot prime interrupted line")
	_expect(_closed_read(), "No read failure on live EOF")
	var detail: Dictionary = report.get("protocol_read_error", {})
	_expect(closing and detail.get("error") == ERR_FILE_EOF and detail.get("closing") == false and detail.get("bytes") == 0, "Missing live EOF failure")
	var loss: Dictionary = report.get("protocol_disconnect", {})
	_expect(loss.get("incomplete_frame_bytes") == partial.size(), "Read failure lost partial size")
	_expect(loss.get("input_bytes") == line.size() + partial.size(), "Short reads counted padding or a previous connection")
	_expect(detail.get("available") in [-1, 0] and detail.get("expected") == 1, "Idle EOF lost the actual byte count")
	_expect(frames.pending == partial and _deliveries.size() == before + 1, "Failed read reached the frame decoder")

func _test_finish() -> void:
	if not _pair():
		_errors.append("Cannot reconnect for incomplete finish")
		return
	var ack := (JSON.stringify({"connection":session_connection, "kind":"finish-ack"}) + "\n").to_utf8_buffer()
	var prefix := ack.slice(0, ack.size() - 1)
	var before := _deliveries.size()
	closing = true
	report.failure = "Original failure"
	_expect(_transfer(prefix) and _poll_protocol_finish(), "Cannot read partial finish")
	_expect(_poll_protocol_finish() and frames.pending == prefix and not finish_acknowledged, "Idle socket lost partial finish")
	_expect(_closed_read(), "No read failure on shutdown EOF")
	_expect(not finish_acknowledged and frames.pending == prefix, "Shutdown accepted a truncated acknowledgement")
	_expect(report.get("protocol_read_error", {}).get("closing") == true and not report.has("protocol_disconnect"), "Shutdown EOF misclassified as live loss")
	_expect(protocol_input_bytes == prefix.size(), "Failed shutdown read changed the received length")
	_expect(report.failure == "Original failure", "Shutdown read error overwrote original failure")
	if not _pair():
		_errors.append("Cannot reconnect for full finish")
		return
	_expect(_transfer(ack) and _receive_protocol_input(ack.size()) and not finish_acknowledged,
		"Accepted acknowledgement during gameplay")
	closing = true
	_expect(_transfer(ack) and _receive_protocol_input(ack.size()) and not finish_acknowledged,
		"Accepted acknowledgement before the shutdown request")
	send({"kind":"finished", "success":true})
	_expect(protocol_output.flush(Callable(peer, "put_partial_data"), 1) == OK and protocol_output.queued_bytes > 0,
		"Missing partial shutdown request")
	_expect(_transfer(ack) and _receive_protocol_input(ack.size()) and not finish_acknowledged,
		"Accepted acknowledgement before the complete shutdown request")
	var stale := (JSON.stringify({"connection":session_connection - 1, "kind":"finish-ack"}) + "\n").to_utf8_buffer()
	_expect(_transfer(stale) and _poll_protocol_finish(), "Cannot check prior session acknowledgement")
	_expect(not finish_acknowledged and report.get("stale_session_messages") == 1, "Old connection acknowledged the new session")
	var late := (JSON.stringify({"connection":session_connection, "kind":"ui-protocol", "message":{"kind":"chat", "text":"late"}}) + "\n").to_utf8_buffer()
	_expect(_transfer(late + prefix) and _poll_protocol_finish(), "Cannot read mixed shutdown batch")
	_expect(not finish_acknowledged and _deliveries.size() == before and frames.pending == prefix, "Shutdown routed late HUD data")
	_expect(_transfer("\n".to_utf8_buffer()) and _poll_protocol_finish(), "Cannot receive final delimiter")
	_expect(finish_acknowledged and frames.pending.is_empty() and report == {"stale_session_messages":1}, "Complete acknowledgement missing on a new connection")

func _test_delayed_finish() -> void:
	if not _pair():
		_errors.append("Cannot reconnect for delayed finish")
		return
	closing = true
	send({"kind":"finished", "success":true})
	# Start the production wait. Deliver the reply after the first empty read,
	# then hold this headless test's update until the ordinary deadline passes.
	_wait_for_protocol_finish()
	var ack := (JSON.stringify({"connection":session_connection, "kind":"finish-ack"}) + "\n").to_utf8_buffer()
	_expect(protocol_output.queued_bytes == 0 and not finish_acknowledged, "Finish did not flush before waiting")
	_expect(_transfer(ack), "Cannot deliver the pending reply")
	OS.delay_msec(2050)
	await process_frame
	_expect(report.get("protocol_finish_ack", false) and not report.has("protocol_finish_wait")
		and report.get("protocol_finish_buffered_bytes") == ack.size() and protocol_input_bytes == ack.size()
		and frames.pending.is_empty(), "Missed a complete acknowledgement queued before the deadline")

func _test_output_failure() -> void:
	if not _pair():
		_errors.append("Cannot reconnect for output limit")
		return
	# A full local queue is a terminal send failure, not a remote disconnect.
	protocol_output.maximum_bytes = 4
	send({"kind":"finished", "success":false})
	var original: Dictionary = report.get("protocol_write_error", {}).duplicate(true)
	var before := _post_receive
	_profile_tick()
	_expect(closing and _post_receive == before, "Failed output still entered gameplay")
	_expect(not report.has("protocol_disconnect") and peer.get_status() == StreamPeerTCP.STATUS_CONNECTED,
			"Local queue failure classified as a socket loss")
	_expect(original.get("error") == ERR_OUT_OF_MEMORY and original.has("bytes"), "Missing initial queue refusal")
	var prior: String = report.get("failure", "")
	closing = true
	send({"kind":"finished", "success":true})
	_expect(not _poll_protocol_finish() and report.get("protocol_write_error") == original,
			"Finish replaced the first output failure")
	_expect(prior == "Local protocol output failed" and report.get("failure") == prior,
			"Failed close changed the reason")

func _test_peer_write_loss() -> void:
	if not _pair():
		_errors.append("Cannot reconnect for peer write failure")
		return
	# Close the private host with unread client data. Do not call poll/read
	# on the client while waiting for the first rejected nonblocking send.
	var data := "private message\n".to_utf8_buffer()
	_expect(protocol_output.enqueue(data) == OK, "Missing pre-close message")
	flush_protocol_output()
	for attempt in 1000:
		if _writer.get_available_bytes() > 0: break
		OS.delay_msec(1)
	_expect(_writer.get_available_bytes() > 0, "Host never received the test message")
	_writer.disconnect_from_host()
	for attempt in 1000:
		if protocol_output.failure != OK or closing: break
		if protocol_output.queued_bytes == 0: protocol_output.enqueue(data)
		flush_protocol_output()
		if protocol_output.failure == OK: OS.delay_msec(1)
	var loss: Dictionary = report.get("protocol_disconnect", {})
	_expect(protocol_output.failure != OK and peer.get_status() == StreamPeerTCP.STATUS_NONE, "Missing failed socket write")
	_expect(closing and report.get("failure") == "Local protocol output failed", "Failed socket write did not retire the client")
	_expect(loss.get("output", {}).get("failure") == protocol_output.failure and loss.get("status") == peer.get_status()
			and loss.get("output", {}).get("queued_bytes") == data.size(), "Lost unsent data at the first socket failure")
	_expect(not report.has("protocol_read_error") and not finish_acknowledged, "Write failure fabricated an incoming message")
	print("LOOPBACK_WRITE_DROP ", JSON.stringify(loss))
