extends RefCounted
# Finite diagnostic labels only. Never retain untrusted names or message payloads.
const KINDS=["raw-world-begin","raw-world-chunk","raw-world-end","ui-protocol","raw-visual-events","raw-combat-events","raw-voice-events","raw-script-sounds","raw-area-audio","raw-area-audio-pause","raw-camera-mode","raw-camera-constraints","raw-stock-group-selection","lobby","session-reset","setup","movement","drive-ack","native-clock-protocol","raw-tile-visibility","raw-creature-visibility-permission","replay-movement-input","replay-view","begin-performance-window","finish","finish-ack"]
static func message_kind(kind: String) -> String:
	return kind if kind in KINDS else "other"

const OUTGOING_ENCODE_LABELS := {
	"observed": ["protocol_encode_observed_ms", "count_protocol_encode_observed", "protocol_encoded_observed_bytes"],
	"drive": ["protocol_encode_drive_ms", "count_protocol_encode_drive", "protocol_encoded_drive_bytes"],
	"walk": ["protocol_encode_walk_ms", "count_protocol_encode_walk", "protocol_encoded_walk_bytes"],
	"raw-world-accepted": ["protocol_encode_raw_world_ack_ms", "count_protocol_encode_raw_world_ack", "protocol_encoded_raw_world_ack_bytes"],
	"raw-world-motion-accepted": ["protocol_encode_raw_motion_ack_ms", "count_protocol_encode_raw_motion_ack", "protocol_encoded_raw_motion_ack_bytes"],
	"other": ["protocol_encode_other_ms", "count_protocol_encode_other", "protocol_encoded_other_bytes"],
}

static func outgoing_encode_labels(kind: String) -> Array:
	return OUTGOING_ENCODE_LABELS.get(kind, OUTGOING_ENCODE_LABELS.other)
