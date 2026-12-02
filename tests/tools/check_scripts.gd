extends SceneTree
## Loads every GDScript under the project roots so parse and compile errors fail the test run. 
## GUT only compiles scripts that a test loads, so an unreferenced
## script with 3.6-only syntax can otherwise pass the suite on Godot 3.5.
##
## Usage, from the project root:
##   godot --path . -s tests/tools/check_scripts.gd

const ROOTS = ["res://godot_ap", "res://tests"]

## Directories that are not part of the compatibility surface.
const SKIP_DIRS = [
	# Third-party code (GUT)
	"res://addons",
	# Test artifacts
	"res://tests/results"
]


func _init():
	var failures = []
	var checked = 0
	for root in ROOTS:
		checked += _check_dir(root, failures)

	for path in failures:
		printerr("[check-scripts] PARSE FAIL: ", path)
	print("[check-scripts] checked %d scripts, failures: %d" % [checked, failures.size()])
	quit(0 if failures.empty() else 1)


## Returns the number of scripts loaded; appends unloadable paths to `failures`.
func _check_dir(path, failures):
	if path in SKIP_DIRS:
		return 0

	var dir = Directory.new()
	if dir.open(path) != OK:
		printerr("[check-scripts] cannot open directory: ", path)
		return 0

	var checked = 0
	dir.list_dir_begin(true, true)
	var name = dir.get_next()
	while name != "":
		var full = path.plus_file(name)
		if dir.current_is_dir():
			checked += _check_dir(full, failures)
		elif name.ends_with(".gd"):
			checked += 1
			# Godot 3.x returns a GDScript resource even when parsing failed, so
			# a null check alone misses errors such as calls to missing methods.
			var script = load(full)
			if script == null or not script.can_instance():
				failures.append(full)
		name = dir.get_next()
	dir.list_dir_end()
	return checked
