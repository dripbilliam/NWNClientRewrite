extends RefCounted

# These keys match the optional Forward+ ordered-alpha transport. Stock
# bucket numbers are separate and keep their original meanings.
const PHASE_DEFAULT := 0
const PHASE_WATER := 4
const PHASE_ADDITIVE := 5
const BUCKET_EARLY_SCREEN := 5
const BUCKET_WATER := 6
const BUCKET_ADDITIVE := 4
const MATERIAL_ADDITIVE := 2

static func select(ordinary_bucket: int, framebuffer_mode: int, material_blend: int,
		cube_companion: bool, shiny_water: bool, volumetric: bool = false) -> Dictionary:
	var bucket := ordinary_bucket
	var phase := PHASE_DEFAULT
	var also_ordinary := false
	var shiny_program := cube_companion and shiny_water
	if shiny_program or framebuffer_mode == 2:
		bucket = BUCKET_WATER
		phase = PHASE_WATER
	elif material_blend == MATERIAL_ADDITIVE:
		bucket = BUCKET_ADDITIVE
		phase = PHASE_ADDITIVE
	elif framebuffer_mode == 1:
		bucket = BUCKET_EARLY_SCREEN
	elif volumetric:
		bucket = BUCKET_EARLY_SCREEN
		also_ordinary = true
	return {
		"bucket": bucket,
		"phase": phase,
		"shiny_program": shiny_program,
		"extra_ordinary": also_ordinary,
	}
