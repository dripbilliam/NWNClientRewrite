extends Node

# Native frame clock for an owned visual phase instance. Resource completion,
# selection/placement and canonical effect lifetime remain the outer owner's
# responsibility. A retirement notification does not destroy/reorder its list.
signal retired
var runtime
var started := false
var closed := false
var announced := false
var elapsed_ms := 0.0
var previous_ms := 0.0
var frames := 0
var quiet_host_available: Callable
var last_native_quiet:=false

func configure(value) -> void:
	assert(runtime == null and not closed, "Visual clock cannot be reused")
	runtime = value
	process_priority = 40 # Phase decisions precede effect attachment/animation.

func start() -> void:
	if closed or runtime == null:
		return
	started = true
	runtime.start()

func stop(requested: int = 1) -> void:
	if not closed and runtime != null:
		runtime.stop(requested)

# Both the area clock and a presented NUI effect accumulate fractional
# milliseconds. Only the delta between whole readings is a DWORD.
static func accumulate_ms(elapsed: float, seconds: float) -> float:
	return elapsed + seconds * 1000.0

static func whole_step(now: float, previous: float) -> int:
	return int(fmod(now - previous, 4294967296.0)) & 0xffffffff

# With no tick callback or model timers, keep the same fractional clock
# and follow the host. The owner has already verified the native sound writer.
func advance_passive(delta: float, host: Node3D, visual, audio, prepared := false) -> bool:
	if closed or not started or runtime == null or runtime.disposed: return false
	var sound: Variant = runtime.state.sound118
	var model_only: bool = runtime.state.programPhaseFa == 0
	# Keep silent rows on the existing quiet clock and leave custom host
	# reads on the ordered path. Never carry a binding across a callback.
	if model_only and sound == null: return false
	if sound != null and (visual == null or visual.closed or not is_same(visual.phase, runtime) \
			or not is_same(visual.state, runtime.state) or runtime.clock_host_position != visual._clock_host_reader):
		return false
	if not runtime.passive_duration(model_only): return false
	if sound != null and (not runtime.clock_sound_position.is_valid() or not runtime.clock_host_position.is_valid()):
		return false
	last_native_quiet = false
	elapsed_ms = accumulate_ms(elapsed_ms, delta)
	previous_ms = floor(elapsed_ms)
	if sound != null: audio.move_passive_clock(int(sound), host, prepared)
	frames += 1
	return true

# The caller must check the live phase and host before committing a step.
# No callback may run between this commit and updating the selected program.
func begin_step(delta: float) -> int:
	elapsed_ms = accumulate_ms(elapsed_ms, delta)
	var now := floorf(elapsed_ms)
	var step := whole_step(now, previous_ms)
	previous_ms = now
	return step

func finish_step() -> void:
	if closed or runtime == null or runtime.disposed: return
	frames += 1
	if not announced and runtime.is_retired():
		announced = true
		retired.emit()

func advance(delta: float) -> bool:
	last_native_quiet=false
	if closed or not started or runtime == null or not is_finite(delta) or delta < 0.0:
		return false
	# Preserve sub-millisecond remainder. Repeated fractional frame deltas must
	# not lose time by truncating each frame independently. This matches the
	# existing scene adapter's elapsed/previous whole-millisecond conversion.
	var quiet_elapsed: Variant=null
	if quiet_host_available.is_valid() and not runtime.disposed and runtime.state.sound118==null:
		# The native quiet clock always declines attached program updates.
		# Avoid a round trip through the extension only for that exact case.
		var state: Dictionary = runtime.state
		var phase := int(state.programPhaseFa) & 255
		if phase < 1 or phase > 3 or not state.updateProgramD8 or not state.attached114:
			quiet_elapsed=ClassDB.class_call_static("NwnParticleKernel","advance_quiet_visual_clock",state,delta,elapsed_ms,previous_ms,quiet_host_available)
	if quiet_elapsed is float:
		last_native_quiet=true
		elapsed_ms=quiet_elapsed
		previous_ms=floor(elapsed_ms)
	else:
		runtime.update_milliseconds(begin_step(delta))
	finish_step()
	return true

func _process(delta: float) -> void:
	advance(delta)

func close() -> void:
	if closed:
		return
	closed = true
	set_process(false)
	if runtime != null:
		runtime.dispose()
	queue_free()

func _exit_tree() -> void:
	if runtime != null:
		runtime.dispose()
