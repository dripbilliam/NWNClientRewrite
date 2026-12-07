extends RefCounted
# Finite diagnostic labels only. Never retain untrusted names or message payloads.
const KINDS=["raw-world-begin","raw-world-chunk","raw-world-end","ui-protocol","raw-visual-events","raw-combat-events","raw-voice-events","raw-script-sounds","raw-area-audio","raw-area-audio-pause","raw-camera-mode","raw-camera-constraints","raw-stock-group-selection","lobby","session-reset","setup","movement","drive-ack","native-clock-protocol","raw-tile-visibility","raw-creature-visibility-permission","replay-movement-input","replay-view","begin-performance-window","finish","finish-ack"]
static func message_kind(kind: String) -> String:
	return kind if kind in KINDS else "other"

const SpeechScope=preload("res://systems/native_data/overhead_speech_scope.gd")

static func ui_message_kind(message: Dictionary) -> String:
	var kind: Variant = message.get("kind")
	match kind:
		"server-speech":
			var channel: Variant = message.get("channel")
			return "server-speech-system" if SpeechScope.integer(channel, 5, 15) and int(channel) in [5, 15] else "server-speech-other"
		"combat-feedback":
			return "script-floating" if SpeechScope.integer(message.get("type"), 93, 94) else "combat-feedback"
		"spell-feedback", "skill-feedback", "counterspell-feedback", "damage-feedback", "attack-feedback", "initiative-feedback", "inventory-result", "examine", "native-action-result":
			return kind
		"dialog-entry", "dialog-replies", "dialog-selected", "dialog-close", "dialog-error":
			return "dialog"
		"nui-create", "nui-destroy", "nui-binds", "nui-layout":
			return "nui"
		"barter-start", "barter-close", "barter-lock", "barter-accept", "barter-reject":
			return "barter"
		"inventory-ack", "inventory-command-result", "inventory-window-status":
			return "inventory-follow-up"
		"store-open", "store-close", "store-transaction":
			return "store"
		"custom-token", "tlk-overrides":
			return "text-overrides"
		"gui-panel-access-event":
			return "panel-access"
		"level-up-classes", "level-up-available", "level-up-result":
			return "level-up"
		"dm-area-debug-info":
			return "dm-debug"
		_:
			return "other"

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
