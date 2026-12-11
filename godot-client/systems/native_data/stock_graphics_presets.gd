extends RefCounted

# The shipped Graphics group registers these action IDs in this order. Each
# member below lists its authored values in that same order. A shorter row
# leaves the setting alone for the later actions.
# Enhanced Lighting is fixed on in this client, including for Low.
const LOW := 10
const GOOD := 11
const BEST := 12
const IDS := [LOW, GOOD, BEST]
const LABELS := {LOW: 67585, GOOD: 67584, BEST: 67583}
const MEMBERS := {
	"graphics.creature-wind.mode": [0, 1, 2],
	"graphics.effects.creature-environment-mapping": [false, true, true],
	"graphics.effects.high-quality": [false, true, true],
	"graphics.experimental.render-grass-sorted": [false, true, true],
	"graphics.fbo.dof.enabled": [false],
	"graphics.fbo.hdr-bloom.enabled": [false, true, true],
	"graphics.fbo.sharpen.enabled": [false, true, true],
	"graphics.fbo.ssao.enabled": [false, false, true],
	"graphics.general.shader-quality": ["Minimal", "Performance", "High Quality"],
	"graphics.grass.mode": [0, 1, 2],
	"graphics.lighting.cutoff-range-multiplier": [1.0, 1.0, 2.0],
	"graphics.lighting.max-lights": [8, 16, 32],
	"graphics.shadows.creatures.mode": [0, 2, 2],
	"graphics.shadows.environment.enabled": [false, true, true],
	"graphics.shadows.max-casting-lights": [1, 2, 3],
	"graphics.skyboxes.enabled": [false, true, true],
	"graphics.texture-animations.enabled": [false, true, true],
	"graphics.video.anisotropic-filtering.mode": [1, 4, 16],
	"graphics.video.anti-aliasing.mode": [0, 2, 4],
	"graphics.water.shiny": [false, true, true],
}


static func changes(preset: int) -> Dictionary:
	var column := IDS.find(preset)
	var values := {}
	if column < 0:
		return values
	for key: String in MEMBERS:
		var row: Array = MEMBERS[key]
		if column < row.size():
			values[key] = row[column]
	return values
