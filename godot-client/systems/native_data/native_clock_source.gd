extends RefCounted
# Absolute Win32 microseconds. Normal native providers reuse the installed
# resource extension. The older private direct probe keeps its explicit loader.
const NativeWorldTimer=preload("res://systems/native_data/world_timer.gd")
const DESCRIPTOR="res://.cache/native-clock-source-v1/clock_source.gdextension"
const LIBRARY="res://.cache/native-clock-source-v1/nwn-clock-source.dll"
const LIBRARY_SHA256="497e483e44595a7518b860f92c55e3ab3cef9cd372b15c53a2ac31dfd2498190"
const DESCRIPTOR_TEXT="[configuration]\nentry_symbol=\"nwn_clock_source_candidate_init\"\ncompatibility_minimum=\"4.7\"\nreloadable=false\n[libraries]\nwindows.x86_64=\"res://.cache/native-clock-source-v1/nwn-clock-source.dll\"\n"
const NATIVE_CLASS=&"NwnClockSourceCandidate"
const PACKAGED_DESCRIPTOR="res://native/resource_index.gdextension"
const PACKAGED_CLASS=&"NwnResourceIndex"
const PACKAGED_METHOD=&"clock_direct_sample"
const PACKAGED_SOURCE="native-direct-real-resource-index-v1"
const PROCESS_SOURCE="native-process-clock-resource-index-v1"
const PROCESS_CONFIGURE=&"clock_process_configure"
const PROCESS_READ=&"clock_process_read"
const PROCESS_STATE=&"clock_process_state"
const PROCESS_CLOSE=&"clock_process_close"
var attempted:=false
var library_ready:=false
var packaged:=false
var process_owned:=false
var failure:=""
var samples:=0
var unavailable_samples:=0
var last_sample: Dictionary={}
static func packaged_available()->bool:
	return (OS.get_name()=="Windows" and GDExtensionManager.is_extension_loaded(PACKAGED_DESCRIPTOR)
		and ClassDB.class_exists(PACKAGED_CLASS) and ClassDB.class_has_method(PACKAGED_CLASS,PACKAGED_METHOD))
static func process_available()->bool:
	if not packaged_available():return false
	for method in [PROCESS_CONFIGURE,PROCESS_READ,PROCESS_STATE,PROCESS_CLOSE]:
		if not ClassDB.class_has_method(PACKAGED_CLASS,method):return false
	return true
func initialize_process(threaded: bool,resolution_us: int)->Dictionary:
	if attempted:return {"ready":false,"reason":"The native clock source already has a provider."}
	attempted=true;packaged=true
	if not process_available():return reject("The packaged resource extension does not supply the native process clock.")
	var started: Variant=ClassDB.class_call_static(PACKAGED_CLASS,PROCESS_CONFIGURE,get_instance_id(),threaded,resolution_us)
	if not started is Dictionary or started.get("ready")!=true:return reject("The native process clock could not acquire this owner/configuration.")
	process_owned=true;library_ready=true;failure=""
	return {"ready":true,"phase":"cached-threaded" if threaded else "direct-real-only"}
func configure_process(threaded: bool,resolution_us: int)->bool:
	if not process_owned:return false
	var result: Variant=ClassDB.class_call_static(PACKAGED_CLASS,PROCESS_CONFIGURE,get_instance_id(),threaded,resolution_us)
	return result is Dictionary and result.get("ready")==true
func close_process()->void:
	if not process_owned:return
	ClassDB.class_call_static(PACKAGED_CLASS,PROCESS_CLOSE,get_instance_id())
	process_owned=false;library_ready=false
func initialize(use_packaged: bool=false)->Dictionary:
	if attempted:return {"ready":library_ready,"reason":failure,"phase":"direct-real-only"}
	attempted=true
	packaged=use_packaged
	if OS.get_name()!="Windows":return reject("The native absolute clock provider is not installed for this platform.")
	if packaged:
		if not packaged_available():return reject("The packaged resource extension does not supply the native absolute clock.")
	else:
		if not FileAccess.file_exists(DESCRIPTOR) or FileAccess.get_file_as_string(DESCRIPTOR)!=DESCRIPTOR_TEXT:return reject("Reviewed native clock descriptor is unavailable or changed.")
		if not FileAccess.file_exists(LIBRARY) or FileAccess.get_sha256(LIBRARY)!=LIBRARY_SHA256:return reject("Reviewed native clock library is unavailable or changed.")
		if not GDExtensionManager.is_extension_loaded(DESCRIPTOR):
			# A same-named class from another descriptor is not this reviewed source.
			if ClassDB.class_exists(NATIVE_CLASS):return reject("Native clock class already belongs to another extension.")
			GDExtensionManager.load_extension(DESCRIPTOR)
		if not GDExtensionManager.is_extension_loaded(DESCRIPTOR) or not ClassDB.class_exists(NATIVE_CLASS) or not ClassDB.class_has_method(NATIVE_CLASS,&"sample"):return reject("Native absolute clock extension did not register its source.")
	library_ready=true;failure=""
	return {"ready":true,"phase":"direct-real-only"}
func reject(reason: String)->Dictionary:
	failure=reason;library_ready=false
	return {"ready":false,"reason":failure,"phase":"direct-real-only"}
func read()->Variant:
	if not initialize().ready:return null
	var sample: Variant
	var expected_source: String
	if process_owned:
		sample=ClassDB.class_call_static(PACKAGED_CLASS,PROCESS_READ,get_instance_id())
		expected_source=PROCESS_SOURCE
	elif packaged:
		sample=ClassDB.class_call_static(PACKAGED_CLASS,PACKAGED_METHOD)
		expected_source=PACKAGED_SOURCE
	else:
		sample=ClassDB.class_call_static(NATIVE_CLASS,&"sample")
		expected_source="native-direct-real-candidate-v1"
	samples=mini(samples+1,9007199254740991)
	if not sample is Dictionary or sample.get("ready")!=true or sample.get("source")!=expected_source or (sample.get("phase")!="direct-real-only" and (not process_owned or sample.get("phase")!="cached-threaded")):
		unavailable_samples=mini(unavailable_samples+1,9007199254740991);last_sample={"ready":false,"reason":"Native absolute sample is unavailable."};return null
	var value:=NativeWorldTimer.words(sample.get("microseconds"))
	if value.is_empty():
		unavailable_samples=mini(unavailable_samples+1,9007199254740991);last_sample={"ready":false,"reason":"Native absolute sample has malformed unsigned words."};return null
	# Retain bounded measured metadata, never a stream or fabricated zero sample.
	last_sample={"ready":true,"phase":sample.phase,"source":sample.source,"branch":sample.get("branch"),"microseconds":value.duplicate(),"frequencyKnown":sample.get("frequency_known"),"qpcKnown":sample.get("qpc_known"),"tickMillisecondsKnown":sample.get("tick_ms_known")}
	return value
func state_view()->Dictionary:
	var result:={"attempted":attempted,"libraryReady":library_ready,"reason":failure,"phase":str(last_sample.get("phase","direct-real-only")),"packaged":packaged,"samples":samples,"unavailableSamples":unavailable_samples,"lastSample":last_sample.duplicate(true)}
	if process_owned:result.process=ClassDB.class_call_static(PACKAGED_CLASS,PROCESS_STATE,get_instance_id())
	return result
