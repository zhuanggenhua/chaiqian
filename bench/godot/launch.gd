extends SceneTree

# Windows' isolated desktop runner takes --script. Open the same main scene
# as --path with no --script, retaining the benchmark's normal command line.
func _initialize() -> void:
	if change_scene_to_file(ProjectSettings.get_setting("application/run/main_scene")) != OK:
		quit(1)
