extends RefCounted

const NONE := "None"
const DEFAULT := "CampaignsAndDLC"
const VALUES := [NONE, DEFAULT]
const DEFAULT_INDEX := 1
const SECTION := "graphics.facelifts"

# Stock LoadArea 0x1407dc643–0x1407dc873. The selected name follows
# ordinary CNWTileSetManager demand. Resource priority and model caches
# belong to that lookup and never change with this setting.
static func select(tileset: String, module: Dictionary, mode: String) -> String:
	if mode != DEFAULT: return tileset
	var replacement := ""
	match tileset.to_lower():
		"ttf01": replacement = "ttf02"
		"tts01": replacement = "tts02"
		_: return tileset
	# Module Info stores the wire BYTE and its first CExoString in the
	# client module state (+0x2e4 and +0xd8, respectively).
	var campaign: Variant = module.get("officialCampaign", 0)
	if (campaign is int or campaign is float) and campaign >= 1 and campaign <= 255 and floorf(float(campaign)) == float(campaign):
		return replacement
	var name: Variant = module.get("resourceName", "")
	return replacement if name is String and name.begins_with("Neverwinter Nights - ") else tileset

static func presentation_data(data: Dictionary, effective: String) -> Dictionary:
	var area: Dictionary = data.area
	if effective == area.tileset: return data
	var presented := data.duplicate()
	var presented_area := area.duplicate()
	presented_area.tileset = effective
	presented.area = presented_area
	return presented
