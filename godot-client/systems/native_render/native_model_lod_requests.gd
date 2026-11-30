extends RefCounted

const Lod := preload("res://systems/native_data/native_model_lod_data.gd")
const Spheres := preload("res://systems/native_data/native_model_lod_sphere.gd")

var _jobs: Dictionary = {}
var _groups: Dictionary = {}
var sphere_resolver: Callable

func request(assets, name: String, animated: bool=false, construction_key: String="", model_options: Dictionary={}) -> bool:
	var key := name if construction_key.is_empty() else construction_key
	if _groups.has(key): return true
	if not assets.catalog.has_resource(name,Lod.RESOURCE_TYPE):return false
	var id: int=assets.request(name,Lod.RESOURCE_TYPE,"bytes")
	if id<0:return false
	_groups[key]={}
	_jobs[id]={"name":key,"resource":name,"tier":-1,"animated":animated,"model_options":model_options}
	return true

func owns(id: int) -> bool:
	return _jobs.has(id)

func pending() -> bool:
	return not _jobs.is_empty()

func pending_group(key: String) -> bool:
	return _groups.has(key)

func clear() -> void:
	_jobs.clear()
	_groups.clear()

func completed(assets,id: int,result: Dictionary) -> Dictionary:
	var job: Dictionary=_jobs[id]
	_jobs.erase(id)
	var name: String=job.name
	var group: Dictionary
	if job.tier<0:
		# Failed Demand takes the requested primary, whereas a successfully
		# demanded companion always owns the authored (even absent) primary.
		var parsed := Lod.parse(result.bytes) if str(result.get("error","")).is_empty() else {}
		var names: Array=parsed.get("names",[job.resource,"",""])
		var animated: bool=job.animated
		group={"name":name,"remaining":0,"bundles":[{},{},{}],"spheres":[{},{},{}],"thresholds":parsed.get("thresholds",PackedFloat32Array()),"primary_error":"","animated":animated}
		_groups[name]=group
		for index in 3:
			var resref := str(names[index])
			if resref.is_empty():continue
			var request_id: int=assets.request(resref,Lod.MDL_TYPE,"actor-model" if animated else "static-model",_tier_options(job.model_options,animated))
			if request_id<0:
				if index==0:group.primary_error=str(assets.failure)
				continue
			_jobs[request_id]={"name":name,"tier":index}
			group.remaining+=1
	else:
		group=_groups[name]
		group.remaining-=1
		if str(result.get("error","")).is_empty():
			group.bundles[job.tier]=result
			if not group.thresholds.is_empty():
				group.spheres[job.tier]=sphere_resolver.call(result,int(job.tier)) if sphere_resolver.is_valid() else Spheres.authored(result.value,result.bytes,bool(group.animated))
		elif job.tier==0:group.primary_error=error_text(result)
	if group.remaining>0:return {}
	_groups.erase(name)
	return finish(group)

static func _tier_options(options: Dictionary, animated: bool) -> Dictionary:
	if not animated:
		return options
	var result := options.duplicate()
	result.relevant_tracks=true
	return result

static func error_text(result: Dictionary) -> String:
	return str(result.get("error","Original LOD model unavailable"))

static func finish(group: Dictionary) -> Dictionary:
	var base: Dictionary=group.bundles[0]
	if base.is_empty():
		return {"name":group.name,"result":{"error":group.primary_error if not group.primary_error.is_empty() else "Original LOD companion has no primary model"}}
	var active: bool=not group.spheres[0].is_empty()
	for index in [1,2]:
		# A missing authored alternate is a real stock fallback. A loaded model
		# with a different active owner cannot be treated as a missing alternate.
		if not group.bundles[index].is_empty() and group.spheres[index].is_empty():active=false
	if active and (not group.bundles[1].is_empty() or not group.bundles[2].is_empty()):
		var with_lod := base.duplicate()
		with_lod.stock_model_lod={"spheres":group.spheres,"thresholds":group.thresholds,"alternates":[group.bundles[1],group.bundles[2]],"animated":group.animated}
		base=with_lod
	return {"name":group.name,"result":base}
