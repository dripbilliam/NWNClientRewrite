extends RefCounted
# Shared native services for scene queries, movement, animation and wind.
static var extension: Resource
static func enabled() -> bool:
	var args:=OS.get_cmdline_user_args()
	if args.has("--particle-kernel=gd"): return false
	if args.has("--particle-kernel=compiled"): return true
	var choice:=OS.get_environment("NWN_PARTICLE_KERNEL")
	return choice=="compiled" or choice!="gd" and OS.get_name()=="Windows"
static func available() -> bool:
	if ClassDB.class_exists("NwnParticleKernel"): return true
	extension=load("res://native/particle_kernel.gdextension")
	return extension!=null and ClassDB.class_exists("NwnParticleKernel")
