extends RefCounted

# CAurTextureBasic::ParseField 0x1400ecf20 installs one controller for the
# whole texture. The field name is case-insensitive; its factory token is not.
const FACTORY := ["life", "perlin", "arturo", "wave", "cycle"]
const INTEGERS := ["distort", "distortangle", "arturowidth", "arturoheight"]
const FLOATS := ["distortionamplitude", "speed", "fps"]
const TEXTURE_FIELDS := ["numx", "numy", "defaultwidth", "defaultheight", "filerange"]
const ARTURO_INTERVAL := 0.03
const Scalar := preload("res://systems/native_data/tile_surface.gd")

class TxiReader extends RefCounted:
	var bytes: PackedByteArray
	var cursor := 0

	func next_line() -> String:
		var start := cursor
		while cursor < bytes.size() and bytes[cursor] not in [10,13]:cursor += 1
		var line := bytes.slice(start,cursor).get_string_from_ascii().strip_edges()
		if cursor < bytes.size() and bytes[cursor] == 13:cursor += 1
		if cursor < bytes.size() and bytes[cursor] == 10:cursor += 1
		return line

	func float_list(values: PackedStringArray) -> PackedFloat32Array:
		var result := PackedFloat32Array()
		if not values.is_empty() and values[0].is_valid_int():
			var count := int(values[0])
			if count < 0:return result
			if values.size() > 1:
				# Parse<float> reads packed LE floats when its numeric count is
				# followed by a marker, rather than parsing more textual tokens.
				if count > (bytes.size()-cursor)/4:return result
				for index in count:result.append(bytes.decode_float(cursor+index*4))
				cursor += count*4
				return result
			while result.size() < count and cursor < bytes.size():
				var row := next_line()
				if row.is_empty():continue
				var token := row.replace("\t"," ").split(" ",false)[0]
				if not token.is_valid_float():break
				result.append(Scalar.f(token.to_float()))
		else:
			# The alternate textual form reads one scalar per line to endlist.
			while cursor < bytes.size():
				var row := next_line()
				if row.is_empty():continue
				if row.begins_with("endlist"):break
				var token := row.replace("\t"," ").split(" ",false)[0]
				if not token.is_valid_float():break
				result.append(Scalar.f(token.to_float()))
		return result

static func f(value: float) -> float:
	return Vector3(value,0,0).x

static func parse_txi(bytes: PackedByteArray, prior: Dictionary = {}) -> Dictionary:
	var result := prior.duplicate(true) if not prior.is_empty() else {"numx":1,"numy":1,"defaultwidth":2,"defaultheight":2,"filerange":0,"mipmap":true,"cube":false,"controller":{}}
	var reader := TxiReader.new()
	reader.bytes = bytes
	while reader.cursor < bytes.size():
		var words := reader.next_line().replace("\t"," ").split(" ",false)
		if words.is_empty():continue
		var field := words[0].to_lower()
		if field in ["channelscale","channeltranslate"] and not result.controller.is_empty():
			result.controller[field] = reader.float_list(words.slice(1))
			continue
		if words.size() < 2: continue
		var value := words[1]
		if field == "proceduretype":
			# A new, even unknown nonempty declaration destroys the previous
			# controller. A WaterTextureController symbol does not admit water.
			result.controller = defaults(value) if value in FACTORY else {}
		elif field in TEXTURE_FIELDS and value.is_valid_int():
			result[field] = signed_short(value.to_int())
		elif field in ["mipmap","cube"]:
			if value.to_lower() in ["1","true"]:result[field]=true
			elif value.to_lower() in ["0","false"]:result[field]=false
		elif not result.controller.is_empty():
			parse_controller_field(result.controller,field,words.slice(1))
	return result

static func signed_short(value: int) -> int:
	return ((value + 32768) & 65535) - 32768

static func defaults(kind: String) -> Dictionary:
	var result := {"kind":kind,"distort":0,"distortangle":1,"distortionamplitude":5.0,"speed":1.0,"channelscale":PackedFloat32Array(),"channeltranslate":PackedFloat32Array()}
	if kind == "cycle": result.fps = 1.0
	if kind == "arturo": result.merge({"arturowidth":15,"arturoheight":15})
	return result

static func parse_controller_field(controller: Dictionary, field: String, values: PackedStringArray) -> void:
	var value := values[0]
	if field in INTEGERS and controller.has(field) and value.is_valid_int():
		controller[field] = value.to_int()
	elif field in FLOATS and controller.has(field) and value.is_valid_float() and is_finite(value.to_float()):
		controller[field] = f(value.to_float())
	else:
		for channel_field in ["channelscale","channeltranslate"]:
			if field.length() != channel_field.length()+1 or not field.begins_with(channel_field) or not value.is_valid_float() or not is_finite(value.to_float()) or value.to_float()<0.0: continue
			var suffix := field.right(1)
			if suffix not in ["0","1","2","3"]: continue
			var channels: PackedFloat32Array = controller[channel_field]
			if channels.is_empty(): channels = PackedFloat32Array([1.0,1.0,1.0,1.0])
			if suffix.to_int() < channels.size(): channels[suffix.to_int()] = f(value.to_float())
			controller[channel_field] = channels
			return

class CycleClock extends RefCounted:
	var local_enabled := true
	var last_frame := 0
	var selected := 0
	var seconds := 0.0

	func set_local(enabled: bool, global_enabled: bool) -> void:
		if global_enabled: local_enabled = enabled

	# Return true only when the original Control publishes a TID selection.
	func bind(frame: int, elapsed: float, frequency: float, cells: int, global_enabled: bool = true) -> bool:
		if not global_enabled or not local_enabled or last_frame == frame or cells <= 0: return false
		last_frame = frame
		seconds = Scalar.f(seconds + Scalar.f(elapsed))
		if frequency == 0 or seconds <= Scalar.f(1.0/frequency): return false
		seconds = 0.0
		selected = (selected + 1) % cells
		return true

class ArturoClock extends RefCounted:
	var local_enabled := true
	var last_frame := -1
	var interpolation := 0.0

	func set_local(enabled: bool, global_enabled: bool) -> void:
		if global_enabled: local_enabled = enabled

class ArturoScheduler extends RefCounted:
	var seconds := 0.0
	var phase := 0

	# 0x1400e1100 keeps an accumulator and phase shared across texture owners.
	# Same-frame repeated binds contribute elapsed time before the frame check.
	func bind(clock: ArturoClock, frame: int, elapsed: float, global_enabled: bool = true, bind_zero: bool = false) -> int:
		if not global_enabled or not clock.local_enabled or bind_zero: return -1
		var interval := Scalar.f(ARTURO_INTERVAL)
		seconds = Scalar.f(seconds + Scalar.f(elapsed))
		if seconds <= interval: return -1
		seconds = Scalar.f(seconds - Scalar.f(floorf(Scalar.f(seconds/interval))*interval))
		if clock.last_frame == frame: return -1
		clock.last_frame = frame
		phase = (phase + 1) % 3
		return phase
