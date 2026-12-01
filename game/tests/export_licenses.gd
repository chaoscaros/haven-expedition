extends SceneTree
func _initialize()->void:
	var destination=ProjectSettings.globalize_path("res://../build/LICENSES.txt")
	DirAccess.make_dir_recursive_absolute(destination.get_base_dir())
	var out=FileAccess.open(destination,FileAccess.WRITE)
	if out==null:
		push_error("Cannot write engine license notices")
		quit(1)
		return
	out.store_string(FileAccess.get_file_as_string("res://assets/ASSET_NOTICES.txt")+"\n\nGodot Engine license\n\n")
	out.store_string(Engine.get_license_text()+"\n\nThird-party notices from this exact engine build\n\n")
	for notice in Engine.get_copyright_info():
		out.store_string(JSON.stringify(notice,"\t")+"\n\n")
	var licenses=Engine.get_license_info()
	for key in licenses:
		out.store_string(str(key)+"\n"+str(licenses[key])+"\n\n")
	out.close()
	print("ENGINE_LICENSES_EXPORTED")
	quit(0)
