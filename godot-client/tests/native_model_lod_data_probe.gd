extends SceneTree

const Lod := preload("res://systems/native_data/native_model_lod_data.gd")
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	run.call_deferred()

func check(result: bool,label: String) -> void:
	checks+=1
	if not result:failures.append(label)

func float_bits(bits: int) -> float:
	var bytes:=PackedByteArray([0,0,0,0])
	bytes.encode_u32(0,bits)
	return bytes.decode_float(0)

func verify_parser() -> void:
	var absent:=Lod.parse(PackedByteArray())
	check(absent.companion and absent.names==["","",""] and absent.thresholds==PackedFloat32Array([99999,99999]),"Demanded empty file uses initialized slots")
	var base_only:=Lod.parse("BASE".to_ascii_buffer())
	check(base_only.names==["base","",""] and base_only.thresholds==absent.thresholds,"EOF after primary model")
	var complete:=Lod.parse("BASE\r\n\t4.0 middle\n7.0 FAR".to_ascii_buffer())
	check(complete.names==["base","middle","far"] and complete.thresholds==PackedFloat32Array([4,7]),"CRLF, whitespace and normal float fields")
	var partial:=Lod.parse("main 6middle bad far".to_ascii_buffer())
	check(partial.names==["main","middle",""] and partial.thresholds==PackedFloat32Array([6,99999]),"Float needs no separator and malformed far threshold stops")
	var nameless:=Lod.parse("main 6 ".to_ascii_buffer())
	check(nameless.names==["main","",""] and nameless.thresholds==PackedFloat32Array([6,99999]),"A successfully scanned threshold survives EOF in the following model name")
	var absent_mid:=Lod.parse("main 1 NuLl -2.5e+1 far".to_ascii_buffer())
	check(absent_mid.names==["main","","far"] and absent_mid.thresholds==PackedFloat32Array([1,-25]),"NULL is case-insensitive; far can exist without middle")
	var prefixed:=Lod.parse("main +0x1.8p+1 mid inf far".to_ascii_buffer())
	check(prefixed.names==["main","mid","far"] and prefixed.thresholds[0]==3.0 and is_inf(prefixed.thresholds[1]),"CRT hexadecimal and infinity numeric fields")
	var embedded_nul:=PackedByteArray("main".to_ascii_buffer())
	embedded_nul.append(0)
	embedded_nul.append_array(" 1 unavailable".to_ascii_buffer())
	check(Lod.parse(embedded_nul).names==["main","",""],"C string terminator stops the companion")
	var capped:=Lod.parse(("a".repeat(63)+"4middle 8far").to_ascii_buffer())
	check(capped.names==["a".repeat(63),"middle","far"],"scanned model writes exactly 63 characters")
	check(Lod.squared_distance(Vector3(11.0,10.0,13.0),Vector3(5.0,7.0,13.0),Vector3(1.0,0.0,0.0))==34.0,"Squared camera distance uses retained position and rotated center")

func run() -> void:
	var args:=OS.get_cmdline_user_args()
	if args.size()!=2:
		quit(2)
		return
	verify_parser()
	var oracle: Variant=JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	check(oracle is Dictionary and oracle.get("pin")=="3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a","Pinned stock executable SHA-256")
	if oracle is Dictionary:
		for index in oracle.cases.size():
			var row: Dictionary=oracle.cases[index]
			var thresholds:=PackedFloat32Array([float_bits(row.authored_bits[0]),float_bits(row.authored_bits[1])])
			var tier:=Lod.tier(int(row.current),bool(row.enabled),bool(row.mid),bool(row.far),float_bits(row.scale_bits),thresholds,float_bits(row.distance_bits))
			check(tier==int(row.tier) and (tier!=int(row.current))==bool(row.reset),"Original selector/reset case "+str(index))
	var result:={"checks":checks,"failures":failures}
	var file:=FileAccess.open(args[1],FileAccess.WRITE)
	if file!=null:
		file.store_string(JSON.stringify(result,"\t"))
		file.close()
	print(JSON.stringify(result))
	quit(0 if failures.is_empty() else 1)
