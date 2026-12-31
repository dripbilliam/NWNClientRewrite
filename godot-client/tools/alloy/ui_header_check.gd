extends "res://native_session_world.gd"

var issue := ""
var rejected := 0
var verified := 0
var accepted_lamps := []

# Exercise the real framing, restoration and commit scopes without starting
# the renderer. The separate publication fixture checks the lamp owner.
func apply_raw_snapshot(_snapshot: Dictionary, presentation: Dictionary) -> void:
	var lamps: Array = presentation.area.placeableLights
	accepted_lamps.append(snapshot_reuses_lamps(lamps))
	_verify(not snapshot_reuses_lamps(lamps.duplicate(true)), "Fresh lamp rows are independent")

func fail(reason: String) -> void:
	issue = reason

func _initialize() -> void:
	call_deferred("_test_reference")

func _verify(condition: bool,label: String) -> void:
	if not condition:
		push_error(label)
		rejected += 1
	verified += 1

func _begin(data: Dictionary,serial: int = 10,gen: int = 5) -> void:
	issue = ""
	raw_serial = 9
	raw_world = {}
	receive({"kind":"raw-world-begin","generation":gen,"serial":serial,"count":1,"data":data,"connection":4})

func _test_reference() -> void:
	session_connection = 4
	epoch = 5
	var ui := {"party":[{"id":31}], "quickbar":[{"type":2,"object":41}]}
	var base := {"area":{"id":90, "placeableLights":[{"id":11, "position":[0,0,0], "appearance":267}]},"controlledId":31,"ui":ui}
	accept_raw_snapshot_base({"generation":5,"serial":9,"data":base},base)
	var ref := {"bridgeMode":"delta","bridgeBaseSerial":9,"bridgeReuseArea":true,"bridgeReuseUi":true,"controlledId":31}
	for serial in [10, 11, 12]:
		var data := ref.duplicate() if serial != 11 else {"bridgeMode":"delta","bridgeBaseSerial":9,"area":base.area.duplicate(true)}
		var start := {"kind":"raw-world-begin","generation":5,"serial":serial,"count":0,"data":data,"connection":4}
		var end := {"kind":"raw-world-end","generation":5,"serial":serial,"connection":4}
		if serial == 12:
			receive(start)
			receive(end)
		else:
			deliver_snapshot_wire_message(start)
			deliver_snapshot_wire_message(end)
	_verify(issue.is_empty() and accepted_lamps == [true, false, false], "Only a wire commit with acknowledged rows can reuse lamps")
	_verify(not snapshot_reuses_lamps(base.area.placeableLights), "No reuse after commit")
	_begin(ref.duplicate())
	_verify(issue.is_empty() and raw_world.data.ui==ui and raw_world.data.area==base.area, "Restore both bases")
	_verify(not raw_world.data.has("bridgeReuseUi") and not raw_world.data.has("bridgeReuseArea"),"Do not expose transport keys")
	for change in [{"bridgeReuseUi":false},{"bridgeReuseUi":1},{"bridgeReuseUi":null},{"ui":{}},{"bridgeMode":"full"},{"bridgeBaseSerial":5},{"bridgeReuseArea":false}]:
		_begin(ref.merged(change,true))
		_verify(not issue.is_empty() and raw_world.is_empty(),"Reject "+str(change))
	_begin(ref.duplicate(),10,6)
	_verify(not issue.is_empty() and raw_world.is_empty(),"Stale generation")
	var ordinary := ref.duplicate()
	ordinary.erase("bridgeReuseArea")
	ordinary.area = base.area
	_begin(ordinary)
	_verify(not issue.is_empty() and raw_world.is_empty(),"Missing area receipt")
	var second := base.duplicate(true)
	second.ui.quickbar[0].object = 42
	accept_raw_snapshot_base({"generation":5,"serial":9,"data":second},second)
	_begin(ref.duplicate())
	_verify(issue.is_empty() and raw_world.data.ui.quickbar[0].object == 42 and ui.quickbar[0].object==41,"Header-only change")
	for invalid in [null,{},false,"bad"]:
		var other := base.merged({"ui":invalid},true)
		accept_raw_snapshot_base({"generation":5,"serial":9,"data":other},other)
		_begin(ref.duplicate())
		_verify(not issue.is_empty() and raw_world.is_empty(),"No invalid base")
	print("UI_HEADER_CHECK checks=",verified," failures=",rejected)
	quit(0 if rejected == 0 else 1)
