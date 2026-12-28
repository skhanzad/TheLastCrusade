extends RefCounted
## Campaign save slots in user://saves/. The simulation writes the save itself
## (CampaignSimApi.save / load_state); the UI keeps a small sidecar "<slot>.meta" (JSON) with
## what the load list shows: character, realm, culture, date, fiefs, men, real time saved.
## Static only.

const DIR := "user://saves/"
const AUTOSAVE := "user://saves/autosave.json"
const QUICKSAVE := "user://saves/quicksave.json"


static func ensure_dir() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)


## "My campaign!" -> user://saves/my_campaign.json
static func slot_path(name: String) -> String:
	var s := name.strip_edges().to_lower()
	var out := ""
	for ch in s:
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") or ch == "_" or ch == "-":
			out += ch
		elif ch == " " and not out.ends_with("_"):
			out += "_"
	if out == "":
		out = "campaign"
	return DIR + out + ".json"


static func meta_path(save_path: String) -> String:
	return save_path.get_basename() + ".meta"


static func write_meta(save_path: String, st: CampaignState, label := "") -> void:
	if st == null:
		return
	ensure_dir()
	var l := st.player()
	var f := st.faction(st.player_faction)
	var p := st.player_party()
	var m := {"label": label if label != "" else save_path.get_file().get_basename().replace("_", " ").capitalize(),
		"player": l.name if l else "", "faction": f.name if f else "", "faction_key": String(f.key) if f else "",
		"culture": String(f.culture) if f else "", "date": st.date_text(), "day": st.day,
		"fiefs": l.fiefs.size() if l else 0, "men": p.size() if p else 0, "renown": l.renown if l else 0.0,
		"saved_at": Time.get_datetime_string_from_system(false, true), "unix": Time.get_unix_time_from_system()}
	var fa := FileAccess.open(meta_path(save_path), FileAccess.WRITE)
	if fa:
		fa.store_string(JSON.stringify(m, "\t"))


static func read_meta(save_path: String) -> Dictionary:
	var mp := meta_path(save_path)
	if FileAccess.file_exists(mp):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(mp))
		if d is Dictionary:
			return d
	return {}


## Every save: [{path, name, modified (unix), meta}], newest first.
static func list() -> Array:
	var out := []
	var d := DirAccess.open(DIR)
	if d == null:
		return out
	for f in d.get_files():
		if not f.ends_with(".json"):
			continue
		var p := DIR + f
		var meta := read_meta(p)
		var label: String = meta.get("label", f.get_basename().replace("_", " ").capitalize())
		if p == AUTOSAVE:
			label = "Autosave"
		elif p == QUICKSAVE:
			label = "Quick save"
		out.append({"path": p, "name": label, "modified": FileAccess.get_modified_time(p), "meta": meta})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.modified) > int(b.modified))
	return out


static func has_any() -> bool:
	return not list().is_empty()


static func latest() -> String:
	var l := list()
	return String(l[0].path) if not l.is_empty() else ""


static func remove(save_path: String) -> void:
	DirAccess.remove_absolute(save_path)
	if FileAccess.file_exists(meta_path(save_path)):
		DirAccess.remove_absolute(meta_path(save_path))


static func when_text(unix: int) -> String:
	var now := int(Time.get_unix_time_from_system())
	var d := now - unix
	if d < 90:
		return "just now"
	if d < 3600:
		return "%d minutes ago" % (d / 60)
	if d < 86400:
		return "%d hours ago" % (d / 3600)
	var dt := Time.get_datetime_dict_from_unix_time(unix)
	return "%04d-%02d-%02d %02d:%02d" % [dt.year, dt.month, dt.day, dt.hour, dt.minute]
