extends Node

signal admission_changed

const FADE_IN := 0.6
const HOLD := 5.0
const FADE_OUT := 1.6

enum Phase { IDLE, PREPARING, SHOWING, FINISHED }

var phase := Phase.IDLE
var _native_ready := false
var elapsed := 0.0
var alpha := 0.0

static func enabled(profile: String) -> bool:
	if profile.is_empty(): return true
	var settings := FileAccess.open(profile.path_join("settings.tml"),FileAccess.READ)
	if settings == null: return true
	var splash_section := false
	while not settings.eof_reached():
		var line := settings.get_line().get_slice("#",0).strip_edges()
		if line.begins_with("["):
			splash_section = line == "[graphics.intro.splash]"
		elif splash_section and line.get_slice("=",0).strip_edges() == "enabled":
			return line.get_slice("=",1).strip_edges() != "false"
	return true

func _ready() -> void:
	set_process(false)

func native_catalog_ready() -> void:
	_native_ready = phase != Phase.FINISHED

func is_native_active() -> bool:
	return _native_ready and phase in [Phase.PREPARING,Phase.SHOWING]

func native_presented() -> void:
	# The fade starts with the first frame actually presented by CX.
	if phase != Phase.PREPARING or not is_native_active(): return
	phase = Phase.SHOWING
	set_process(true)

func open_once() -> void:
	if phase != Phase.IDLE: return
	phase = Phase.PREPARING

func covers_menu() -> bool:
	return phase == Phase.PREPARING or (phase == Phase.SHOWING and elapsed < FADE_IN + HOLD)

func _process(delta: float) -> void:
	if phase != Phase.SHOWING: return
	var was_covering := covers_menu()
	elapsed += delta
	if elapsed >= FADE_IN + HOLD + FADE_OUT:
		finish()
		return
	alpha = minf(clampf(elapsed / FADE_IN,0.0,1.0),clampf((FADE_IN + HOLD + FADE_OUT - elapsed) / FADE_OUT,0.0,1.0))
	if was_covering and not covers_menu():
		admission_changed.emit()

func finish() -> void:
	if phase == Phase.FINISHED or phase == Phase.IDLE: return
	phase = Phase.FINISHED
	alpha = 0.0
	_native_ready = false
	set_process(false)
	admission_changed.emit()
