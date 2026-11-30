extends RefCounted

const Table := preload("res://systems/native_data/two_da.gd")
const Binary := preload("res://systems/native_data/binary_data.gd")
const Columns := preload("res://systems/native_data/creation_feat_tables.gd")
const Freeze := preload("res://systems/native_data/ruleset_cache.gd")
const Builtin := ["Bard","Cleric","Druid","Paladin","Ranger","Wiz_Sorc","Innate"]
const BINDING := &"_stock_spell_column_source"
const DETACHED := &"_stock_spell_draft_column"
const DETACH_COLUMNS := &"stock_spell_detach_columns"
# Layout of the pinned installed baseline, plus the ordinary radial's supported
# authored continuation fields. A class selecting one of these keeps its UI
# column resident and uses the separate cache only as a level consumer.
const METADATA := ["Label","Name","IconResRef","School","Range","VS","MetaMagic","TargetType","ImpactScript",
	"ConjTime","ConjAnim","ConjHeadVisual","ConjHandVisual","ConjGrndVisual","ConjSoundVFX","ConjSoundMale","ConjSoundFemale",
	"CastAnim","CastTime","CastHeadVisual","CastHandVisual","CastGrndVisual","CastSound","Proj","ProjModel","ProjType","ProjSpwnPoint",
	"ProjSound","ProjOrientation","ImmunityType","ItemImmunity","SubRadSpell1","SubRadSpell2","SubRadSpell3","SubRadSpell4",
	"SubRadSpell5","SubRadSpell6","SubRadSpell7","SubRadSpell8","Category","Master","UserType","SpellDesc","UseConcentration",
	"SpontaneouslyCast","AltMessage","HostileSetting","FeatID","Counter1","Counter2","HasProjectile","TargetShape","TargetSizeX",
	"TargetSizeY","TargetFlags"]

var _scope: Array = []
var _spell_sha := ""
var _spell_metadata: Dictionary = {}
var _classes: Dictionary = {}
var _metadata_columns: Dictionary = {}
var _class_columns: Dictionary = {}
var _source_columns: Dictionary = {}
var _limit := 11
var _engine_entry: Variant
var loads := 0
var hits := 0
var cold_zero := 0

static func publication(scope: Array,digest: String,classes: Dictionary,metadata: Dictionary,columns: Dictionary={}) -> Dictionary:
	return {"scope":scope.duplicate(),"sha256":digest,"metadata":metadata,"classes":classes,"strings":columns}

static func detachable_columns(classes: Dictionary) -> Dictionary:
	var protected := {}
	for column: String in Builtin+METADATA:protected[column.to_lower()]=true
	var custom := {}
	var class_columns := Columns.columns(classes)
	for id in mini(255,classes.get("orderedRows",[]).size()):
		var selected := Columns.cell(classes,id,"SpellTableColumn",class_columns)
		var key: String = selected.text.to_lower()
		if not selected.found or key in ["","****"] or protected.has(key) or custom.has(key):continue
		var caster:=Columns.integer(classes,id,"SpellCaster",class_columns)
		var player:=Columns.integer(classes,id,"PlayerClass",class_columns)
		if caster.ready and player.ready and (int(caster.value)!=0 or int(player.value)==0):custom[key]=true
	return custom

static func has_detachable_header(bytes: PackedByteArray,custom: Dictionary) -> bool:
	# Worker routing needs only the actual column line, before a generic cache
	# lease can own the expanded graph. Match the existing 2DA scanner.
	if custom.is_empty():return false
	var reader:=Binary.new(bytes)
	var offset:=0
	var signature:=false
	var allow_default:=true
	while offset<bytes.size():
		var ending:=bytes.find(10,offset)
		if ending<0:ending=bytes.size()
		var line:=reader.text(offset,ending-offset).replace("\r","").strip_edges()
		offset=ending+1
		if line.is_empty() or line.begins_with(";"):continue
		if not signature:
			if not line.begins_with("2DA V"):return false
			signature=true
			continue
		if allow_default and line.to_upper().begins_with("DEFAULT:"):
			allow_default=false
			continue
		for header: String in Table.new().tokens(line):
			if custom.has(header.to_lower()):return true
		return false
	return false

static func partition(spell: Dictionary,custom: Dictionary) -> Dictionary:
	var headers: Array = spell.get("columns",[])
	var ordered: Array = spell.get("orderedCells",[])
	var labels: Array = spell.get("rowLabels",[])
	if headers.is_empty() or ordered.size()!=labels.size():return {}
	var indices := PackedInt32Array()
	var retained: Array = []
	var raw := {}
	for index in headers.size():
		var label: String = headers[index]
		var key := label.to_lower()
		if custom.has(key):
			# C2DA accepts the first physical column of a case-insensitive
			# lookup, but an ordinary exact label lookup may see both values.
			var column := PackedStringArray()
			for row: Array in ordered:column.append(row[index])
			if not raw.has(label):raw[label]=column
		else:
			indices.append(index)
			retained.append(label)
	if raw.is_empty():
		return {}
	var rows: Array = []
	var cells: Array = []
	var by_label := {}
	for index in ordered.size():
		var row := {}
		var values: Array = []
		for physical: int in indices:
			var field: String = headers[physical]
			var value: String = ordered[index][physical]
			if not row.has(field):row[field]=value
			values.append(value)
		rows.append(row)
		cells.append(values)
		var label: String = labels[index]
		if label.is_valid_int():by_label[int(label)]=row
	var metadata := {"defaultValue":spell.defaultValue,"columns":retained,"rows":by_label,
		"orderedRows":rows,"orderedCells":cells,"rowLabels":labels}
	Freeze.freeze(metadata)
	raw.make_read_only()
	return {"metadata":metadata,"strings":raw}

func adopt(scope: Array,prepared: Dictionary) -> bool:
	# Scope is the admitted connection/catalog serial, not the terrain epoch.
	# The same connection can retain the game rules across area transitions.
	if scope.size()!=2 or not scope[0] is int or not scope[1] is int or scope[0]<0 or scope[1]<0 \
		or (not _scope.is_empty() and (scope[0]<_scope[0] or scope[0]==_scope[0] and scope[1]<=_scope[1])) \
		or prepared.get("scope")!=scope or prepared.get("sha256","").is_empty() or prepared.get("metadata",{}).is_empty():
		return false
	_scope=scope.duplicate()
	_spell_sha=prepared.sha256
	_spell_metadata=prepared.metadata
	_classes=prepared.classes
	_metadata_columns=Columns.columns(_spell_metadata)
	_class_columns=Columns.columns(_classes)
	_source_columns=prepared.strings
	_engine_entry=null
	return true

func set_limit(configured: int) -> bool:
	if configured<1 or configured>1000:return false
	_limit=configured&255
	# The shipped setter only stores the byte. It never evicts an old hit.
	return true

func retire() -> void:
	# Retain the last scope serial fence for delayed publication.
	_spell_sha=""
	_spell_metadata={}
	_classes={}
	_metadata_columns={}
	_class_columns={}
	_source_columns={}
	_engine_entry=null

func metadata(scope: Array) -> Dictionary:
	return _spell_metadata if scope==_scope else {}

func public_view(scope: Array) -> Dictionary:
	var table := metadata(scope)
	if table.is_empty():return table
	var view := table.duplicate()
	view[BINDING]={"owner":weakref(self),"scope":scope.duplicate()}
	view[BINDING].make_read_only()
	view.make_read_only()
	return view

static func table_level(table: Dictionary,row: int,column: String,caster: bool,player: bool) -> Variant:
	if table.has(DETACHED):
		if not caster and player:return {"ready":true,"value":255}
		var field: Variant=_detached_cell(table,row,column)
		if field==null:return null
		var read:=Columns.integer({"orderedRows":[{"value":field.text}]},0,"value")
		return {"ready":read.ready,"value":int(read.value)&255 if read.get("ok",false) else 255}
	if not table.has(BINDING):return null
	var binding: Dictionary=table[BINDING]
	var owner: RefCounted=binding.owner.get_ref()
	if owner==null:return {"ready":false,"value":255}
	return owner.column_level(binding.scope,row,column,caster,player)

static func table_cell(table: Dictionary,row: int,column: String) -> Variant:
	if table.has(DETACHED):return _detached_cell(table,row,column,true)
	if not table.has(BINDING):return null
	var binding: Dictionary=table[BINDING]
	var owner: RefCounted=binding.owner.get_ref()
	if owner==null:return {"found":false,"text":""}
	var exact: Dictionary=owner.raw_cell(binding.scope,row,column,true)
	return exact if exact.get("found",false) else owner.raw_cell(binding.scope,row,column)

static func detach_for_draft(table: Dictionary,classes: Dictionary,class_id: int) -> Dictionary:
	if not table.has(BINDING):return table
	var binding: Dictionary=table[BINDING]
	var owner: RefCounted=binding.owner.get_ref()
	return owner._detach_for_draft(binding.scope,classes,class_id) if owner!=null else {}

func _detach_for_draft(scope: Array,classes: Dictionary,class_id: int) -> Dictionary:
	var current := metadata(scope)
	if current.is_empty():return {}
	var indices := Columns.columns(classes)
	var selected := Columns.cell(classes,class_id,"SpellTableColumn",indices)
	var detached := {}
	if selected.found:
		var field: String=selected.text
		if field not in Builtin and _limit==0 and _engine_entry==null:
			var caster:=Columns.integer(classes,class_id,"SpellCaster",indices)
			var player:=Columns.integer(classes,class_id,"PlayerClass",indices)
			if caster.ready and player.ready and (int(caster.value)!=0 or int(player.value)==0):return {}
		var key := field.to_lower()
		for name: String in _source_columns:
			if name.to_lower()==key:detached[name]=_source_columns[name]
	var view := current.duplicate()
	if not detached.is_empty():
		# Immutable packed cells are shared with this one draft. The worker
		# receives neither the catalog lease nor the mutable level cache.
		detached.make_read_only()
		view[DETACHED]=detached
	view.make_read_only()
	return view

static func _detached_cell(table: Dictionary,row: int,column: String,exact: bool=false) -> Variant:
	var fields: Dictionary=table[DETACHED]
	var selected := column
	if not exact or not fields.has(selected):
		selected=""
		for name: String in fields:
			if name.to_lower()==column.to_lower():
				selected=name
				break
	if selected.is_empty():return null
	var values: PackedStringArray=fields[selected]
	var found := row>=0 and row<values.size()
	return {"found":found,"text":values[row] if found else str(table.defaultValue)}

static func detached_class_cells(table: Dictionary,row: int,wanted: Dictionary) -> Dictionary:
	if not table.has(BINDING):return {}
	var binding: Dictionary=table[BINDING]
	var owner: RefCounted=binding.owner.get_ref()
	return owner._detached_class_cells(binding.scope,row,wanted) if owner!=null else {}

func _detached_class_cells(scope: Array,row: int,wanted: Dictionary) -> Dictionary:
	var columns := {}
	if scope!=_scope or _spell_sha.is_empty() or row<0 or row>=_spell_metadata.orderedRows.size():return columns
	for name: String in _source_columns:
		if wanted.has(name.to_lower()):columns[name]=_source_columns[name][row]
	return columns

func raw_cell(scope: Array,row: int,column: String,exact: bool=false) -> Dictionary:
	if scope!=_scope or _spell_sha.is_empty():return {}
	if exact and _source_columns.has(column):
		return _string_cell(_source_columns[column],row)
	if not exact:
		for label: String in _source_columns:
			if label.to_lower()==column.to_lower():return _string_cell(_source_columns[label],row)
	if not exact:return Columns.cell(_spell_metadata,row,column,_metadata_columns)
	var rows: Array = _spell_metadata.orderedRows
	var found: bool = row>=0 and row<rows.size() and rows[row].has(column)
	return {"found":found,"text":rows[row][column] if found else str(_spell_metadata.defaultValue)}

func split_values(scope: Array,row: int,column: String) -> PackedStringArray:
	var result := PackedStringArray()
	if scope!=_scope or _spell_sha.is_empty() or row<0 or row>=_spell_metadata.orderedRows.size():return result
	var key := column.to_lower()
	for label: String in _source_columns:
		if label.to_lower()==key:result.append(_source_columns[label][row])
	return result

func _string_cell(values: PackedStringArray,row: int) -> Dictionary:
	var found:=row>=0 and row<values.size()
	return {"found":found,"text":values[row] if found else str(_spell_metadata.defaultValue)}

func level(scope: Array,row: int,class_id: int) -> Dictionary:
	if scope!=_scope or _spell_sha.is_empty():
		return {"ready":false,"value":255,"reason":"Stale or retired spell catalog"}
	if class_id<0 or class_id>=255 or class_id>=_classes.get("orderedRows",[]).size():
		return {"ready":true,"value":255}
	var caster := Columns.integer(_classes,class_id,"SpellCaster",_class_columns)
	var player := Columns.integer(_classes,class_id,"PlayerClass",_class_columns)
	var column := Columns.cell(_classes,class_id,"SpellTableColumn",_class_columns)
	if not caster.ready or not player.ready:return {"ready":false,"value":255}
	if not column.found:return {"ready":true,"value":255}
	return column_level(scope,row,column.text,int(caster.value)!=0,int(player.value)!=0)

func column_level(scope: Array,row: int,column: String,caster: bool,player: bool) -> Dictionary:
	if scope!=_scope or _spell_sha.is_empty():return {"ready":false,"value":255}
	if not caster and player:return {"ready":true,"value":255}
	if column in Builtin:
		return _from_cell(Columns.integer(_spell_metadata,row,column,_metadata_columns))
	if _engine_entry==null:
		if _limit==0:
			# Empty-list zero deletes its newly returned C2DA in stock.
			# Leave the unrelated UI data intact and deny that unsafe lookup.
			cold_zero+=1
			return {"ready":false,"value":255,"reason":"Original cold zero-cap lifetime is unsafe"}
		loads+=1
		_engine_entry={}
	else:hits+=1
	var column_values: Dictionary = _engine_entry.get_or_add(column.to_lower(),{})
	# The one resident entry is the literal SPELLS lookup. Materialize
	# queried values only. The retained raw side owns authored TLK strings.
	if not column_values.has(row):
		var field := raw_cell(scope,row,column)
		if field.get("found",false):
			var table := {"orderedRows":[{"value":field.text}]}
			column_values[row]=_from_cell(Columns.integer(table,0,"value"))
		else:column_values[row]={"ready":true,"value":255}
	return column_values[row].duplicate()

func _from_cell(read: Dictionary) -> Dictionary:
	return {"ready":read.ready,"value":int(read.value)&255 if read.get("ok",false) else 255}

func snapshot() -> Dictionary:
	var cached_cells:=0
	if _engine_entry!=null:
		for column: Dictionary in _engine_entry.values():cached_cells+=column.size()
	return {"limit":_limit,"entries":int(_engine_entry!=null),"cells":cached_cells,
		"loads":loads,"hits":hits,"cold_zero":cold_zero,"split_columns":_source_columns.size(),"source_sha":_spell_sha}
