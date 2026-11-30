extends SceneTree

const Controllers := preload("res://systems/native_data/native_texture_controller.gd")
const CycleFrames := preload("res://systems/native_data/native_texture_cycle_frames.gd")
const Catalog := preload("res://systems/native_data/resource_catalog.gd")
const TextureData := preload("res://systems/native_data/texture_data.gd")
const FrameView := preload("res://systems/native_render/native_texture_frame_view.gd")
const ArturoImage := preload("res://systems/native_data/native_texture_arturo_image.gd")
const ArturoState := preload("res://systems/native_data/native_texture_arturo_state.gd")
const LifeImage := preload("res://systems/native_data/native_texture_life_image.gd")
const PerlinImage := preload("res://systems/native_data/native_texture_perlin_image.gd")
const WaveImage := preload("res://systems/native_data/native_texture_wave_image.gd")
var checks := 0
var failures := []
var installed := {}

func _initialize() -> void:
	run.call_deferred()

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures.append(label)

func txi(value: String, prior: Dictionary = {}) -> Dictionary:
	return Controllers.parse_txi(value.to_ascii_buffer(),prior)

func test_parser() -> void:
	check(txi("ProcedureType cycle\r\nNUMX 1\r\nNumY 8\r\nfps 12").controller.fps == 12.0,"case-insensitive field and exact Cycle fps")
	check(txi("proceduretype CYCLE").controller.is_empty(),"never invent an uppercase factory alias")
	check(txi("filerange 12\nnumx 4\nproceduretype cycle\nnumy 8").numx == 4,"texture dimensions survive controller replacement")
	check(txi("fps 32\nproceduretype cycle").controller.fps == 1.0,"controller fields before admission are ignored")
	check(txi("proceduretype water",txi("proceduretype cycle")).controller.is_empty(),"unrecognized later procedure clears controller")
	check(txi("proceduretype arturo\narturowidth 32\nchanneltranslate3 4\nchannelscale 4\n1\n0.5\n0.5\n1\nchanneltranslate 0\n0\n0\n0\n0\nspeed 3").controller.channelscale == PackedFloat32Array([1,.5,.5,1]),"installed Arturo counted multiline channel list")
	check(txi("proceduretype arturo\narturowidth 32\nchanneltranslate3 4").controller.channeltranslate == PackedFloat32Array([1,1,1,4]),"indexed translation initializes other channels to native 1.0")
	check(txi("proceduretype arturo\nchannelscale3 -0.5").controller.channelscale.is_empty(),"negative indexed scale is ignored by the stock parser")
	check(txi("proceduretype arturo\nchannelscale\n1\n.5\nendlist\nspeed 3").controller.channelscale==PackedFloat32Array([1,.5]),"stock endlist channel form")
	var binary_profile := "proceduretype arturo\nchannelscale 4 binary\n".to_ascii_buffer()
	binary_profile.append_array(PackedFloat32Array([1.0,.5,.25,0.0]).to_byte_array())
	binary_profile.append_array("\nspeed 3\n".to_ascii_buffer())
	var decoded := Controllers.parse_txi(binary_profile)
	check(decoded.controller.channelscale==PackedFloat32Array([1,.5,.25,0]) and decoded.controller.speed==3,"packed LE list preserves zero bytes and following fields")
	for kind in ["life","perlin","wave"]:
		check(txi("proceduretype " + kind).controller.kind == kind,"shipped admitted procedural family " + kind)

func test_cycle(receipt: Dictionary) -> void:
	for item: Dictionary in receipt.gateCases:
		var clock := Controllers.CycleClock.new()
		clock.local_enabled = not item.requested
		if item.hasController:clock.set_local(item.requested,item.enabled)
		check(clock.local_enabled == item.localAfter,"native local write gate")
	var inputs := [[false,89,2.0,.25,.5,0],[true,90,2.0,.25,.5,0],[true,89,2.0,.125,.125,0],[true,89,2.0,.25,.25,0],[true,89,2.0,.25,.375,0],[true,89,4.0,.25,8.0,0],[true,89,2.0,.5,.125,5]]
	for index in inputs.size():
		var input: Array = inputs[index]
		var expected: Dictionary = receipt.clockCases[index]
		var clock := Controllers.CycleClock.new()
		clock.local_enabled=input[0]
		clock.last_frame=input[1]
		clock.seconds=input[3]
		clock.selected=input[5]
		var published := clock.bind(90,input[4],input[2],6)
		check(published == (clock.selected!=input[5]) and clock.selected==expected.selectedIndex and clock.seconds==expected.accumulatedSeconds,expected.name)
	var clock := Controllers.CycleClock.new()
	check(not clock.bind(90,1.0,32.0,8,false) and clock.seconds==0.0 and clock.last_frame==0,"disabled global gate freezes cycle")
	check(clock.bind(90,1.0,32.0,8,true) and clock.selected==1 and not clock.bind(90,1.0,32.0,8,true),"one texture frame despite repeated bind")

func test_arturo() -> void:
	var shared := Controllers.ArturoScheduler.new()
	var a := Controllers.ArturoClock.new()
	var b := Controllers.ArturoClock.new()
	check(shared.bind(a,1,.03)==-1,"Arturo threshold is strict")
	check(shared.bind(a,1,.001)==1,"first pass starts at shared phase one")
	check(shared.bind(a,1,.04)==-1,"same-owner duplicate bind cannot advance shared phase")
	check(shared.bind(b,1,.04)==2,"other texture shares phase while retaining its own frame witness")
	check(shared.bind(a,2,.04)==0,"shared phase wraps in threes")
	var before := shared.seconds
	check(shared.bind(a,3,1.0,true,true)==-1 and shared.seconds==before,"boot zero-texture route suppresses Arturo")
	check(shared.bind(b,3,1.0,false)==-1 and shared.seconds==before,"global gate freezes shared procedural clock")
	var radial := ArturoImage.seed_field(2,2)
	check(radial.size()==4 and radial[3]==0.0 and radial[0]>radial[1] and radial[1]==radial[2],"native radial sqrt/sine field initialization")
	var random_values := [1,0,192]
	var stepped := ArturoImage.build_next(PackedFloat32Array([1,2,3,4]),PackedFloat32Array([0,0,0,0]),2,2,func():return random_values.pop_front())
	check(stepped==PackedFloat32Array([5,69,5,5]) and random_values.is_empty(),"build phase uses wrapped neighbors, previous height and one random impulse")
	var scratch := PackedByteArray([0,0,0,0,0,0])
	var grid := Vector2i(2,2)
	var size := Vector2i(2,3)
	var current := PackedFloat32Array([10,10,10,10])
	var previous := PackedFloat32Array([0,0,0,0])
	scratch = ArturoImage.render_band(current,previous,grid,size,.25,0,scratch)
	check(scratch==PackedByteArray([129,129,0,0,0,0]),"phase zero writes only the first height band")
	scratch = ArturoImage.render_band(current,previous,grid,size,.25,1,scratch)
	check(scratch==PackedByteArray([129,129,129,129,129,129]),"phase one writes the remainder including odd final row")
	var original := PackedByteArray([10,20,30,40])
	var zeros := PackedByteArray([0,0,0,0])
	check(ArturoImage.distort(original,zeros,grid,1,ArturoImage.distortion_offsets(1,false))==PackedByteArray([40,30,20,10]),"diagonal source distortion wraps the original texels")
	check(ArturoImage.distort(original,zeros,grid,1,ArturoImage.distortion_offsets(2,true))==PackedByteArray([30,40,10,20]),"angular source distortion uses stock lookup step offsets")
	check(ArturoImage.height_to_channels(PackedByteArray([64]),4,PackedFloat32Array([1,2,0,-1]),PackedFloat32Array([0,1,0,.5]))==PackedByteArray([64,127,0,127]),"stock full-byte channel scale, translate and wrapping")
	check(ArturoImage.height_to_channels(PackedByteArray([64]),2,PackedFloat32Array(),PackedFloat32Array())==PackedByteArray([64,64]),"stock packed output uses separate high and low nibble writes")
	var procedure: Dictionary = txi("proceduretype arturo\narturowidth 2\narturoheight 2\ndistort 1").controller
	var state := ArturoState.new()
	var random := func():return 128
	check(state.configure(procedure,Vector2i(2,2),1,original,zeros,random),"Arturo retains the original input texture and initialized height history")
	var render_clock := Controllers.ArturoScheduler.new()
	check(state.bind(render_clock,1,.04,random).is_empty() and state.bind(render_clock,2,.04,random).size()==4,"Arturo publishes pixels in native shared phase two only")
	procedure.distort=0
	check(not state.configure(procedure,Vector2i(2,2),4,PackedByteArray(),PackedByteArray(),random),"zero-distortion Arturo requires a supplied initial height image")

func test_cycle_frames() -> void:
	var source := Image.create_empty(5,5,false,Image.FORMAT_RGBA8)
	for y in 5:
		for x in 5:
			source.set_pixel(x,y,Color8(x*20,y*20,0,255))
	var data := {"width":5,"height":5,"format":"rgba8","mips":[{"width":5,"height":5,"data":source.get_data()}]}
	var frames := CycleFrames.build(data,txi("proceduretype cycle\nnumx 2\nnumy 2"),true)
	check(frames.size()==4,"one independent source image per TID")
	if frames.size()!=4:return
	for index in frames.size():
		var copy := source.get_region(Rect2i(Vector2i(index%2,index/2)*2,Vector2i(2,2)))
		copy.generate_mipmaps()
		check(frames[index].get_data()==copy.get_data(),"raw cell row order with isolated mip level " + str(index))
	check(CycleFrames.rectangle(Vector2i(5,5),Vector2i(2,2),4).size==Vector2i.ZERO,"no out-of-range TID")
	var uploaded: Array[Texture2D] = []
	for image in frames:uploaded.append(ImageTexture.create_from_image(image))
	var view := FrameView.create(uploaded)
	check(view!=null,"shared texture can present independent TIDs")
	if view==null:return
	var sampler := view.get_rid()
	check(sampler.is_valid() and view.get_width()==2 and view.get_height()==2,"stable texture resource reports cell dimensions")
	check(view.get_image().get_data()==frames[0].get_data(),"first bind exposes native initial TID zero")
	check(view.select_frame(3) and view.get_rid()==sampler and view.get_image().get_data()==frames[3].get_data(),"select a different cell without replacing the published texture handle")
	check(not view.select_frame(3) and not view.select_frame(4),"already selected and invalid TIDs cause no writes")

func test_life() -> void:
	var samples := [60,61,99,0]
	var seeded := LifeImage.seed(Vector2i(2,2),4,func():return samples.pop_front())
	check(seeded==PackedByteArray([0,0,0,255,255,0,0,255,255,0,0,255,0,0,0,255]),"Life startup keeps the original strict CRT %100 threshold")
	var image := LifeImage.seed(Vector2i(5,5),4,func():return 0)
	for pixel in [11,12,13]: image[pixel*4]=255
	var updated := LifeImage.next_generation(image,Vector2i(5,5),4)
	check(updated[7*4]==255 and updated[12*4]==255 and updated[17*4]==255,"Life uses the original three-neighbor birth and survival")
	check(updated[11*4]==0 and updated[11*4+2]==128 and updated[12*4+1]==4,"Life publishes age and death tint separately from occupancy")
	var clock := LifeImage.Clock.new()
	check(not clock.bind(4) and clock.bind(5) and not clock.bind(9) and not clock.bind(10,false) and clock.bind(10),"Life generation runs every fifth admitted render frame")

func test_perlin() -> void:
	var flat := PerlinImage.build(8,func():return 64)
	check(flat.size()==64 and flat.count(127)==64,"neutral signed octaves preserve the original midpoint")
	var state := PerlinImage.new()
	state.previous=PackedByteArray([0])
	state.next=PackedByteArray([128])
	check(state.bind(1,.125,1,func():return 64)==PackedByteArray([64]),"once-per-frame Perlin interpolation uses native DeltaT four")
	check(state.bind(1,.125,1,func():return 64).is_empty() and state.phase==.5,"duplicate binding leaves procedural phase intact")
	check(state.bind(2,.125,1,func():return 64)==PackedByteArray([128]) and state.phase==1.0,"exact Perlin threshold keeps the supplied next noise image")
	check(state.bind(3,.3125,1,func():return 64)==PackedByteArray([127]) and state.phase==.25,"long frame rebuilds Perlin height once and removes whole elapsed phases")

func test_wave() -> void:
	var state := WaveImage.new()
	state.initialize(Vector2i(2,2),func():return 100)
	check(state.previous==PackedFloat32Array([127,127,127,127]),"wave initializes the previous height to stock midpoint")
	state.previous.fill(50.0)
	var impulse := [1,1,31]
	check(state.bind(1,0,func():return impulse.pop_front())==PackedByteArray([150,150,150,150]),"wave advances the original finite-difference height")
	check(state.previous==PackedFloat32Array([100,100,100,131]) and state.bind(1,.04,func():return 0).is_empty(),"wave applies its random impulse to the old height after swapping and runs once")
	var long_frame := WaveImage.new()
	var short_frame := WaveImage.new()
	long_frame.initialize(Vector2i(7,3),func(): return 220)
	short_frame.initialize(Vector2i(7,3),func(): return 220)
	var capped := long_frame.bind(1,1.0,func():return 0)
	check(capped==short_frame.bind(1,.04,func():return 0) and capped.count(215)==21,"wave caps DeltaT at .04 and saturates the rendered height")

func test_installed(install: String) -> void:
	var catalog := Catalog.new()
	check(catalog.mount_install(install),"open installed texture corpus")
	for name in ["tcm02_wtfall01","trm02_wtfall01","tno01_wtfall01","trs02_wtfall01"]:
		var profile := Controllers.parse_txi(catalog.get_resource(name,2022))
		var raster := TextureData.new().parse(catalog.get_resource(name,3),3)
		var images := CycleFrames.build(raster,profile,true)
		check(profile.controller.get("fps") == 12.0 and profile.numx==1 and profile.numy==8 and images.size()==8,name+" loads eight independent original waterfall cells")
		if images.size()!=8:continue
		var distinct := {}
		for image in images:distinct[hash(image.get_data())]=true
		check(distinct.size()>1 and images[0].has_mipmaps(),name+" retains changing pixels and independent mipmaps")
		installed[name]={"size":str(images[0].get_size()),"frames":images.size(),"distinct":distinct.size()}
	var arturo := Controllers.parse_txi(catalog.get_resource("c_air_skin",2022))
	check(arturo.controller.channelscale==PackedFloat32Array([1.0,.5,.5,1.0]) and arturo.controller.channeltranslate.is_empty() and arturo.controller.distort==1,"preserve installed Arturo RGBA channel list")
	var procedural := Controllers.parse_txi(catalog.get_resource("shinywaterarturo",2022))
	check(procedural.controller.kind=="arturo" and procedural.defaultwidth==64 and procedural.defaultheight==64,"texture-less procedural descriptor supplies original default image size")

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size()<2:
		quit(2)
		return
	var native: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	check(native is Dictionary and native.sha256=="3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a","pinned native receipt")
	test_parser()
	if native is Dictionary:test_cycle(native)
	test_arturo()
	test_cycle_frames()
	test_life()
	test_perlin()
	test_wave()
	if args.size()>=3:test_installed(args[2])
	var result := {"checks":checks,"failures":failures,"installed":installed}
	var output := FileAccess.open(args[1],FileAccess.WRITE)
	if output != null:output.store_string(JSON.stringify(result,"\t"))
	print(JSON.stringify(result))
	quit(0 if failures.is_empty() else 1)
