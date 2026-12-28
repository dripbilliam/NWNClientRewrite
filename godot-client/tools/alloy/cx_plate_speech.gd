extends RefCounted
# Transport only. A localized line can arrive before its TLK or its speaker.
# Keep its original receipt until disclosure catches up. CX owns the bubble
# queue, channel policy, formatting, expiration and active speaker state.
const Scope = preload("res://systems/native_data/overhead_speech_scope.gd")
const Receipt = preload("res://systems/native_data/ordinary_speech_text_receipt.gd")
const Codec = preload("res://systems/native_data/native_text_encoding.gd")

var _pending: Array[Dictionary] = []
var _delivered: Dictionary = {}
var _scope: Array = []
var _revision := 0

func clear() -> void:
	_revision += 1
	_pending.clear()
	_delivered.clear()
	_scope = []

func _admit(current: Dictionary, metadata: Variant) -> Dictionary:
	if not Scope.valid_header(metadata) or metadata.source == null: return {}
	if not Scope.integer(current.get("connection"), 0, Scope.MAX_SAFE) or current.connection != metadata.connection: return {}
	# An event never supplies the client's connection or advances its generation.
	# If the initial snapshot hasn't arrived, validate again when it does.
	var waiting := current.get("generation") == null
	var scope := Scope.context(current.connection, metadata.generation if waiting else current.generation,
			metadata.areaId if waiting else current.get("areaId"))
	var event := Scope.event({"nativeTextEvent": metadata}, scope)
	if not event.get("anchor", false): return {}
	if not waiting: _enter(event.scope)
	if event.scope == _scope and int(event.serial) <= int(_delivered.get(event.source.id, 0)): return {}
	return event

func _enter(scope: Array) -> void:
	if scope == _scope: return
	_revision += 1
	_scope = scope
	_delivered.clear()
	_pending = _pending.filter(func(line): return line.event.scope == scope)

# A new tenant's packet can precede removal of the previous occupant.
# Never discard all pending messages for a numeric ID.
func withdraw(current: Dictionary, witness: Array) -> void:
	if _pending.is_empty() or witness.size() != 3: return
	var admitted := Scope.context(current.get("connection"), current.get("generation"), current.get("areaId"))
	if not admitted.ready: return
	var scope := [admitted.connection, admitted.generation, admitted.areaId]
	for index in range(_pending.size() - 1, -1, -1):
		if _pending[index].has("highlight"): continue
		var event: Dictionary = _pending[index].event
		if event.scope == scope and event.witness == witness:
			_pending.remove_at(index)
			_revision += 1

func receive(current: Dictionary, receipt: Dictionary) -> String:
	var message: Dictionary = receipt.get("message", {})
	if message.get("kind") != "server-speech" or not Scope.integer(message.get("channel"), 0, 255): return ""
	var event := _admit(current, message.get("nativeTextEvent"))
	if event.is_empty() or event.source.id != message.get("objectId"): return ""
	return _enqueue({"event":event, "receipt":receipt, "channel":int(message.channel)})

func quick_chat(current: Dictionary, metadata: Dictionary, body: String, raw: PackedByteArray) -> String:
	var event := _admit(current, metadata)
	if event.is_empty(): return ""
	if raw.is_empty():
		var encoded := Codec.encode(body, 0, true, true)
		if not encoded.ready: return encoded.reason
		raw = encoded.bytes
	# The SSF sender supplies a fixed second and has no chat channel.
	return _enqueue({"event":event, "channel":-1, "bytes":raw, "forced":1.0})

# Preserve area input order between receipts. Only CX decides whether
# an area event dismisses a pending or already visible bubble.
func highlight(current: Dictionary, enabled: bool) -> String:
	var scope := Scope.context(current.get("connection"), current.get("generation"), current.get("areaId"))
	if not scope.ready: return ""
	_enter([scope.connection, scope.generation, scope.areaId])
	if _pending.size() >= 512: return "Pending CX speech receipts exhausted"
	_pending.append({"event":{"scope":_scope}, "highlight":enabled})
	return ""

func _enqueue(line: Dictionary) -> String:
	for pending in _pending:
		if not pending.has("highlight") and pending.event.serial == line.event.serial and pending.event.scope == line.event.scope: return ""
	if _pending.size() >= 512: return "Pending CX speech receipts exhausted"
	line.received = Time.get_ticks_msec()
	_pending.append(line)
	return ""

func _resolve(line: Dictionary, text, current: Dictionary) -> Dictionary:
	var receipt: Dictionary = line.receipt
	if line.channel in Receipt.CHANNELS:
		var resolved := Receipt.prepare(receipt, text, current)
		if not resolved.get("ready", false) or resolved.has("bytes"): return resolved
		var encoded := Codec.encode(resolved.body, receipt.language, true, true)
		encoded.forced = resolved.forced
		return encoded
	var value: Variant = receipt.message.get("text")
	if not (value is String or value is Dictionary and value.get("text") is String):
		return {"reason":"Invalid received speech literal"}
	var literal := Receipt.present_literal(receipt, text.raw(value, 0))
	var wire: bool = receipt.message.nativeTextEvent.get("nativeByteProjection") == "windows-1252"
	var result := Codec.encode(literal, 0, not wire, not wire)
	result.forced = 0.0
	return result

# submit receives the original scoped event and only the input to CX's
# popup call. It returns an error string on failure. No caption is retained.
func deliver(current: Dictionary, text, submit: Callable, source_ready := Callable(), submit_highlight := Callable()) -> String:
	var scope := Scope.context(current.get("connection"), current.get("generation"), current.get("areaId"))
	if not scope.ready: return ""
	_enter([scope.connection, scope.generation, scope.areaId])
	var waiting: Array[Dictionary] = []
	var deferred := {}
	var revision := _revision
	for index in _pending.size():
		var line := _pending[index]
		if line.has("highlight"):
			# An area input is ordered against every speaker. Keep it and
			# the rest of this batch until earlier receipts resolve or retire.
			if not waiting.is_empty():
				waiting.append_array(_pending.slice(index))
				break
			if not submit_highlight.is_valid(): return "CX speech highlight receiver unavailable"
			var failure: String = submit_highlight.call(line.highlight)
			if not failure.is_empty() or _revision != revision: return failure
			continue
		var event: Dictionary = line.event
		var id: int = event.source.id
		if int(event.serial) <= int(_delivered.get(id, 0)): continue
		var row: Dictionary = text.objects.get(id, {})
		var matched := Scope.received_source(event, row, scope)
		if matched.get("retired", false): continue
		# Both native and disclosure serials advance monotonically. An older
		# snapshot may catch up. A newer tenant cannot yield the old receipt.
		if matched.get("mismatch", false) and row.get("id") == id:
			var native: Variant = row.get("nativeLifetime")
			var known: Variant = row.get("clientKnownLifetime")
			if Scope.integer(native, 1, Scope.MAX_SAFE) and native > event.source.nativeLifetime: continue
			if Scope.integer(known, 1, Scope.MAX_SAFE) and known > event.source.knownLifetime: continue
		# A later literal cannot advance the same speaker's delivery cursor
		# past an unresolved TLK receipt. Other speakers remain independent.
		if deferred.has(event.witness):
			waiting.append(line)
			continue
		if not line.has("bytes"):
			var result := _resolve(line, text, scope)
			if result.get("pending", false):
				deferred[event.witness] = true
				waiting.append(line)
				continue
			if not result.get("ready", false): return result.reason
			line.bytes = result.bytes
			line.forced = result.forced
			line.erase("receipt")
		# The receipt and the matching world's admission can reach this
		# process on separate frames. Keep the same bytes and arrival time.
		if not matched.ready or (source_ready.is_valid() and not source_ready.call(event)):
			deferred[event.witness] = true
			waiting.append(line)
			continue
		if not submit.is_valid(): return "CX speech receiver unavailable"
		var error: String = submit.call(event, line.channel, line.bytes, line.forced, Time.get_ticks_msec() - line.received)
		if not error.is_empty() or _revision != revision: return error
		_delivered[id] = event.serial
	_pending = waiting
	return ""
