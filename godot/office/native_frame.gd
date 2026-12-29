extends RefCounted
## ClassDB is queried dynamically so an unimported checkout can run tests too.
static func create():
	# Explicit script control for paired main-scene measurements only.
	var args := OS.get_cmdline_user_args()
	if "--office-film" in args and "--script-control" in args: return null
	if OS.get_name()!="Windows" or OS.has_feature("double") or not OS.has_feature("x86_64"): return null
	if not ClassDB.class_exists("OfficeKernel"):
		GDExtensionManager.load_extension("res://native/office.gdextension")
	if not ClassDB.class_exists("OfficeKernel"):
		push_error("Missing OfficeKernel. Build with native/build.ps1")
		return null
	return ClassDB.instantiate("OfficeKernel")
