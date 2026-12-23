extends SceneTree

func _initialize() -> void:
	const EXTENSION := "res://native/particle_kernel.gdextension"
	if not GDExtensionManager.is_extension_loaded(EXTENSION) \
			and GDExtensionManager.load_extension(EXTENSION) != GDExtensionManager.LOAD_STATUS_OK:
		push_error("Cannot load the native kernel")
		quit(1)
		return
	if ClassDB.class_exists("NwnLightHistory") or not ClassDB.class_has_method("NwnParticleKernel","animation_keys_valid"):
		push_error("Wrong native kernel or duplicate light selector")
		quit(1)
		return
	var valid: Variant = ClassDB.class_call_static("NwnParticleKernel","animation_keys_valid",PackedFloat32Array([0,1,2,3]),0,1,1,3)
	if valid != true:
		push_error("Active kernel rejected a valid animation key range")
		quit(1)
		return
	print("Native kernel executed, retired shadow selection absent and light history class removed")
	quit(0)
