extends RefCounted
# A render job's identity includes the received lifetime, not just appearance.
# No generated token or second entity store: absence stays explicitly absent.
static func token(source: Dictionary) -> Array:
	var result: Array=[]
	for key in ["nativeLifetime","disclosureLifetime"]:
		var value: Variant=source.get(key)
		# NetworkWorld's existing transport owner calls this clientKnownLifetime.
		# Keep the public token spelling stable for older captures/consumers.
		# A present but unavailable canonical value must not revive a stale alias.
		if key=="disclosureLifetime" and source.has("clientKnownLifetime"):value=source.clientKnownLifetime
		var normalized: Variant=_normalized(value)
		result.append([key,normalized!=null,normalized])
	return result
static func matches(source: Dictionary, expected: Variant) -> bool:
	if not expected is Array or expected.size()!=2:return false
	if not _matches_field(expected[0],"nativeLifetime",source.get("nativeLifetime")):return false
	# An explicitly unavailable canonical carrier still overrides the alias.
	return _matches_field(expected[1],"disclosureLifetime",source.get("clientKnownLifetime",source.get("disclosureLifetime")))
static func _matches_field(row: Variant,key: String,value: Variant) -> bool:
	if not row is Array or row.size()!=3 or not is_same(row[0],key):return false
	# Live packets usually already have canonical integer fields.
	if value is int and value >= 0:
		return is_same(row[1], true) and is_same(row[2], value)
	var result: Variant=_normalized(value)
	return is_same(row[1],result!=null) and is_same(row[2],result)
static func _normalized(value: Variant) -> Variant:
	if value is int:return value if value>=0 else null
	if value is float and is_finite(value) and value>=0 and value==floor(value):return int(value)
	return null
static func changed(previous: Dictionary,current: Dictionary) -> bool:
	# Acquiring an explicit scope after a legacy/unscoped row also retires the
	# presentation. A missing delta must not fabricate another lifetime.
	var native_current: Variant=_normalized(current.get("nativeLifetime"))
	if native_current!=null and native_current!=_normalized(previous.get("nativeLifetime")):return true
	var known_current: Variant=_normalized(current.get("clientKnownLifetime",current.get("disclosureLifetime")))
	return known_current!=null and known_current!=_normalized(previous.get("clientKnownLifetime",previous.get("disclosureLifetime")))
