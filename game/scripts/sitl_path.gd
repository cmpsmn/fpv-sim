class_name SitlPath
## Where the Betaflight SITL binary is.
##
## FPV_SITL wins. An exported game keeps it in sitl/ beside its executable; run from the
## source tree it is build/sitl/ (scripts/build_sitl.sh). On Windows it is
## betaflight_SITL.exe, a Cygwin build with cygwin1.dll beside it.


static func binary_name() -> String:
	return "betaflight_SITL.exe" if OS.get_name() == "Windows" else "betaflight_SITL"


static func find() -> String:
	var env := OS.get_environment("FPV_SITL")
	if not env.is_empty():
		return env
	if OS.has_feature("template"):
		return OS.get_executable_path().get_base_dir().path_join("sitl").path_join(binary_name())
	return ProjectSettings.globalize_path("res://").path_join("../build/sitl").path_join(binary_name()).simplify_path()
