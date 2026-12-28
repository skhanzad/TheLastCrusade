extends RefCounted
## Save/load the whole CampaignState as JSON (user://saves/<name>.json). Every script variable of
## the core data classes is written; values keep their Godot types through JSON.from_native /
## JSON.to_native (Vector2, StringName, int keys, typed arrays, 64-bit ints).

const VERSION := 1


static func _obj(o: Object) -> Dictionary:
	var d := {}
	for prop in o.get_property_list():
		if int(prop.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE:
			d[prop.name] = o.get(prop.name)
	return d


static func _fill(o: Object, d: Dictionary) -> Object:
	for k in d:
		var cur = o.get(k)
		var v = d[k]
		if cur is Array and v is Array:
			(cur as Array).assign(v)
		elif cur is Dictionary and v is Dictionary:
			o.set(k, (v as Dictionary).duplicate(true))
		elif cur != null and typeof(cur) != typeof(v) and (typeof(cur) == TYPE_INT or typeof(cur) == TYPE_FLOAT):
			o.set(k, int(v) if typeof(cur) == TYPE_INT else float(v))
		else:
			o.set(k, v)
	return o


static func to_dict(st: CampaignState) -> Dictionary:
	var d := _obj(st)
	for k in ["factions", "settlements", "lords", "parties"]:
		var arr := []
		for o in st.get(k):
			arr.append(_obj(o))
		d[k] = arr
	d["__version"] = VERSION
	return d


static func from_dict(d: Dictionary) -> CampaignState:
	var st := CampaignState.new()
	var plain := d.duplicate()
	for k in ["factions", "settlements", "lords", "parties", "__version"]:
		plain.erase(k)
	_fill(st, plain)
	for e in d.get("factions", []):
		st.factions.append(_fill(CampFaction.new(), e))
	for e in d.get("settlements", []):
		st.settlements.append(_fill(Settlement.new(), e))
	for e in d.get("lords", []):
		st.lords.append(_fill(Lord.new(), e))
	for e in d.get("parties", []):
		st.parties.append(_fill(Party.new(), e))
	return st


static func save_state(st: CampaignState, path: String) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_warning("campaign save failed: %s (%d)" % [path, FileAccess.get_open_error()])
		return false
	f.store_string(JSON.stringify(JSON.from_native(to_dict(st))))
	f.close()
	return true


static func load_state(path: String) -> CampaignState:
	if not FileAccess.file_exists(path):
		return null
	var txt := FileAccess.get_file_as_string(path)
	var parsed = JSON.parse_string(txt)
	if parsed == null:
		push_warning("campaign load failed: %s is not JSON" % path)
		return null
	var d = JSON.to_native(parsed)
	if not d is Dictionary:
		return null
	return from_dict(d)
