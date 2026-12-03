extends SceneTree
## Guards the recurring 0.5x shimmer bug: every world-space texture
## .import must generate mipmaps — new assets arrive with the Godot
## default `generate=false`, which silently reintroduces shimmer.
## UI sprites under Assets/UI/** are screen-space (NEAREST) and are
## intentionally exempt. See AGENTS.md "Texture filtering / 0.5×
## zoom shimmer".

const SCAN_ROOT := "res://Assets"
const UI_PREFIX := "res://Assets/UI/"

var _offenders := PackedStringArray()
var _checked := 0
var _done := false

func _initialize() -> void:
	_scan_dir(SCAN_ROOT)

func _process(_delta: float) -> bool:
	if _done:
		return true
	_done = true
	if _offenders.is_empty():
		print("MIPMAPS_SMOKE: OK (%d texture imports checked)" % _checked)
		quit()
	else:
		push_error("MIPMAPS_SMOKE: %d texture import(s) missing "
			+ "mipmaps/generate=true:" % _offenders.size())
		for path in _offenders:
			push_error("  " + path)
		push_error("Fix: set mipmaps/generate=true in each .import, "
			+ "delete the stale .ctex/.md5 under .godot/imported/, "
			+ "run --import, restart the game.")
		quit(1)
	return true

func _scan_dir(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for sub in dir.get_directories():
		_scan_dir(path.path_join(sub))
	for file in dir.get_files():
		if not file.ends_with(".import"):
			continue
		var full := path.path_join(file)
		var f := FileAccess.open(full, FileAccess.READ)
		if f == null:
			continue
		var text := f.get_as_text()
		f.close()
		if 'importer="texture"' not in text:
			continue
		_checked += 1
		if full.begins_with(UI_PREFIX):
			continue
		if "mipmaps/generate=true" not in text:
			_offenders.append(full)
