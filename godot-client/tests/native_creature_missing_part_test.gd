extends SceneTree

const Creatures=preload("res://systems/native_render/creature_stream.gd")

class Catalog extends RefCounted:
	var models: Dictionary={}
	func has_resource(name: String,type: int) -> bool:
		return type==2002 and models.has(name)

func _initialize() -> void:
	var renderer=Creatures.new()
	var catalog:=Catalog.new()
	renderer.catalog=catalog
	catalog.models={"pmh0":true,"pmh0_handl186":true}
	var capart: Array=[]
	capart.resize(18)
	capart[9]={"MDLNAME":"neck","NODENAME":"neck_g"}
	capart[17]={"MDLNAME":"handl","NODENAME":"lhand_g"}
	renderer.tables={"appearance":{"orderedRows":[{"RACE":"H","MODELTYPE":"P"}]},
		"gender":{"orderedRows":[{"GENDER":"M"}]},"racialtypes":{"orderedRows":[{"Label":"Human"}]},
		"phenotype":{"orderedRows":[{"DefaultPhenoType":"0"}]},"capart":{"orderedRows":capart}}
	var actor:={"id":5,"objectType":5,"replicated":{"position":[1,2,3]},
		"appearance":{"appearance":0,"gender":0,"phenotype":0,"bodyParts":[{"index":9,"value":186},{"index":17,"value":186}]}}
	renderer._plan_object(actor)
	var visible: bool=renderer.plans.size()==1 and renderer.plans[0].pieces.map(func(p):return p.model)==["pmh0","pmh0_handl186"]
	var reported: bool=renderer.stats.warnings.size()==1 and renderer.stats.warnings[0].model=="pmh0_neck186" and renderer.stats.object_failures.is_empty()
	var queued: bool=renderer.waiting.size()==2 and renderer.model_specs.size()==2
	catalog.models.erase("pmh0")
	actor.id=6
	renderer._plan_object(actor)
	var rejected: bool=renderer.plans.size()==1 and renderer.stats.object_failures.get(6,{}).get("model")=="pmh0"
	renderer.free()
	if not (visible and reported and queued and rejected):
		push_error("Missing modular part test failed: "+str([visible,reported,queued,rejected]))
		quit(1)
		return
	print("CREATURE_MISSING_PART_TEST PASS")
	quit()
