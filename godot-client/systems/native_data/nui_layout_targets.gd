extends RefCounted

const BindObservers = preload("res://systems/native_data/nui_bind_observers.gd")

# The shipped map has weak references and replaces the single entry per ID.
# Paths avoid retaining detached raw layout Dictionaries.
var _paths: Dictionary = {}

func reset(root: Dictionary) -> void:
	_paths.clear()
	_register(root,[],true)

func path(element: String) -> Variant:
	return _paths.get(element)

func resolve(root: Dictionary, selectors: Array) -> Dictionary:
	var current: Variant = root
	for selector in selectors:
		current = current[selector]
	return current

func replace_child(parent: Array, child: Dictionary) -> void:
	var path_to_child := parent + ["children",0]
	for element in _paths.keys():
		var previous: Array = _paths[element]
		if previous.slice(0,path_to_child.size()) == path_to_child:
			_paths.erase(element)
	_register(child,path_to_child,true)

func _register(source: Dictionary, selectors: Array, retained: bool) -> void:
	var kind: String = source.type
	var children: Array = source.get("children",[])
	for index in children.size():
		var child_retained := retained and (kind in ["row","col"] or kind == "group" and index == 0)
		_register(children[index],selectors+["children",index],child_retained)
	if kind == "group" and children.size() > 1:
		children.resize(1)
	elif kind not in ["row","col","group"]:
		children.clear()

	if kind == "list":
		var template: Array = source.get("row_template",[])
		template.resize(mini(template.size(),BindObservers.MAX_LIST_CELLS))
		for index in template.size():
			var selectors_to_cell := selectors + ["row_template",index]
			var cell: Variant = template[index]
			if cell is Array:
				_register(cell[0],selectors_to_cell+[0],retained)
			else:
				_register(cell,selectors_to_cell,retained)

	# The factory creates nested controls first and writes its own ID last.
	# A constructed child discarded by its parent still overwrites any
	# previous owner. Once it expires the ID resolves as missing.
	var id: Variant = source.get("id")
	if id is String and not id.is_empty():
		if retained: _paths[id] = selectors
		else: _paths.erase(id)
