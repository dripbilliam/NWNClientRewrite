extends SceneTree
const Extensions=preload("res://systems/native_data/resource_extensions.gd")
const Catalog=preload("res://systems/native_data/resource_catalog.gd")
const Loose=preload("res://systems/native_data/loose_index.gd")
var failures: Array=[]
var checks:=0
func _initialize() -> void:run.call_deferred()
func check(value: bool,message: String) -> void:
	checks+=1
	if not value:failures.append(message)
func verify_resource_aliases(folder: String, rows: Array) -> void:
	var base := folder.path_join("aliasbase")
	var override := folder.path_join("aliashigh")
	DirAccess.make_dir_recursive_absolute(base)
	DirAccess.make_dir_recursive_absolute(override)
	for row in rows:
		var type := int(row.type)
		if type not in Catalog.VISUAL_ALIAS_TYPES and type != 2059: continue
		for name in ["fromtex","totex","lasttex"]:
			var fd := FileAccess.open(base.path_join(name+"."+str(row.extension)),FileAccess.WRITE)
			fd.store_string(name+":"+str(type))
			fd.close()
	var highest := FileAccess.open(override.path_join("totex.tga"),FileAccess.WRITE)
	highest.store_string("highest tga")
	highest.close()
	var catalog := Catalog.new()
	check(catalog.mount_directory(base,1) and catalog.mount_directory(override,2),"Alias fixtures mount in ordinary layer order")
	catalog.build_resource_index()
	check(catalog.get_resource("fromtex",3).get_string_from_ascii()=="fromtex:3","Original physical resource starts resident")
	check(catalog.apply_resource_alias("S",2001,"FROMTEX","ToTeX") and catalog.resource_alias_revision==1,"Stock visual group set admits case-insensitive typed aliases")
	for type in Catalog.VISUAL_ALIAS_TYPES:
		var bytes := catalog.get_resource("FromTex",type).get_string_from_ascii()
		check(catalog.resolve_resource_alias("FROMTEX",type)=="totex"
			and bytes==("highest tga" if type==3 else "totex:"+str(type)),"Visual group selects canonical replacement bytes at original priority for type "+str(type))
	check(catalog.get_resource("fromtex",2059).get_string_from_ascii()=="fromtex:2059","Visual group leaves other resource types untouched")
	check(catalog.raster_location("FROMTEX").name=="fromtex","Raster location exposes the authored name for a single alias step")
	var identity := catalog.resource_alias_identity()
	var prior := catalog.fork()
	check(not identity.is_empty() and prior.resource_alias_identity()==identity,"Reader fork snapshots the current resource identity")
	check(catalog.apply_resource_alias("S",3,"totex","lasttex") and catalog.resource_alias_revision==2,"Explicit alias modifies only its resource type")
	check(catalog.get_resource("fromtex",3).get_string_from_ascii()=="highest tga"
		and catalog.get_resource("TOTEX",3).get_string_from_ascii()=="lasttex:3","Stock aliases resolve one step and keep independent physical byte keys")
	check(prior.get_resource("totex",3).get_string_from_ascii()=="highest tga"
		and prior.resource_alias_identity()==identity and catalog.resource_alias_identity()!=identity,"In-flight old readers retain the exact earlier alias view")
	check(catalog.apply_resource_alias("S",3,"TOTEX","LASTTEX") and catalog.resource_alias_revision==2,"Repeating the same override is a no-op")
	check(catalog.apply_resource_alias("S",3,"fromtex","absent") and not catalog.has_resource("fromtex",3)
		and catalog.get_resource("fromtex",3).is_empty(),"Missing replacement does not read the original name or a cached old raster")
	check(catalog.apply_resource_alias("C",2001,"fromtex") and catalog.get_resource("fromtex",3).get_string_from_ascii()=="fromtex:3"
		and catalog.get_resource("fromtex",2072).get_string_from_ascii()=="fromtex:2072","Group clear reveals ordinary resource precedence across every member")
	check(catalog.get_resource("totex",3).get_string_from_ascii()=="lasttex:3","Group clear affects the exact source only")
	check(not catalog.apply_resource_alias("S",3,"","tosource") and not catalog.apply_resource_alias("S",3,"fromtex","")
		and not catalog.apply_resource_alias("S",3,"fromtex","abcdefghijklmnopq") and not catalog.apply_resource_alias("X",3,"fromtex"),"Malformed alias actions and resrefs are rejected")
	catalog.clear_resource_aliases()
	check(catalog.resource_alias_identity().is_empty() and catalog.get_resource("totex",3).get_string_from_ascii()=="highest tga","Clearing disclosure scope preserves the canonical byte cache and mounted precedence")
	check(catalog.resolved_ready and prior.resolved_ready,"Alias operations never rebuild the mounted resource index")

func run() -> void:
	var args: Dictionary={}
	for arg in OS.get_cmdline_user_args():
		var pair:=arg.trim_prefix("--").split("=",true,1)
		if pair.size()==2:args[pair[0]]=pair[1]
	if not args.has_all(["oracle","report"]) or FileAccess.file_exists(args.report):quit(2);return
	var source: Variant=JSON.parse_string(FileAccess.get_file_as_string(args.oracle))
	if not source is Dictionary or not source.has_all(["rows","lookups"]):quit(2);return
	for row in source.lookups:check(Extensions.from_extension(str(row.extension))==int(row.type),"Original exact extension lookup: "+str(row.extension))
	var folder:=str(args.report)+".resources";DirAccess.make_dir_recursive_absolute(folder);var expected:=0
	for row in source.rows:
		if int(row.type)==65535:continue
		expected+=1
		var file:=FileAccess.open(folder.path_join("asset."+str(row.extension).to_upper()),FileAccess.WRITE);file.store_string("Original type "+str(int(row.type)));file.close()
	for extension in ["unknown_extension",""]:
		var file:=FileAccess.open(folder.path_join("ignored"+("."+extension if not extension.is_empty() else "")),FileAccess.WRITE);file.store_string("Unknown");file.close()
	var catalog:=Catalog.new();check(catalog.mount_directory(folder),"Actual loose catalog mounts without eagerly reading payloads")
	check(catalog.layers.size()==1 and catalog.layers[0].entries.size()==expected and expected==92,"Every native recognized extension is indexed, while unknown/no extension is ignored")
	for row in source.rows:
		if int(row.type)==65535:continue
		var type:=int(row.type);var key:="asset:"+str(type)
		check(catalog.has_resource("ASSET",type) and catalog.get_resource("asset",type).get_string_from_ascii()=="Original type "+str(type),"Actual native catalog indexes and reads exact bytes for type "+str(type))
		check(str(catalog.layers[0].entries[key].path).ends_with("."+str(row.extension).to_upper()),"Reads retain the inventoried filename instead of reconstructing a path: "+str(row.extension))
	var filtered:=Catalog.new();check(filtered.mount_directory(folder,1,[2036,2027]) and filtered.layers[0].entries.size()==2 and filtered.has_resource("asset",2036) and filtered.has_resource("asset",2027),"Explicit type filters still restrict loose indexing to requested resources")
	var unknown:=Loose.new().scan_names(folder,PackedStringArray(["file.unlisted","file"]),[]);check(unknown.entries.is_empty(),"Invalid native type65535 never becomes a resource entry")
	check(not Extensions.REVISION.is_empty(),"Loose-index cache identity includes the recovered map revision")
	verify_resource_aliases(folder,source.rows)
	var file:=FileAccess.open(args.report,FileAccess.WRITE);file.store_string(JSON.stringify({"success":failures.is_empty(),"checks":checks,"failures":failures,"originalRows":source.rows.size(),"originalLookups":source.lookups.size(),"scope":"Complete original extension-table/lookup execution comparisons and actual native loose-folder payload reads for all92 valid native types; unknown/case/exact-filename/type-filter behavior. No renderer/server/GPU/complete resource-loading parity acceptance.","gpu":false,"serverConnections":0},"\t"));file.close();quit(0 if failures.is_empty() else 1)
