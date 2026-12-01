extends SceneTree
## Isolated rendering fixture: production World + Vehicle, no main, no input, no saves.
const WorldScript = preload("res://scripts/world.gd")
const VehicleScript = preload("res://scripts/vehicle_visual.gd")
var scene: Node3D
var world
var vehicle
var camera: Camera3D
var output_dir := ""
var snapshots: Array[Dictionary] = []
var frame_ms: Array[float] = []

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--output-dir="):output_dir=argument.trim_prefix("--output-dir=")
	if output_dir.is_empty() or not output_dir.is_absolute_path():
		printerr("VISUAL_REVIEW_REQUIRES_ISOLATED_OUTPUT")
		quit(2)
		return
	if DisplayServer.get_name()=="headless":
		printerr("VISUAL_REVIEW_REQUIRES_REAL_RENDERER")
		quit(3)
		return
	root.gui_disable_input=true
	root.disable_3d=false
	root.size=Vector2i(1280,720)
	root.content_scale_size=Vector2i(1280,720)
	Engine.max_fps=0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	scene=Node3D.new()
	root.add_child(scene)
	world=WorldScript.new()
	scene.add_child(world)
	world.build_world()
	vehicle=VehicleScript.new()
	scene.add_child(vehicle)
	vehicle.position=Vector3(5,world.ground_height(5,7),7)
	vehicle.setup()
	camera=Camera3D.new()
	scene.add_child(camera)
	camera.current=true
	camera.fov=66
	camera.far=2300
	await take_shot("home",Vector3(16,6,19),Vector3(-7,1.65,-5),false)
	await take_shot("foot",Vector3(-14,1.7,2),Vector3(0,2.5,-28),false)
	await take_shot("vehicle",Vector3(14,5,17),Vector3(5,1.5,7),true)
	await take_shot("warehouse",world.locations.A+Vector3(31,14,34),world.locations.A+Vector3(0,3,0),false)
	await take_shot("road",Vector3(-92,13,-220),Vector3(-200,16,-355),false)
	camera.fov=48
	await take_shot("vehicle_close",Vector3(9.4,2.7,2.2),Vector3(5,1.35,7),true)
	var report={
		"renderer":RenderingServer.get_current_rendering_method(),
		"video_adapter":RenderingServer.get_video_adapter_name(),
		"display_server":DisplayServer.get_name(),
		"resolution":[1280,720],"screenshots":snapshots,
		"scope":"Production World + Vehicle only, fixed camera shots on a private non-input Windows desktop. No main, user input, save load, or player save writes.",
		"performance_scope":"Short per-view frame samples include private-desktop scheduling; not gameplay or target-device acceptance."
	}
	var file=FileAccess.open(output_dir.path_join("render-review.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	print("VISUAL_REVIEW_COMPLETE "+str(snapshots.size())+" screenshots")
	quit(0)

func take_shot(label:String,position_value:Vector3,target:Vector3,expanded:bool) -> void:
	camera.position=position_value
	camera.look_at(target)
	vehicle.update_visual(0.0,0.0,0.0,1.0 if expanded else 0.0,{"G1":true,"G2":true,"G3":true})
	for n in 30:await process_frame
	frame_ms.clear()
	var last=Time.get_ticks_usec()
	for n in 45:
		await process_frame
		var now=Time.get_ticks_usec()
		frame_ms.append((now-last)/1000.0)
		last=now
	await RenderingServer.frame_post_draw
	var texture=root.get_texture()
	if texture==null:
		printerr("VISUAL_REVIEW_NO_TEXTURE")
		quit(4)
		return
	var bitmap=texture.get_image()
	if bitmap==null or bitmap.is_empty():
		printerr("VISUAL_REVIEW_EMPTY_IMAGE")
		quit(5)
		return
	var path=output_dir.path_join(label+".png")
	var error=bitmap.save_png(path)
	if error!=OK:
		printerr("VISUAL_REVIEW_WRITE_FAILED "+str(error))
		quit(6)
		return
	frame_ms.sort()
	snapshots.append({
		"label":label,"path":path,"width":bitmap.get_width(),"height":bitmap.get_height(),
		"camera_position":[position_value.x,position_value.y,position_value.z],"camera_target":[target.x,target.y,target.z],
		"camera_fov":camera.fov,
		"frame_samples":frame_ms.size(),"p50_ms":frame_ms[int(frame_ms.size()*0.5)],
		"p95_ms":frame_ms[int(frame_ms.size()*0.95)],
		"draw_calls":Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"triangles":Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
	})
