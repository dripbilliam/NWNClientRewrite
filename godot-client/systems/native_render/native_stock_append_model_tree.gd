extends RefCounted

const SHIELD_BASE_ITEMS := [14,56,57]
const COMPOUND_PART_ROLES := ["right_hand_part2","right_hand_part3","left_hand_part2","left_hand_part3"]
const DROPPED_COMPOUND_ROLES := ["ground_part2","ground_part3"]

# Gob::Append creates the appended model's active Part tree with the existing
# Gob as its owner. The named join Part keeps its authored children, then
# receives the appended root (0x14008c0df–0x14008c1ae).
static func _primary_append(piece: Dictionary) -> bool:
	var slot: Variant = piece.get("partIndex")
	return not piece.has("equipmentSlot") and piece.get("attachment","")!="pq" and not str(piece.get("anchor","")).is_empty() \
		and slot is int and slot>=0 and slot<18

static func bow_attachment(piece: Dictionary) -> bool:
	var item: Dictionary = piece.get("equipmentVisual", {})
	return (piece.get("attachment") == "pq" and piece.get("equipmentSlot") == 16
		and str(piece.get("anchor","")).to_lower() == "lhand" and item.get("baseItem") in [8,11]
		and item.get("modelType") == 2 and item.get("itemFlag2a8") == 0 and piece.get("nativeCompoundFallback") == false)

static func dropped_compound_secondary(piece: Dictionary) -> bool:
	return piece.get("nativeGroundCompound",false)==true and piece.get("nativeVisualScope") in [254,253]

static func uses_ascii_bow_shadow(piece: Dictionary) -> bool:
	return piece.get("nativeVisualScope") in [254,253] and (bow_attachment(piece) or piece.get("nativeGroundBow",false)==true)

static func _attached_role(piece: Dictionary, anchor: String) -> String:
	if dropped_compound_secondary(piece):
		return DROPPED_COMPOUND_ROLES[254-int(piece.nativeVisualScope)]
	# Standard unskinned FE resolves the head base. Each ordinary rigid
	# single-model wield slot has its own Gob and current Part binding.
	if piece.get("nativeVisualScope")==254 and anchor=="head_g" and not piece.has("equipmentSlot") and piece.get("attachment","")!="pq":
		return "head"
	if piece.get("partIndex")==18 and piece.get("nativeVisualScope")==18 and anchor.is_empty() \
		and not piece.has("equipmentSlot") and piece.get("attachment","")!="pq":
		return "robe"
	if piece.get("nativeVisualScope")==243 and anchor.is_empty() and not piece.has("equipmentSlot") and piece.get("attachment","")!="pq":
		return "cloak"
	if bow_attachment(piece):
		match piece.get("nativeVisualScope"):
			255:return "right_hand"
			254:return "right_hand_part2"
			253:return "right_hand_part3"
	var visual: Dictionary=piece.get("equipmentVisual",{})
	if (piece.get("attachment")=="pq" and visual.get("modelType")==2 and visual.get("itemFlag2a8")==0
			and piece.get("nativeCompoundFallback",true)==false and visual.get("baseItem") not in [8,11,14,56,57]):
		var hand := ""
		if piece.get("equipmentSlot")==16 and anchor=="rhand":hand="right_hand"
		elif piece.get("equipmentSlot")==32 and anchor=="lhand":hand="left_hand"
		if not hand.is_empty():
			match piece.get("nativeVisualScope"):
				255:return hand
				254:return hand+"_part2"
				253:return hand+"_part3"
	if piece.get("attachment")=="pq" and visual.get("modelType")==0 and visual.get("itemFlag2a8")==0:
		# SwitchWeaponEvent publishes slot 16/rhand before slot 32. Its
		# selected left shield uses lforearm, while a weapon uses lhand.
		if piece.get("equipmentSlot")==16 and anchor=="rhand":return "right_hand"
		if piece.get("equipmentSlot")==32:
			if visual.get("baseItem") in SHIELD_BASE_ITEMS:
				if anchor=="lforearm" and piece.get("nativeVisualScope")==255:return "shield"
			elif anchor=="lhand":return "left_hand"
	return ""

static func wield_role(role: String) -> bool:
	return role in ["right_hand","left_hand","shield"] or role in COMPOUND_PART_ROLES

static func position_orientation_role(role: String) -> bool:
	return wield_role(role) or role in DROPPED_COMPOUND_ROLES

static func _rigid_compound_model(model: Dictionary) -> bool:
	if (not model.has("model_bytes") or not model.has("raw_bytes") or model.get("classification_flags")!=0
			or model.get("supermodel","") not in ["","null"] or not model.get("animations",[]).is_empty()):
		return false
	return _identity_root(model)

static func _identity_root(model: Dictionary) -> bool:
	var root: Dictionary=model.nodes[0]
	return (root.flags==1 and root.position==[0.0,0.0,0.0]
		and root.orientation==[0.0,0.0,0.0,1.0] and root.scale==1.0)

static func _compiled_ground_bow_rest(model: Dictionary) -> bool:
	# Compiled bow components can inherit the text bowshot without playing it
	# on the ground. The authored binary tree owns the rest pose and geometry.
	if (model.get("classification_flags")!=4 or not model.has("model_bytes") or not model.has("raw_bytes")
			or model.get("stock_gob_shadow_definitions",[]).is_empty() or not _identity_root(model)):
		return false
	var clips: Array=model.get("animations",[])
	return (clips.size()==1 and clips[0].name=="bowshot"
		and clips[0].get("inheritedFrom","")==model.get("supermodel","")
		and not str(clips[0].get("inheritedFrom","")).is_empty())

static func _admitted_dropped_compound(pieces: Array) -> bool:
	# CreateItem calls the three selectors in order. FE and FD retain independent Gobs.
	if pieces.size()!=3:return false
	for index in pieces.size():
		var piece: Dictionary=pieces[index]
		if (piece.get("nativeGroundCompound",false)!=true or piece.get("equipmentSlot")!=0
				or not str(piece.get("anchor","")).is_empty() or piece.get("nativeVisualScope")!=255-index
				or piece.get("attachment","")!=("pq" if index>0 else "")):
			return false
		var model: Dictionary=piece.bundle.value
		var bow_shadow: bool=uses_ascii_bow_shadow(piece) and (model.get("stock_ascii_bow_shadow")==true or _compiled_ground_bow_rest(model))
		if not _rigid_compound_model(model) and not bow_shadow:
			return false
	return true

static func _published_position_orientation(rig: Dictionary, holder: Node3D, joint: int) -> bool:
	for binding: Dictionary in rig.get("attachments",[]):
		var index: int=binding.node
		if rig.nodes[index]!=holder:continue
		return binding.anchor==joint and not binding.has("external_anchor") and binding.get("flags",0)==0 \
			and binding.scale==[1.0,1.0,1.0]
	return false

static func prepare(actor: Node3D, pieces: Array) -> Dictionary:
	var rig: Dictionary = actor.rigs.entities.get(actor.object_id,{})
	var model_parts: Array = rig.get("model_parts",[])
	if model_parts.size()!=pieces.size() or actor.impact_parts.is_empty():
		return {}
	if pieces[0].get("nativeGroundCompound",false) and not _admitted_dropped_compound(pieces):
		return {}
	var impact := {}
	for entry: Dictionary in actor.impact_parts:
		if impact.has(entry.index):
			return {}
		impact[entry.index]=entry
	var physical := {}
	var children := {}
	var begin := -1
	var attached := {}
	var compound := {}
	var attached_count := 0
	var joins: Array[Dictionary] = []
	for model_index in pieces.size():
		var piece: Dictionary = pieces[model_index]
		var bundle: Dictionary = piece.bundle
		var model: Dictionary = bundle.value
		var source: Array = model.get("stock_gob_shadow_definitions",[])
		var installed: Array = model_parts[model_index]
		if source.is_empty() or source.size()!=installed.size() or source.size()!=model.nodes.size() or float(piece.get("scale",1.0))!=1.0:
			return {}
		var append := model_index>0
		var anchor := str(piece.get("anchor","")).to_lower()
		var role:=_attached_role(piece,anchor) if append else ""
		var root_clothing:=role in ["robe","cloak"]
		var bow_secondary:=uses_ascii_bow_shadow(piece)
		var joint := -1
		var compound_selector := -1
		var shadow_anchor := -1
		if append:
			if (role.is_empty() and not _primary_append(piece)) or attached.has(role):
				return {}
			joint = begin if root_clothing or dropped_compound_secondary(piece) else int(actor.impact_lookup.get(anchor,-1))
			if joint<0 or not physical.has(joint) or physical[joint].model!=0:
				return {}
			shadow_anchor=joint
			var visual: Dictionary=piece.get("equipmentVisual",{})
			if visual.get("modelType")==2:
				if bow_secondary:
					if model.get("stock_ascii_bow_shadow") != true:return {}
				elif not _rigid_compound_model(model):return {}
				var slot: int=piece.equipmentSlot
				compound_selector=piece.nativeVisualScope
				if compound_selector==255:
					if compound.has(slot):return {}
					compound[slot]={"next":254,"root":int(installed[0]),"hand":joint,"visual":visual}
				else:
					var group: Dictionary=compound.get(slot,{})
					if (group.is_empty() or group.next!=compound_selector or group.hand!=joint
							or group.visual!=visual or not physical.has(group.root)):
						return {}
					# Bow components physically anchor to FF. Other enrolled
					# rigid compound items retain the existing hand-pose proof.
					shadow_anchor=group.root
					group.next-=1
		else:
			begin = int(installed[0])
		var attachment_joint := shadow_anchor if bow_secondary else joint
		for part_index in source.size():
			if source[part_index].get("skin_bounds_only",false) and not root_clothing and not bow_secondary:
				return {}
			var index: int = installed[part_index]
			var record: Dictionary = impact.get(index,{})
			var part := actor.rigs.node_at(actor.object_id,index) as Node3D
			if physical.has(index) or record.get("model")!=model_index or not is_instance_valid(part) or not actor.is_ancestor_of(part):
				return {}
			var authored_parent: int = model.nodes[part_index].parent
			var parent := int(installed[authored_parent]) if authored_parent>=0 else attachment_joint
			if record.get("parent")!=parent or (part_index==0)!=(authored_parent<0):
				return {}
			if authored_parent>=0:
				if part.get_parent()!=physical[parent].node:
					return {}
			else:
				var holder := part.get_parent() as Node3D
				if holder==null:
					return {}
				if position_orientation_role(role):
					if not actor.is_ancestor_of(holder) or not _published_position_orientation(rig,holder,attachment_joint):
						return {}
				elif root_clothing:
					if holder.transform!=Transform3D.IDENTITY or holder.get_parent()!=physical[joint].node.get_parent():
						return {}
				elif holder.transform!=Transform3D.IDENTITY or append and holder.get_parent()!=physical[joint].node:
					return {}
				if not role.is_empty():
					attached[role]={"root":index,"model":model_index,"node":weakref(holder),
						"anchor":weakref(physical[shadow_anchor].node),"part_count":source.size(),"compound_selector":compound_selector}
					if compound_selector in [254,253] and not bow_secondary:
						attached[role].compound_hand=weakref(physical[joint].node)
						attached[role].compound_holder=weakref(physical[shadow_anchor].node.get_parent())
					attached_count+=source.size()
					parent=-1
				elif append:
					joins.append({"root":index,"parent":parent,"anchor":anchor,"model":model_index})
			physical[index]={"node":part,"source":source[part_index],"rig_part":index,"model":model_index,"part":part_index,"parent":parent}
			if not children.has(parent):
				children[parent]=[]
			children[parent].append(index)
	if physical.size()!=impact.size() or begin<0:
		return {}
	for group: Dictionary in compound.values():
		if group.next!=252:return {}
	var body := _ordered(physical,children,begin,physical.size()-attached_count)
	if body.is_empty():
		return {}
	body.joins=joins
	body.attachments={}
	for role: String in attached:
		var secondary: Dictionary=attached[role]
		var tree := _ordered(physical,children,secondary.root,secondary.part_count)
		if tree.is_empty():
			return {}
		body.attachments[role]={"tree":tree,"model":secondary.model,"node":secondary.node,"anchor":secondary.anchor,
			"compound_selector":secondary.compound_selector}
		if secondary.has("compound_hand"):
			body.attachments[role].compound_hand=secondary.compound_hand
			body.attachments[role].compound_holder=secondary.compound_holder
	return body

static func _ordered(physical: Dictionary, children: Dictionary, root: int, count: int) -> Dictionary:
	var open: Array[int]=[root]
	var ordered: Array[Dictionary]=[]
	var parents:=PackedInt32Array()
	var definitions: Array[Dictionary]=[]
	var parts: Array[WeakRef]=[]
	var slots := {}
	while not open.is_empty():
		var source_index: int=open.pop_back()
		var row: Dictionary=physical[source_index]
		var parent: int=slots.get(row.parent,-1)
		var index:=definitions.size()
		slots[source_index]=index
		var definition: Dictionary=row.source.duplicate()
		definition.children=[]
		if parent>=0:
			definitions[parent].children.append(index)
		definitions.append(definition)
		parents.append(parent)
		parts.append(weakref(row.node))
		ordered.append({"model":row.model,"part":row.part,"rig_part":source_index})
		var next: Array=children.get(source_index,[])
		for child in range(next.size()-1,-1,-1):
			open.append(next[child])
	if definitions.size()!=count:
		return {}
	return {"definitions":definitions,"parents":parents,"parts":parts,"ordered":ordered}
