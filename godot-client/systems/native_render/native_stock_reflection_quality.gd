extends RefCounted

const Cache:=preload("res://systems/native_data/prepared_cache.gd")
const PROGRAM:="vslit_sm/fslit_sm"
const SOURCE_HASHES:={
	"vslit_sm":"2276819eee94a783a300c9966c96616e1cdb54fc5f1bc66420b32d22459c3a34",
	"fslit_sm":"835ffa39646a3ec4c4e659ad1ba8b165fcc1d0d3900dc9c6f0921067e955c094",
	"inc_envmap":"c63fad7bb9734cd566ff0923e30ebefbd36608dc39aef0610e1e21d0449da107",
	"inc_material":"e6b53caa87429237c32b37606b956f3b6fc20eeff69ddedd35a3128c0a3992ac",
	"inc_tonemap":"d59921acbe17cf2e990b70acf2a69cf2f4624e93e3cc8d0f0ba58ef7bc683133",
	"inc_uniforms":"96f733ec07f010453066e63eb47b474329aa7804e9966d472c4b3bc3c81e98a6",
}

static func source_supported(catalog) -> bool:
	for name in SOURCE_HASHES:
		if Cache.digest(catalog.get_resource(name,2069))!=SOURCE_HASHES[name]: return false
	return true

static func authored_source(bitmap: String, raw: PackedByteArray) -> Dictionary:
	var companion:=""
	for row in raw.get_string_from_ascii().replace("\r","\n").split("\n",false):
		var line:=row.strip_edges().to_lower()
		if line.is_empty() or line.begins_with("#"): continue
		var fields:=line.replace("\t"," ").split(" ",false)
		if fields.size()!=2: return {}
		match fields[0]:
			"envmaptexture":
				if not companion.is_empty() or not valid_resref(fields[1]) or fields[1]=="null": return {}
				companion=fields[1]
			"alphamean":
				if not fields[1].is_valid_float() or not is_finite(float(fields[1])): return {}
			_: return {}
	return {} if companion.is_empty() else {"bitmap":bitmap,"companion":companion,"txi_sha256":Cache.digest(raw)}

static func valid_resref(value: String) -> bool:
	if value.is_empty() or value.length()>32: return false
	for i in value.length():
		var byte:=value.unicode_at(i)
		if not (byte>=97 and byte<=122 or byte>=48 and byte<=57 or byte==95): return false
	return true

static func binding_matches(part: Dictionary, raster: Dictionary) -> bool:
	var authored: Dictionary=raster.get("stock_vertex_reflection_source",{})
	var reflected: Dictionary=raster.get("stock_vertex_reflection_map",{})
	return not authored.is_empty() and not reflected.is_empty() and not reflected.get("cube",false) and (
		part.get("program")==PROGRAM and part.get("bitmap")==authored.bitmap
		and part.get("raster_sha256")==raster.get("sha256")
		and part.get("companion")==authored.companion and part.get("txi_sha256")==authored.txi_sha256
		and part.get("companion_sha256")==reflected.get("sha256")
	)
