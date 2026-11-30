extends RefCounted

const Adapter := preload("res://systems/native_render/stock_second_story_forward_adapter.gd")
const DRAW_RECEIPT := &"nwn_stock_tile_draw_receipt_v1"
const ACTOR_LEASE := &"nwn_stock_ao_actor_lease_v1"
const RID_FIELDS := ["camera_rid","viewport_rid","scenario"]
const SCOPE_IDS := ["camera","viewport","owner","generation","terrain_generation","lease"]

# Call on the render thread immediately before the scoped packet can reach
# culling. Only the existing native receipt can acknowledge this draw.
static func stage(buffers: RenderSceneBuffersRD, packet: Dictionary, transport: int, world: int) -> bool:
	if not is_instance_valid(buffers):
		return false
	return stage_lease(buffers,packet_lease(packet,transport,world,buffers.get_render_target()),transport)

static func stage_lease(buffers: RenderSceneBuffersRD, lease: Dictionary, transport: int) -> bool:
	if not is_instance_valid(buffers):
		return false
	if buffers.has_meta(ACTOR_LEASE) and buffers.get_meta(ACTOR_LEASE).transport != transport:
		return false
	withdraw(buffers,transport)
	if lease.is_empty() or lease.transport != transport or lease.scope.target != buffers.get_render_target():
		return false
	# Reset a previous renderer reply before a possibly reused game frame.
	if buffers.has_meta(DRAW_RECEIPT):
		buffers.remove_meta(DRAW_RECEIPT)
	buffers.set_meta(ACTOR_LEASE,lease)
	return true

static func withdraw(buffers: RenderSceneBuffersRD, transport: int) -> void:
	if not is_instance_valid(buffers) or not buffers.has_meta(ACTOR_LEASE):
		return
	var lease: Dictionary = buffers.get_meta(ACTOR_LEASE)
	if lease.transport == transport:
		buffers.remove_meta(ACTOR_LEASE)

# The active PRE_WATER callback supplies its immutable current submission.
# Leave the ordinary renderer receipt for independent post-draw diagnostics.
static func consume(buffers: RenderSceneBuffersRD, expected: Dictionary) -> Dictionary:
	if not is_instance_valid(buffers) or expected.is_empty() or not buffers.has_meta(ACTOR_LEASE):
		return {}
	var lease: Dictionary = buffers.get_meta(ACTOR_LEASE)
	if lease != expected or lease.scope.target != buffers.get_render_target():
		return {}
	buffers.remove_meta(ACTOR_LEASE)
	return receipt(lease,buffers.get_meta(DRAW_RECEIPT,{}))

static func packet_lease(packet: Dictionary, transport: int, world: int, target: RID) -> Dictionary:
	if transport == 0 or world == 0 or not target.is_valid() or packet.get("version") != 2 \
		or packet.get("operation") != Adapter.Operation.PRESENT or not packet.get("frame") is int or packet.frame < 0:
		return {}
	var scope: Variant = packet.get("scope")
	var opaque: Variant = packet.get("dynamic_opaque")
	if not scope is Dictionary or not scope.is_read_only() or not opaque is Array or not opaque.is_read_only() or opaque.is_empty() \
		or scope.get("target") != target:
		return {}
	for key in RID_FIELDS:
		if not scope.get(key) is RID or not scope[key].is_valid():
			return {}
	for key in SCOPE_IDS:
		if not scope.get(key) is int:
			return {}
	if scope.camera == 0 or scope.viewport == 0 or scope.owner == 0 or scope.generation < 0 \
		or scope.terrain_generation < 0 or scope.lease <= 0:
		return {}
	var lease := {"transport":transport,"world":world,"frame":packet.frame,"scope":scope,"opaque":opaque.size()}
	lease.make_read_only()
	return lease

static func receipt(lease: Dictionary, rendered: Dictionary) -> Dictionary:
	if lease.is_empty() or rendered.get("accepted") != true or rendered.get("stage") != "surface-admission" \
		or rendered.get("frame") != lease.frame:
		return {}
	var drawn: Variant = rendered.get("dynamic_opaque")
	var clipped: Variant = rendered.get("clipped_dynamic_opaque")
	if not drawn is int or not clipped is int or drawn <= 0 or clipped < 0 \
		or drawn > lease.opaque or clipped != lease.opaque - drawn:
		return {}
	var witness := {"bucket":2,"frame":lease.frame,"scope":lease.scope,"world":lease.world,"visible":drawn,"clipped":clipped}
	witness.make_read_only()
	return witness
