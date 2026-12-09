extends Node3D

const Simulation = preload("res://scripts/simulation.gd")
const World = preload("res://scripts/world.gd")
const VehicleVisual = preload("res://scripts/vehicle_visual.gd")
const CaravanVisual = preload("res://scripts/caravan_visual.gd")
const CaravanModel = preload("res://scripts/caravan_model.gd")
const CaravanView = preload("res://scripts/caravan_view.gd")
const PlayerVisual = preload("res://scripts/player_visual.gd")
const HUD = preload("res://scripts/hud.gd")
const ExpeditionSites = preload("res://scripts/expedition_sites.gd")
const OpeningSites = preload("res://scripts/opening_sites.gd")
const OpeningFlow = preload("res://scripts/opening_flow.gd")
const WeatherModel = preload("res://scripts/weather_model.gd")
const WeatherVisual = preload("res://scripts/weather_visual.gd")
const RoutePlanner = preload("res://scripts/route_planner.gd")
const FacilityVisual = preload("res://scripts/facility_visual.gd")
const TitleScene = preload("res://scripts/title_scene.gd")
const NAMES = {"S":"废金属","M":"机械件","E":"电气件","P":"建材包","F":"桶装燃料","floor":"地板","wall":"墙","door":"门框","roof":"屋顶","post":"立柱","remove":"拆除","workshop":"精密工坊","fuel_rack":"备用燃料架","service_bench":"车辆养护台"}
const FACILITY_KINDS = ["fuel_rack","service_bench"]
const SYSTEM_NAMES = {"power":"动力","mobility":"行走","electrical":"电气"}
# Actual GLB wheel contacts: 1.88 m track and 2.70 m wheelbase.
const VEHICLE_CONTACTS = [Vector3(-0.94,0,-1.40),Vector3(0.94,0,-1.40),Vector3(-0.94,0,1.30),Vector3(0.94,0,1.30)]
var vehicle_support_valid=false
var facility_nodes:Dictionary={}
var sim
var world
var hud
var player: CharacterBody3D
var truck: CharacterBody3D
var car_visual
var caravan_visual
var caravan_selection:Dictionary={"id":0,"floor":0,"slot":-1}
var caravan_notice_cooldown:=0.0
var load_scene_blocked:=false
var player_visual
var player_material_warmup_ms:=0
var camera: Camera3D
var structure_root: Node3D
var loot_root: Node3D
var ghost: MeshInstance3D
var interact_points: Dictionary = {}
var loot_visuals: Dictionary = {}
var expedition_sites
var opening_sites
var opening_flow
var salvage_points: Dictionary = {}
var navigation_target = ""
var salvage_target = ""
var last_receipt: Dictionary = {}
var weather_visual
var route_planner
var title_scene
var title_settle_frames:=0
var weather_notice=""
var labels_3d: Array[Label3D] = []
var driving=false
var started=false
var deployed=false
var deployment=0.0
var speed=0.0
var steer=0.0
var yaw=-0.08
var pitch=-0.06
var car_orbit=0.0
var car_pitch=-0.24
var build_mode=false
var build_kind="floor"
var build_rotation=0
var build_target=Vector3(25,0,0)
var build_zoom=38.0
var build_cell=Vector2i.ZERO
var build_valid=false
var pending_facility=false
var busy: Dictionary = {}
var nearest=""
var heartbeat=0.0
var save_timer=0.0
var ready_world=false
var last_at_base=true
var last_cold_warning=false
var bump_cooldown=0.0
var frame_times:Array[float]=[]
var telemetry_time=0.0
var save_path=""
var verification=false
var performance_mode=false
var mat_cache:Dictionary={}
var waypoint:Label3D
var cache_label:Label3D
var compact_deployment=false
var load_generation:=0
var winch_gate:Node3D
var winch_home=Vector3.ZERO
var winch_rope:MeshInstance3D
var mouse_sensitivity=1.0
var atmosphere:Environment
var daylight:DirectionalLight3D
var sky_weather=0.0
var fallback_keys:Dictionary={}
# Normal play uses unbounded relative mouse input. Only the explicit preview
# launcher (or F8 emergency release) opts into the edge-limited free cursor.
var remote_look=false
var look_sample_valid=false
var last_look_position=Vector2.ZERO
var window_focused=true
var ignore_capture_motion=false
var remote_preview=false
var preview_deadline_msec=0

func _ready()->void:
	get_tree().auto_accept_quit=false
	verification=OS.get_cmdline_user_args().has("--verify")
	performance_mode=OS.get_cmdline_user_args().has("--performance")
	Engine.max_fps=60
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	if OS.get_cmdline_user_args().has("--uncapped"):
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps=0
	save_path=ProjectSettings.globalize_path("res://../saves/slot1.json") if OS.has_feature("editor") else OS.get_executable_path().get_base_dir().path_join("../saves/slot1.json").simplify_path()
	_configure_remote_preview(OS.get_cmdline_user_args())
	sim=Simulation.new()
	hud=HUD.new()
	add_child(hud)
	hud.setup()
	hud.action.connect(_on_action)
	hud.show_panel("loading","归途 · 生存与远征","正在准备丘陵、养护站与工程车……",[])
	await get_tree().process_frame
	world=World.new()
	add_child(world)
	world.build_world()
	for child in world.get_children():
		if child is WorldEnvironment:atmosphere=child.environment
		if child is DirectionalLight3D:daylight=child
	_make_actors()
	caravan_visual=CaravanVisual.new()
	add_child(caravan_visual)
	caravan_visual.setup(world,truck,player)
	_sync_caravan(true)
	weather_visual=WeatherVisual.new()
	weather_visual.shelter_test=Callable(self,"_sheltered_at")
	add_child(weather_visual)
	weather_visual.setup(world,camera)
	route_planner=RoutePlanner.new()
	route_planner.configure(world._roads,world.locations)
	_make_interactions()
	opening_sites=OpeningSites.new()
	add_child(opening_sites)
	opening_sites.setup(world)
	opening_flow=OpeningFlow.new()
	opening_flow.setup(self)
	for key in opening_sites.points:
		interact_points["opening:"+key]=opening_sites.points[key].position
		world.locations["opening_"+key]=opening_sites.points[key].position
	truck.global_transform=opening_sites.truck_transform()
	_sync_opening()
	structure_root=Node3D.new()
	add_child(structure_root)
	ghost=MeshInstance3D.new()
	add_child(ghost)
	ghost.visible=false
	ghost.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	waypoint=Label3D.new()
	waypoint.font_size=42
	waypoint.pixel_size=0.045
	waypoint.billboard=BaseMaterial3D.BILLBOARD_ENABLED
	waypoint.no_depth_test=false
	waypoint.modulate=Color("#e4bf83")
	waypoint.outline_size=10
	add_child(waypoint)
	camera.position=Vector3(24,16,31)
	camera.look_at(Vector3(-8,1,-10))
	await _settle_title_vehicle()
	await _warm_player_materials()
	title_scene=TitleScene.new()
	add_child(title_scene)
	title_scene.configure(world,camera,truck)
	ready_world=true
	_show_title()
	print("HAVEN_TITLE_READY")
	if remote_preview and OS.get_cmdline_user_args().has("--startup-smoke"):
		await _run_startup_smoke()
	elif verification:
		await _run_verification()
	elif performance_mode:
		await _run_performance()

func _settle_title_vehicle()->void:
	# The menu freezes gameplay physics. Resolve only this newly created truck's
	# initial support before the close title camera; never tick simulation or saves.
	var stable:=0
	truck.velocity=Vector3.ZERO
	for frame in range(120):
		await get_tree().physics_frame
		truck.velocity.y-=18.0*get_physics_process_delta_time()
		truck.move_and_slide()
		title_settle_frames=frame+1
		stable=stable+1 if truck.is_on_floor() else 0
		if stable>=2:break
	truck.velocity=Vector3.ZERO
	truck.reset_physics_interpolation()
	_update_vehicle_grounding(0.0,true)

func _warm_player_materials()->void:
	if DisplayServer.get_name()=="headless":return
	# Compile the authored clothing under the existing workshop light before
	# play. Its first live light variant otherwise stalls the first deployment.
	# The loading screen covers this short render-only warmup; no actor physics,
	# simulation time, input capture or save state is advanced here.
	var cover:=ColorRect.new()
	cover.color=Color("111820")
	cover.mouse_filter=Control.MOUSE_FILTER_IGNORE
	hud.root.add_child(cover)
	hud.root.move_child(cover,0)
	cover.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var old_camera:Transform3D=camera.global_transform
	var pose:Transform3D=car_visual.global_transform
	pose.origin=car_visual.to_global(Vector3(3.1,0,.7))
	player_visual.visible=true
	player_visual.update_actor(0.0,pose,car_visual.global_transform,false,Vector3.ZERO,0.0,false,true)
	camera.global_position=car_visual.to_global(Vector3(4.8,1.5,-2.3))
	camera.look_at(pose.origin+Vector3(0,.95,0))
	var started_at:=Time.get_ticks_msec()
	for light_state in [0.0,1.0]:
		car_visual.update_visual(0.0,0.0,0.0,light_state,sim.state.upgrades)
		for frame in 3:
			await get_tree().process_frame
			await RenderingServer.frame_post_draw
	player_material_warmup_ms=Time.get_ticks_msec()-started_at
	car_visual.update_visual(0.0,0.0,0.0,0.0,sim.state.upgrades)
	player_visual.visible=false
	camera.global_transform=old_camera
	cover.queue_free()

func _run_startup_smoke()->void:
	# Opt-in exported-entry acceptance only. Normal gameplay/input paths are intact.
	var args:=OS.get_cmdline_user_args()
	if not remote_preview or not args.has("--startup-smoke"):return
	var output_dir:=""
	for arg in args:
		if arg.begins_with("--output-dir="):output_dir=arg.trim_prefix("--output-dir=")
	if output_dir.is_empty() or not output_dir.is_absolute_path() or DisplayServer.get_name()=="headless":
		push_error("Startup smoke requires native rendering and an absolute output directory")
		get_tree().quit(2)
		return
	if DirAccess.make_dir_recursive_absolute(output_dir)!=OK:
		get_tree().quit(3)
		return
	set_process_input(false)
	set_process_unhandled_input(false)
	set_process_unhandled_key_input(false)
	get_viewport().gui_disable_input=true
	var frame_start:=Engine.get_frames_drawn()
	for frame in range(20):await RenderingServer.frame_post_draw
	var controls:Array[Dictionary]=[]
	var start_visible:=false
	var quit_visible:=false
	var settings_visible:=false
	var help_visible:=false
	var keyboard_controls:=true
	var screen:=get_viewport().get_visible_rect()
	var title_view=hud.title_view
	for id:String in title_view.buttons:
		var button:Button=title_view.buttons[id]
		var rect:=button.get_global_rect()
		var visible:=button.is_visible_in_tree() and rect.size.x>0 and rect.size.y>0 and screen.encloses(rect)
		controls.append({"id":id,"text":button.text,"visible":visible,"disabled":button.disabled,"keyboard_focusable":button.focus_mode!=Control.FOCUS_NONE,"focused":button.has_focus(),"rect":[rect.position.x,rect.position.y,rect.size.x,rect.size.y]})
		if not button.disabled and button.focus_mode==Control.FOCUS_NONE:keyboard_controls=false
		if id=="new":start_visible=visible and not button.disabled
		if id=="quit":quit_visible=visible and not button.disabled
		if id=="settings":settings_visible=visible and not button.disabled
		if id=="help":help_visible=visible and not button.disabled
	var screenshot_path:=output_dir.path_join("exported-title.png")
	var window:=get_window()
	var window_size:=window.size
	var content_size:=window.content_scale_size
	var expected_image_size:=window_size
	# The texture excludes letterbox bars if the window differs from the
	# product's 1440x810 content aspect; verify the actual fitted image size.
	if window.content_scale_aspect==Window.CONTENT_SCALE_ASPECT_KEEP and content_size.x>0 and content_size.y>0:
		var fit:=minf(float(window_size.x)/float(content_size.x),float(window_size.y)/float(content_size.y))
		expected_image_size=Vector2i(roundi(content_size.x*fit),roundi(content_size.y*fit))
	var image:=get_viewport().get_texture().get_image()
	var image_size:=Vector2i.ZERO
	var image_saved:=false
	if image!=null and not image.is_empty():
		image_size=image.get_size()
		image_saved=image.save_png(screenshot_path)==OK
	var exported_route:Node=world.get_node_or_null("HavenRouteArt")
	var checks:={
		"ready_world":ready_world,
		"route_art_loaded":is_instance_valid(exported_route) and exported_route.get("_applied")==true and exported_route.get("_anchors").size()==4,
		"player_visual_loaded":is_instance_valid(player_visual) and player_visual.get("_loaded")==true,
		"default_main_scene":get_tree().current_scene==self and scene_file_path=="res://main.tscn",
		"native_gl_renderer":DisplayServer.get_name()!="headless" and RenderingServer.get_current_rendering_method()=="gl_compatibility",
		"title_panel":hud.modal_kind=="title" and hud.modal.is_visible_in_tree(),
		"title_text":title_view.title_label.is_visible_in_tree() and title_view.title_label.text=="归途",
		"title_view_visible":title_view.is_visible_in_tree(),"title_scene_active":is_instance_valid(title_scene) and title_scene.active,
		"title_vehicle_grounded":truck.is_on_floor() and vehicle_support_valid,
		"menu_controls":title_view.buttons.size()==5 and settings_visible and help_visible,
		"keyboard_controls":keyboard_controls,
		"continue_disabled_without_save":save_path.is_empty() and title_view.buttons.has("continue") and title_view.buttons["continue"].disabled and title_view.continue_reason.is_visible_in_tree() and not title_view.continue_reason.text.is_empty(),
		"start_button":start_visible,"quit_button":quit_visible,
		"save_path_empty":save_path.is_empty(),"not_started":not started,
		"frames_rendered":Engine.get_frames_drawn()-frame_start>=19,
		"screenshot_written":image_saved and expected_image_size.x>0 and expected_image_size.y>0 and absi(image_size.x-expected_image_size.x)<=1 and absi(image_size.y-expected_image_size.y)<=1,
		"remote_preview":remote_preview,"visible_cursor":Input.mouse_mode==Input.MOUSE_MODE_VISIBLE,
		"no_source_override":not OS.get_cmdline_args().has("--path") and not OS.get_cmdline_args().has("--script"),
		"exported_executable":OS.get_executable_path().get_file().to_lower()=="havenexpedition.exe"}
	var failures:Array[String]=[]
	for key:String in checks:
		if not checks[key]:failures.append(key)
	var report:={"completed":failures.is_empty(),"checks":checks,"failures":failures,"build_version":ProjectSettings.get_setting("application/config/version"),"player_material_warmup_ms":player_material_warmup_ms,
		"ready_world":ready_world,"modal_kind":hud.modal_kind,"title":title_view.title_label.text,"subtitle":title_view.subtitle_label.text,"controls":controls,
		"title_scene":title_scene.debug_snapshot() if is_instance_valid(title_scene) else {},
		"title_settle_frames":title_settle_frames,
		"scene":scene_file_path,"process_id":OS.get_process_id(),"executable_path":OS.get_executable_path(),
		"renderer":RenderingServer.get_current_rendering_method(),"adapter":RenderingServer.get_video_adapter_name(),
		"display_server":DisplayServer.get_name(),"save_path":save_path,"save_path_empty":save_path.is_empty(),
		"input_processing_disabled":not is_processing_input() and not is_processing_unhandled_input() and get_viewport().gui_disable_input,
		"rendered_frame_signals":20,"drawn_frame_delta":Engine.get_frames_drawn()-frame_start,
		"image_path":screenshot_path,"image_size":[image_size.x,image_size.y],
		"window_size":[window_size.x,window_size.y],"content_scale_size":[content_size.x,content_size.y],
		"content_scale_aspect":window.content_scale_aspect,"expected_image_size":[expected_image_size.x,expected_image_size.y],
		"png_written":image_saved,"uptime_ms":Time.get_ticks_msec()}
	var file:=FileAccess.open(output_dir.path_join("exported-title-review.json"),FileAccess.WRITE)
	if file==null:
		get_tree().quit(4)
		return
	file.store_string(JSON.stringify(report,"\t"));file.flush();file.close()
	print("HAVEN_EXPORTED_TITLE_SMOKE ",JSON.stringify({"completed":failures.is_empty(),"failures":failures}))
	get_tree().quit(0 if failures.is_empty() else 5)

func _configure_remote_preview(args:PackedStringArray)->void:
	remote_preview=args.has("--remote-preview")
	if not remote_preview:return
	remote_look=true
	save_path="" # A preview without an isolated directory must never use the real save.
	var seconds=90
	for arg in args:
		if arg.begins_with("--preview-seconds="):
			seconds=clampi(arg.trim_prefix("--preview-seconds=").to_int(),1,90)
		elif arg.begins_with("--preview-save-dir="):
			var directory=arg.trim_prefix("--preview-save-dir=")
			var normalized=directory.replace("\\","/").simplify_path().trim_suffix("/")
			# The launcher relocates the executable too, so its default save may already
			# be this same safe copy. Accept only the launcher's isolated folder layout.
			if directory.is_absolute_path() and normalized.get_file().to_lower()=="saves" and normalized.get_base_dir().get_base_dir().to_lower().ends_with("/saves/remote-preview"):
				save_path=normalized.path_join("slot1.json")
	preview_deadline_msec=Time.get_ticks_msec()+seconds*1000
	Input.mouse_mode=Input.MOUSE_MODE_VISIBLE
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)

func _make_actors()->void:
	player=CharacterBody3D.new()
	player.name="Explorer"
	player.floor_snap_length=0.4
	player.floor_max_angle=deg_to_rad(48)
	add_child(player)
	var pc=CollisionShape3D.new()
	var cap=CapsuleShape3D.new()
	cap.radius=0.33
	cap.height=1.8
	pc.shape=cap
	pc.position.y=0.9
	player.add_child(pc)
	player.position=Vector3(-3,0.25,18)
	truck=CharacterBody3D.new()
	truck.name="ExpeditionTruck"
	truck.floor_snap_length=0.8
	truck.floor_max_angle=deg_to_rad(50)
	add_child(truck)
	var tc=CollisionShape3D.new()
	var shape=BoxShape3D.new()
	shape.size=Vector3(1.95,1.65,4.0)
	tc.shape=shape
	tc.position.y=0.825
	truck.add_child(tc)
	truck.position=Vector3(5,0.25,7)
	car_visual=VehicleVisual.new()
	truck.add_child(car_visual)
	car_visual.setup()
	player_visual=PlayerVisual.new()
	add_child(player_visual)
	player_visual.physics_interpolation_mode=Node.PHYSICS_INTERPOLATION_MODE_OFF
	player_visual.setup()
	player_visual.visible=false
	camera=Camera3D.new()
	camera.name="View"
	camera.current=true
	camera.fov=74
	camera.near=0.09
	camera.far=2200
	camera.physics_interpolation_mode=Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(camera)
	player.reset_physics_interpolation()
	truck.reset_physics_interpolation()

func _make_interactions()->void:
	loot_root=Node3D.new()
	add_child(loot_root)
	interact_points={"base":Vector3(-4,0,-4),"rest":Vector3(-11,0,-7),"recovery":world.locations.recovery+Vector3(0,0,3)}
	expedition_sites=ExpeditionSites.new()
	add_child(expedition_sites)
	expedition_sites.setup(world)
	salvage_points=expedition_sites.get_points()
	for id in salvage_points:
		interact_points[id]=salvage_points[id].position
	for site in ["A","B","C"]:
		var point:Vector3=world.locations[site]+Vector3(0,0,8)
		point.y=world.ground_height(point.x,point.z)
		interact_points[site]=point
		var title={"A":"A  仓库装卸区 · 物资在库内","B":"B  维修站装卸区 · 设备在车间","C":"C  工业场装卸区 · 机床在厂房"}[site]
		_make_label(title,point+Vector3(0,3.0,0),20)
	# Home and the near-base recovery site have physical signs. Close-range
	# identification belongs to the interaction HUD, not large floating titles.
	if world.locations.has("winch"):
		winch_home=world.locations.winch
		interact_points["winch"]=winch_home+Vector3(0,0,2.6)
		winch_gate=Node3D.new()
		add_child(winch_gate)
		winch_gate.position=winch_home
		var gate_angle=world.get("winch_gate_rotation")
		if gate_angle!=null:winch_gate.rotation.y=float(gate_angle)
		_make_box(winch_gate,Vector3(4.0,0.3,0.55),Vector3(0,0.55,0),Color("#6d6251"),true)
		_make_box(winch_gate,Vector3(4.0,0.18,0.3),Vector3(0,1.4,0),Color("#675543"),true)
		for x in [-1.6,-0.55,0.55,1.6]:
			_make_box(winch_gate,Vector3(0.15,1.5,0.4),Vector3(x,0.8,0),Color("#71695a"),true)
		_make_label("捷径钢架 · 绞盘可拖开",winch_home+Vector3(0,2.4,0),24)
		winch_rope=MeshInstance3D.new()
		var cable=CylinderMesh.new()
		cable.top_radius=0.018
		cable.bottom_radius=0.018
		cable.radial_segments=6
		winch_rope.mesh=cable
		winch_rope.material_override=_material(Color("#303337"))
		winch_rope.visible=false
		add_child(winch_rope)

func _make_label(text:String,position_value:Vector3,distance:float)->Label3D:
	var l=Label3D.new()
	l.text=text
	l.font_size=34
	l.pixel_size=0.0075
	l.billboard=BaseMaterial3D.BILLBOARD_ENABLED
	l.modulate=Color("#e4cb9c")
	l.outline_size=4
	l.position=position_value
	l.visibility_range_end=distance
	add_child(l)
	labels_3d.append(l)
	return l

func _material(color:Color)->StandardMaterial3D:
	var key=color.to_html()
	if not mat_cache.has(key):
		var m=StandardMaterial3D.new()
		m.albedo_color=color
		m.roughness=0.82
		mat_cache[key]=m
	return mat_cache[key]

func _make_box(parent:Node3D,dimensions:Vector3,pos:Vector3,color:Color,collision:bool=false)->MeshInstance3D:
	var mesh=MeshInstance3D.new()
	var shape=BoxMesh.new()
	shape.size=dimensions
	mesh.mesh=shape
	mesh.material_override=_material(color)
	mesh.position=pos
	parent.add_child(mesh)
	if collision:
		var body=StaticBody3D.new()
		parent.add_child(body)
		body.position=pos
		var cs=CollisionShape3D.new()
		var bx=BoxShape3D.new()
		bx.size=dimensions
		cs.shape=bx
		body.add_child(cs)
	return mesh

func _make_cylinder(parent:Node3D,radius:float,height:float,pos:Vector3,color:Color,angles:Vector3=Vector3.ZERO)->void:
	var mi=MeshInstance3D.new()
	var mesh=CylinderMesh.new()
	mesh.top_radius=radius
	mesh.bottom_radius=radius
	mesh.height=height
	mesh.radial_segments=16
	mi.mesh=mesh
	mi.material_override=_material(color)
	mi.position=pos
	mi.rotation=angles
	parent.add_child(mi)

func _make_machine(parent:Node3D,pos:Vector3)->void:
	_make_box(parent,Vector3(1.5,0.2,0.85),pos+Vector3(0,0.1,0),Color("#475755"))
	_make_box(parent,Vector3(1.15,0.7,0.6),pos+Vector3(0,0.55,0),Color("#486b63"))
	_make_box(parent,Vector3(1.6,0.15,0.65),pos+Vector3(0,0.97,0),Color("#89928d"))
	_make_box(parent,Vector3(0.45,0.6,0.7),pos+Vector3(-0.53,1.22,0),Color("#38594e"))
	_make_cylinder(parent,0.19,0.8,pos+Vector3(0,1.2,0),Color("#c0c6bf"),Vector3(0,0,PI/2))
	_make_cylinder(parent,0.13,0.1,pos+Vector3(0.35,0.6,0.4),Color("#292f30"),Vector3(PI/2,0,0))

func _physics_process(delta:float)->void:
	if not ready_world:
		return
	# Menus and construction pause the vehicle mechanisms as well as survival.
	if not started or hud.modal.visible or build_mode:
		car_visual.update_visual(0.0,0.0,steer,deployment,sim.state.upgrades)
		if started and hud.modal.visible:
			truck.velocity=Vector3.ZERO
			player.velocity=Vector3.ZERO
		elif started and build_mode:
			_move_build_camera(delta)
		return
	var deployment_target=1.0 if deployed else 0.0
	caravan_notice_cooldown=maxf(0.0,caravan_notice_cooldown-delta)
	if deployed and started:
		var ray_start=truck.position+Vector3(0,1.5,0)+truck.transform.basis.z*0.6
		var ray_end=ray_start+truck.transform.basis.x*1.95
		var query=PhysicsRayQueryParameters3D.create(ray_start,ray_end)
		query.exclude=[truck.get_rid(),player.get_rid()]
		var hit=get_world_3d().direct_space_state.intersect_ray(query)
		var blocked=not hit.is_empty()
		if blocked:deployment_target=clampf((ray_start.distance_to(hit.position)-1.0)/0.9,0.1,1.0)
		if blocked and not compact_deployment:hud.toast("侧面空间不足，使用紧凑作业姿态；仍可随时收起。")
		compact_deployment=blocked
	deployment=move_toward(deployment,deployment_target,delta/1.5)
	car_visual.update_visual(delta,speed,steer,deployment,sim.state.upgrades)
	bump_cooldown=maxf(0,bump_cooldown-delta)
	_keyboard_look(delta)
	if driving:
		_drive(delta)
	else:
		_walk(delta)
		if sim.vehicle_owned():
			truck.velocity.x=move_toward(truck.velocity.x,0,delta*8)
			truck.velocity.z=move_toward(truck.velocity.z,0,delta*8)
			truck.velocity.y-=18*delta
			truck.move_and_slide()
		speed=move_toward(speed,0,delta*8)
	if not caravan_visual.step(delta,speed):
		speed=0.0
		truck.velocity=Vector3.ZERO
		if caravan_notice_cooldown<=0.0:
			hud.toast("车厢前方有障碍，已停稳。请调整方向或倒车。")
			caravan_notice_cooldown=3.0
	_update_vehicle_grounding(delta)
	var at_base=_at_base()
	var severe=_severe_weather()
	var heated=_vehicle_heating()
	var powered_work=not busy.is_empty() and busy.get("kind","") in ["load","winch","salvage_plan"]
	if powered_work and busy.get("site","")=="C" and busy.get("resource","")=="unique" and not sim.state.upgrades.G2:powered_work=false
	var conditions=_weather_conditions()
	var context={"at_base":at_base,"driving":driving and absf(speed)>0.15,"speed_ratio":clampf(absf(speed)/14,0,1),"heated":heated,"working":powered_work,"severe":severe,"cold_rate":conditions.cold_rate,"shelter_factor":0.65 if _sheltered_at(_position()+Vector3(0,1.2,0)) else 0.0}
	sim.tick(delta,context)
	if sim.vehicle_owned() and at_base and Vector2(truck.position.x,truck.position.z).length()<65.0:
		if not sim.state.progression.homecoming:
			_result(sim.opening_action("homecoming"))
			_sync_opening()
		if sim.state.progression.trailer_recovered and not sim.state.progression.trailer_home:
			var all_home=true
			for pose:Dictionary in caravan_visual.snapshot_poses():
				if Vector2(pose.position[0],pose.position[2]).length()>65.0:all_home=false
			if all_home:_result(sim.opening_action("trailer_home"))
	if at_base and not last_at_base:
		hud.toast("回到养护站。工作台可以卸货、升级和扩建。")
		if sim.state.get("recovery_pending",false):
			_result(sim.recovery_run())
	last_at_base=at_base
	if sim.state.stats.health<=0:
		_emergency_return()
		hud.toast("你已撤回住所。货物留在原区域的回收标记处。")
	if not busy.is_empty():
		_update_work(delta)
	save_timer+=delta
	if save_timer>35 and busy.is_empty():
		save_timer=0
		_save(false)

func _walk(delta:float)->void:
	var axis=Vector2(float(_key_down(KEY_D))-float(_key_down(KEY_A)),float(_key_down(KEY_S))-float(_key_down(KEY_W)))
	axis=axis.normalized()
	var dir=Basis(Vector3.UP,yaw)*Vector3(axis.x,0,axis.y)
	var target_speed=7.2 if _key_down(KEY_SHIFT) and sim.state.stats.energy>5 else 4.6
	player.velocity.x=move_toward(player.velocity.x,dir.x*target_speed,delta*22)
	player.velocity.z=move_toward(player.velocity.z,dir.z*target_speed,delta*22)
	if player.is_on_floor():
		player.velocity.y=-0.5
		if _key_down(KEY_SPACE):
			player.velocity.y=5
	else:
		player.velocity.y-=18*delta
	player.move_and_slide()
	if player.position.y<world.ground_height(player.position.x,player.position.z)-5:
		player.position.y=world.ground_height(player.position.x,player.position.z)+0.4
		player.reset_physics_interpolation()
	player.position.x=clampf(player.position.x,-1120,1120)
	player.position.z=clampf(player.position.z,-1950,170)

func _drive(delta:float)->void:
	if not sim.vehicle_owned():
		driving=false
		speed=0.0
		player.collision_layer=1
		player.collision_mask=1
		return
	var throttle=float(_key_down(KEY_W))-float(_key_down(KEY_S))
	for car:Dictionary in sim.state.caravan.cars:
		if car.attached and car.deployed:
			throttle=0.0
			speed=0.0
			if caravan_notice_cooldown<=0.0 and (_key_down(KEY_W) or _key_down(KEY_S)):
				hud.toast("请先收起已展开的车厢。V 打开车组管理。")
				caravan_notice_cooldown=3.0
	var steering=float(_key_down(KEY_A))-float(_key_down(KEY_D))
	if sim.state.fuel<=0:throttle=0
	if caravan_visual.transitioning():throttle=0.0;speed=0.0
	var max_speed=8.0 if deployed else 14.0
	var health_factor=clampf(float(sim.state.vehicle.mobility)/100.0,0.3,1.0)
	if throttle>0:
		speed=move_toward(speed,max_speed*health_factor,delta*4)
	elif throttle<0:
		speed=move_toward(speed,-5.0,delta*5)
	else:
		speed=move_toward(speed,0,delta*2.3)
	if _key_down(KEY_SPACE):
		speed=move_toward(speed,0,delta*15)
	steer=move_toward(steer,steering,delta*3.5)
	truck.rotation.y+=steer*clampf(speed/5.0,-1,1)*delta*0.82
	var forward=-truck.transform.basis.z
	truck.velocity.x=forward.x*speed
	truck.velocity.z=forward.z*speed
	truck.velocity.y-=18*delta
	var before=absf(speed)
	truck.move_and_slide()
	for i in range(truck.get_slide_collision_count()):
		var col=truck.get_slide_collision(i)
		var body=col.get_collider()
		# Smooth terrain trimeshes can report internal triangle edges as wall normals.
		# Retain physical contact, but reserve crash damage/braking for actual obstacles.
		if body is Node and body.get_parent()!=null and str(body.get_parent().name).begins_with("Terrain_"):
			continue
		if absf(col.get_normal().y)<0.5 and before>3.5 and bump_cooldown<=0:
			sim.apply_damage(minf(22,before*1.2))
			speed*=0.15
			bump_cooldown=1.0
			hud.toast("碰撞导致车辆受损。H 可现场修理，回家可以完整维修。")
			if body is Node and body.get_parent().has_meta("building_id"):
				var id=int(body.get_parent().get_meta("building_id"))
				for b in sim.state.buildings:
					if int(b.id)==id:b.health=maxf(1,float(b.health)-30)
	if truck.position.y<world.ground_height(truck.position.x,truck.position.z)-5:
		truck.position.y=world.ground_height(truck.position.x,truck.position.z)+0.5
		truck.reset_physics_interpolation()
	player.position=truck.position+Vector3(0,0.4,0)

func _update_vehicle_grounding(delta:float,snap:bool=false)->void:
	# The upright movement box contacts the uphill edge first. Fit the visible
	# chassis to the four actual wheel supports instead of treating box-origin Y
	# as the road surface. Body movement/collision and all resource rules stay separate.
	if not is_instance_valid(truck) or not is_instance_valid(car_visual):return
	var blend=1.0 if snap else 1.0-exp(-clampf(delta,0.0,0.25)*14.0)
	vehicle_support_valid=false
	var heights:PackedFloat32Array=PackedFloat32Array()
	if truck.is_on_floor():
		var space=truck.get_world_3d().direct_space_state
		for contact:Vector3 in VEHICLE_CONTACTS:
			var origin=truck.global_transform*contact
			var query=PhysicsRayQueryParameters3D.create(origin+Vector3.UP*0.7,origin-Vector3.UP*2.0)
			query.exclude=[truck.get_rid(),player.get_rid()]
			var hit:Dictionary=space.intersect_ray(query)
			if hit.is_empty() or hit.normal.y<cos(truck.floor_max_angle):break
			var surface=float(hit.position.y)
			var collider=hit.collider
			# Road ribbons deliberately sit above terrain collision to avoid z-fighting.
			# Sample their actual rendered triangles, not a guessed global height lift.
			if collider is Node and collider.get_parent()!=null and str(collider.get_parent().name).begins_with("Terrain_"):
				surface=world.road_surface_height(origin.x,origin.z,surface)
			if surface>truck.global_position.y+0.35 or surface<truck.global_position.y-2.0:break
			heights.append(surface)
	if heights.size()==4:
		var front=(heights[0]+heights[1])*0.5
		var rear=(heights[2]+heights[3])*0.5
		var slope_x=(heights[1]+heights[3]-heights[0]-heights[2])/(2.0*1.88)
		var slope_z=(rear-front)/2.70
		var normal=Vector3(-slope_x,1.0,-slope_z).normalized()
		var offset=(front*1.30+rear*1.40)/2.70-truck.global_position.y
		if normal.y>=cos(truck.floor_max_angle) and offset>=-1.25 and offset<=0.35:
			var side=Vector3(1.0,slope_x,0.0).normalized()
			var target=Basis(side,normal,side.cross(normal).normalized()).get_rotation_quaternion()
			car_visual.quaternion=car_visual.quaternion.slerp(target,blend)
			# Physics interpolation smooths this relative offset with the moving body.
			car_visual.position.y=offset
			vehicle_support_valid=true
			return
	# No four-wheel nearby support (airborne/ledge): never pull the body to terrain.
	car_visual.position.y=lerpf(car_visual.position.y,0.0,blend)
	car_visual.quaternion=car_visual.quaternion.slerp(Quaternion.IDENTITY,blend)

func _reset_vehicle_grounding()->void:
	car_visual.position=Vector3.ZERO
	car_visual.quaternion=Quaternion.IDENTITY
	vehicle_support_valid=false
	car_visual.reset_physics_interpolation()

func _process(delta:float)->void:
	if remote_preview:
		var remaining=maxi(0,ceili((preview_deadline_msec-Time.get_ticks_msec())/1000.0))
		if is_instance_valid(hud):hud.set_preview_seconds(remaining)
		if remaining==0:
			# Secondary exit only: the launcher owns the independent OS-level deadline.
			get_tree().quit()
			return
	if not ready_world:return
	_update_player_visual(delta)
	if started and not hud.modal.visible:
		_update_camera(delta)
		_update_interaction()
	if is_instance_valid(expedition_sites) and busy.is_empty():
		expedition_sites.set_work("",-1.0,truck.global_transform)
		for facility in facility_nodes.values():facility.set_work(-1.0)
	if is_instance_valid(weather_visual):
		weather_visual.update_weather(_weather_conditions(),float(sim.state.elapsed),delta,_sheltered_at(camera.global_position),not started or hud.modal.visible or build_mode or not window_focused)
	if started and not verification and telemetry_time>3:
		frame_times.append(delta*1000)
		if frame_times.size()>6000:frame_times.pop_front()
	telemetry_time+=delta
	heartbeat+=delta
	if heartbeat>0.15:
		heartbeat=0
		_refresh_hud(delta*9)
		if build_mode:_update_build_preview()
		if started:_update_waypoint()
	if hud.modal.visible:hud.prompt.text=""

func _update_player_visual(delta:float,animate:bool=true)->void:
	if not is_instance_valid(player_visual):return
	player_visual.visible=started
	if not started:return
	var pose:Transform3D=player.get_global_transform_interpolated()
	pose.basis=Basis(Vector3.UP,yaw)
	var can_animate:bool=animate and not hud.modal.visible and not build_mode and window_focused
	player_visual.update_actor(delta,pose,car_visual.get_global_transform_interpolated(),driving,player.velocity,steer,can_animate,build_mode)

func _update_camera(delta:float)->void:
	if build_mode:
		var desired=build_target+Vector3(0,build_zoom,build_zoom*0.52)
		camera.position=camera.position.lerp(desired,1-exp(-delta*12))
		camera.look_at(build_target)
		return
	if driving:
		var interpolated=truck.get_global_transform_interpolated()
		var carpos=interpolated.origin
		var angle=interpolated.basis.get_euler().y+car_orbit
		var attached_count=CaravanModel.attached_cars(sim.state.caravan).size()
		var distance=7.6+float(attached_count)*7.2
		var carriage_height=0.0
		for car:Dictionary in CaravanModel.attached_cars(sim.state.caravan):carriage_height=maxf(carriage_height,0.92+float(car.floors)*2.5)
		var offset=Basis(Vector3.UP,angle)*Vector3(0.0 if attached_count==0 else 4.5+float(attached_count)*1.5,0,distance)
		var camera_height=3.4-car_pitch*4 if attached_count==0 else carriage_height+6.0+float(attached_count)*2.2-car_pitch*4
		var desired=carpos+offset+Vector3(0,camera_height,0)
		desired.y=maxf(desired.y,world.ground_height(desired.x,desired.z)+1.8)
		var query=PhysicsRayQueryParameters3D.create(carpos+Vector3(0,1.5,0),desired)
		query.exclude=[truck.get_rid(),player.get_rid()]
		query.exclude+=caravan_visual.actor_rids()
		var obstruction=get_world_3d().direct_space_state.intersect_ray(query)
		if not obstruction.is_empty():desired=obstruction.position+obstruction.normal*0.35
		var next_position=camera.position.lerp(desired,1-exp(-delta*9))
		# Smooth recovery into open space, but never interpolate through an occluder.
		# The old camera may also be behind a different wall after orbiting a corner.
		query.to=next_position
		var final_obstruction=get_world_3d().direct_space_state.intersect_ray(query)
		if not final_obstruction.is_empty():next_position=final_obstruction.position+final_obstruction.normal*0.35
		camera.position=next_position
		camera.look_at(carpos+Vector3(0,1.35,0)-(interpolated.basis.z*6.0 if attached_count>0 else Vector3.ZERO))
	else:
		camera.position=player.get_global_transform_interpolated().origin+Vector3(0,1.65,0)
		camera.rotation=Vector3(pitch,yaw,0)

func _input(event:InputEvent)->void:
	# Escape routes run before GUI handling and even during scene loading.
	if event is InputEventKey and event.pressed and not event.echo:
		if _event_key(event)==KEY_F8:
			_emergency_mouse_release()
			get_viewport().set_input_as_handled()
			return
		if _event_key(event)==KEY_ESCAPE:
			_handle_escape()
			get_viewport().set_input_as_handled()
			return
	if not ready_world:return
	if not window_focused:return
	# Inventory owns Tab as a close shortcut, before GUI focus traversal consumes it.
	if event is InputEventKey and event.pressed and not event.echo and _event_key(event)==KEY_TAB and started and hud.modal_kind=="inventory":
		_close_panel()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.keycode!=0 and event.keycode!=KEY_PAUSE and event.physical_keycode in [0,KEY_PAUSE]:
		# Some remote/injected Windows keys arrive with an absent scan code (Pause).
		# Keep normal physical WASD, but accept the valid logical key in that case.
		if event.pressed:fallback_keys[event.keycode]=true
		else:fallback_keys.erase(event.keycode)
	if event is InputEventKey and event.pressed and not event.echo:
		if _event_key(event)==KEY_F11:
			if remote_preview:
				hud.toast("限时远程预览保持窗口模式。")
			else:
				var mode=DisplayServer.window_get_mode()
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if mode==DisplayServer.WINDOW_MODE_FULLSCREEN else DisplayServer.WINDOW_MODE_FULLSCREEN)
		if _event_key(event)==KEY_F3:hud.debug_text.visible=not hud.debug_text.visible
	if event is InputEventMouseMotion:
		if remote_look or remote_preview:
			# _input precedes GUI dispatch. Invalidate here, apply only if GUI lets it through.
			if not _world_pointer_position(event.position) or event.button_mask!=0:_reset_look_reference()
		else:_handle_mouse_motion(event)

func _reset_look_reference()->void:
	look_sample_valid=false

func _world_pointer_position(position:Vector2)->bool:
	return position.is_finite() and get_viewport().get_visible_rect().has_point(position) and not hud.blocks_world_pointer(position)

func _handle_mouse_motion(event:InputEventMouseMotion)->void:
	if not ready_world or not started or not window_focused or hud.modal.visible or build_mode or hud.task_open:
		_reset_look_reference()
		return
	var movement=Vector2.ZERO
	if remote_look or remote_preview:
		if not _world_pointer_position(event.position) or event.button_mask!=0:
			_reset_look_reference()
			return
		# Direct movement, no held button and no pointer capture/warp/confinement.
		if not look_sample_valid:
			last_look_position=event.position
			look_sample_valid=true
			return
		movement=event.position-last_look_position
		last_look_position=event.position
	else:
		if Input.mouse_mode!=Input.MOUSE_MODE_CAPTURED:return
		if ignore_capture_motion:
			ignore_capture_motion=false
			return
		movement=event.screen_relative
	if not movement.is_finite() or movement.length()>160.0:return
	_apply_look_delta(movement)

func _apply_look_delta(movement:Vector2)->void:
	if driving:
		car_orbit=wrapf(car_orbit-movement.x*0.003*mouse_sensitivity,-PI,PI)
		car_pitch=clampf(car_pitch-movement.y*0.002*mouse_sensitivity,-0.65,0.25)
	else:
		yaw=wrapf(yaw-movement.x*0.0023*mouse_sensitivity,-PI,PI)
		pitch=clampf(pitch-movement.y*0.0023*mouse_sensitivity,-1.35,1.3)

func _keyboard_look(delta:float)->void:
	if hud.task_open:return
	var x=float(_key_down(KEY_RIGHT))-float(_key_down(KEY_LEFT))
	var y=float(_key_down(KEY_DOWN))-float(_key_down(KEY_UP))
	_apply_look_delta(Vector2(x,y)*delta*500)

func _handle_escape()->void:
	_open_cursor()
	if not ready_world:return
	if not started:
		if hud.modal_kind in ["confirm","settings","help"]:_close_panel()
		return
	if not busy.is_empty():
		busy.clear()
		_restore_winch()
		hud.set_progress(-1,"")
		_show_pause()
		hud.toast("已取消作业并暂停，物资仍在原处。")
	elif hud.modal.visible:
		if remote_look or build_mode:_close_panel()
		else:_show_pause()
	elif build_mode:
		if not remote_look:_show_pause()
		_end_build()
	else:_show_pause()

func _emergency_mouse_release()->void:
	remote_look=true
	_open_cursor()
	if DisplayServer.window_get_mode() in [DisplayServer.WINDOW_MODE_FULLSCREEN,DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN]:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	if ready_world and started:
		if not hud.modal.visible:_show_pause()
		hud.toast("鼠标已释放并切为自由光标；要恢复连续转向，请在画面与操作中选择本机游玩。")

func _unhandled_input(event:InputEvent)->void:
	if not ready_world:return
	if not window_focused:return
	if event is InputEventMouseMotion and (remote_look or remote_preview):_handle_mouse_motion(event)
	if event is InputEventKey and event.pressed and not event.echo:
		match _event_key(event):
			KEY_ESCAPE:
				_handle_escape()
			KEY_E:
				if started and not hud.modal.visible and not build_mode:_interact()
			KEY_M:
				if started:
					if hud.modal.visible and hud.modal_kind=="map":_close_panel()
					else:
						_open_cursor()
						_show_map()
			KEY_TAB:
				if started and not build_mode:
					if hud.modal.visible:_close_panel()
					else:_show_inventory()
			KEY_V:
				if started and not hud.modal.visible and not build_mode:_show_caravan()
			KEY_B:
				if started and not hud.modal.visible and not build_mode:_begin_build("floor")
			KEY_J:
				if started and not hud.modal.visible and not build_mode:
					hud.toggle_task_details()
			KEY_I:
				if started and not hud.modal.visible and not build_mode:
					hud.toggle_vitals_details()
			KEY_R:
				if build_mode and not hud.modal.visible:
					build_rotation=(build_rotation+1)%4
					_update_build_preview()
			KEY_X:
				if started and sim.vehicle_owned() and not hud.modal.visible and not build_mode and (driving or player.position.distance_to(truck.position)<7):
					deployed=not deployed
					hud.toast("正在展开工作平台。" if deployed else "正在收起工作平台。")
			KEY_H:
				if started and sim.vehicle_owned() and not hud.modal.visible and not build_mode and (driving or player.position.distance_to(truck.position)<6):_result(sim.emergency_repair())
			KEY_L:
				if started and sim.vehicle_owned():car_visual.set_lights(not car_visual.get_meta("lights_on",false)); car_visual.set_meta("lights_on",not car_visual.get_meta("lights_on",false))
			KEY_F5:
				if started:_save(true)
	if build_mode and not hud.modal.visible and event is InputEventMouseButton:
		if event.pressed and event.button_index==MOUSE_BUTTON_LEFT:
			_update_build_preview()
			_place_building()
		elif event.pressed and event.button_index==MOUSE_BUTTON_WHEEL_UP:
			build_zoom=clampf(build_zoom-3,20,65)
		elif event.pressed and event.button_index==MOUSE_BUTTON_WHEEL_DOWN:
			build_zoom=clampf(build_zoom+3,20,65)

func _event_key(event:InputEventKey)->int:
	return event.keycode if event.keycode!=0 else event.physical_keycode

func _key_down(code:int)->bool:
	return window_focused and (Input.is_physical_key_pressed(code) or fallback_keys.get(code,false))

func _position()->Vector3:
	return truck.position if driving else player.position

func _at_base()->bool:
	return Vector2(_position().x,_position().z).length()<70

func _severe_weather()->bool:
	return bool(_weather_conditions().severe)

func _weather_conditions()->Dictionary:
	var conditions:Dictionary=WeatherModel.sample(sim.weather_elapsed())
	if not sim.state.progression.homecoming and not sim.state.progression.legacy:
		conditions["onboarding"]=true
		conditions.next_label="取得主车并返家后，开始播报冷锋"
	return conditions

func _sync_opening()->void:
	if not is_instance_valid(opening_sites):return
	opening_sites.refresh(sim.state)
	if not sim.vehicle_owned():
		driving=false
		deployed=false
		deployment=0.0
		speed=0.0
		car_visual.set_lights(bool(sim.state.progression.installed.power))
		player.collision_layer=1
		player.collision_mask=1

func _show_opening(key:String)->void:
	opening_flow.show_site(key)

func _opening_action(payload:Dictionary)->void:
	opening_flow.act(payload)

func _vehicle_heating()->bool:
	return sim.vehicle_owned() and (driving or (deployed and player.position.distance_to(truck.position)<4.0)) and sim.state.fuel>0

func _sheltered_at(point:Vector3)->bool:
	if is_instance_valid(opening_sites) and opening_sites.shelter_at(point):return true
	if is_instance_valid(caravan_visual) and not caravan_visual.inside_car(point-Vector3(0,1.2,0)).is_empty():return true
	if world.shelter_at(point):return true
	for part in sim.state.buildings:
		if part.kind!="roof" or float(part.health)<=0:continue
		if absf(point.x-float(part.cell[0])*2.0)<1.03 and absf(point.z-float(part.cell[1])*2.0)<1.03 and point.y>=0.0 and point.y<2.90:return true
	return false

func _update_interaction()->void:
	if build_mode:
		hud.prompt.text=""
		expedition_sites.set_active("")
		return
	if driving:
		expedition_sites.set_active("")
		hud.prompt.text="E 下车   ·   X 平台收展   ·   V 车组   ·   空格 手刹"
		nearest="vehicle_exit"
		return
	nearest=""
	var distance=4.0
	for key in interact_points:
		if key=="opening:truck":continue
		if key=="opening:trailer" and sim.state.progression.trailer_recovered:continue
		if key=="recovery" and not sim.state.progression.legacy:continue
		var d=player.position.distance_to(interact_points[key])
		if salvage_points.has(key) and not _node_accessible(key):continue
		if key.begins_with("facility:") and not _facility_accessible(key.trim_prefix("facility:")):continue
		if d<distance:
			distance=d
			nearest=key
	if player.position.distance_to(truck.position)<3.4 and nearest=="":
		nearest="vehicle" if sim.vehicle_owned() else "opening:truck"
	var prompts={"base":"E 使用工作台 · 卸货 / 升级 / 维修","rest":"E 进入住所整备","vehicle":"E 驾驶工程车   ·   X 收展","A":"E 查看仓库物资","B":"E 拆卸维修站设备","C":"E 查看机床与运输物资","recovery":"E 搜集近郊应急物资","cache":"E 回收撤回时留下的货物","winch":"E 用绞盘拖开钢架（可选捷径）"}
	hud.prompt.text=prompts.get(nearest,"")
	if nearest.begins_with("opening:"):
		hud.prompt.text="E "+OpeningFlow.TITLES.get(nearest.trim_prefix("opening:"),"查看物资")
	if salvage_points.has(nearest):
		var station:Dictionary=salvage_points[nearest]
		var site:Dictionary=sim.state.sites[station.site]
		var status=""
		if station.unique:status="已运走" if site.unique_taken else ("可装车" if sim.site_prepared(station.site) else "待解除固定")
		else:
			var remaining=0
			for resource in station.resources:remaining+=int(site.remaining[resource])
			status="已搬空" if remaining==0 else "有物资"
			var plan:Dictionary=sim.state.get("salvage_plan",{})
			if plan.get("phase","")=="assigned" and nearest==str(plan.get("site",""))+"_parts":status="回收计划待作业"
		hud.prompt.text=str(station.prompt)+" · "+status
	elif nearest.begins_with("facility:"):hud.prompt.text="E 使用"+NAMES[nearest.trim_prefix("facility:")]
	var carriage_interaction:Dictionary=caravan_visual.nearest_interaction(player.position,3.0)
	if not carriage_interaction.is_empty() and (nearest.is_empty() or player.position.distance_to(carriage_interaction.position)<distance):
		nearest="caravan"
		hud.prompt.text={"entry":"E 进入车厢","exit":"E 走出车厢","lift":"E 使用层间升降台","manage":"E 布置车厢"}.get(str(carriage_interaction.kind),"E 管理车厢")+"  ·  V 车组"
	expedition_sites.set_active(nearest if salvage_points.has(nearest) and busy.is_empty() else "")
	if not busy.is_empty():hud.prompt.text=""

func _interact()->void:
	if not busy.is_empty():return
	if nearest.begins_with("opening:"):
		_show_opening(nearest.trim_prefix("opening:"))
		return
	if nearest=="caravan":
		var interaction:Dictionary=caravan_visual.nearest_interaction(player.position,3.0)
		if interaction.is_empty():return
		var id=int(interaction.car_id)
		match str(interaction.kind):
			"entry":_caravan_travel(id,0)
			"exit":_caravan_exit(id)
			"lift":
				_open_cursor()
				var car:Dictionary=CaravanModel.get_car(sim.state.caravan,id)
				var rows:Array=[]
				for f in range(int(car.get("floors",1))):rows.append({"label":"前往 %d 层"%(f+1),"command":"caravan_enter","payload":{"id":id,"floor":f}})
				hud.show_panel("caravan_lift","车厢升降台","选择要前往的楼层。",rows)
			_:_show_caravan(id,int(interaction.get("floor",0)))
		return
	if nearest.begins_with("facility:"):
		_show_facility(nearest.trim_prefix("facility:"))
		return
	if salvage_points.has(nearest):
		_show_loot(str(salvage_points[nearest].site),nearest)
		return
	match nearest:
		"vehicle":
			if not sim.vehicle_owned():_show_opening("truck");return
			driving=true
			player.collision_layer=0
			player.collision_mask=0
			car_orbit=0
			car_pitch=-0.24
			player.reset_physics_interpolation()
			hud.toast("W/S 加减速，A/D 转向，移动鼠标环顾，X 收展，E 下车。")
		"vehicle_exit":_exit_vehicle()
		"base","rest":_show_base()
		"A","B","C":_show_loot(nearest)
		"recovery":
			if sim.state.get("recovery_pending",false):hud.toast("应急物资已收好，走回基地即可入库。")
			else:
				busy={"kind":"recovery","remaining":18.0,"total":18.0,"origin":player.position}
				hud.toast("正在回收零件与应急燃料。搜集后步行返回基地。")
		"cache":_recover_cache()
		"winch":
			if sim.state.get("winch_cleared",false):hud.toast("捷径已经打开，普通道路也一直可以通行。")
			elif not sim.state.upgrades.G1:hud.toast("这条捷径需要绞盘。可先走地图上的普通道路。")
			elif truck.position.distance_to(winch_home)>18:hud.toast("把工程车开到钢架附近再挂接绞索。")
			else:
				deployed=true
				busy={"kind":"winch","remaining":7.0,"total":7.0,"origin":player.position}
				hud.toast("绞索已挂接，正在拖开钢架。")

func _exit_vehicle()->bool:
	var found=false
	var p=Vector3.ZERO
	var capsule=CapsuleShape3D.new()
	capsule.radius=0.36
	capsule.height=1.8
	for offset in [Vector3(2.7,0,0),Vector3(-2.7,0,0),Vector3(0,0,3.4),Vector3(0,0,-3.4),Vector3(2.7,0,3.4),Vector3(-2.7,0,3.4)]:
		p=truck.position+truck.transform.basis*offset
		p.y=world.ground_height(p.x,p.z)+0.5
		var query=PhysicsShapeQueryParameters3D.new()
		query.shape=capsule
		query.transform=Transform3D(Basis.IDENTITY,p+Vector3(0,0.9,0))
		query.exclude=[player.get_rid(),truck.get_rid()]
		if get_world_3d().direct_space_state.intersect_shape(query,1).is_empty():
			found=true
			break
	if not found:
		hud.toast("车旁没有足够站立空间，请移动到开阔处再下车。")
		return false
	driving=false
	speed=0
	truck.velocity=Vector3.ZERO
	player.position=p
	player.velocity=Vector3.ZERO
	player.collision_layer=1
	player.collision_mask=1
	yaw=truck.rotation.y
	pitch=-0.06
	player.reset_physics_interpolation()
	return true

func _refresh_hud(delta:float)->void:
	hud.refresh(sim.state,sim.cargo_weight(),sim.cargo_capacity(),delta)
	hud.set_world_context(driving,player.position.distance_to(truck.position),_at_base(),absf(speed)*3.6)
	hud.set_objective(sim.get_objective())
	var loc="养护站" if _at_base() else "丘陵荒野"
	for key in ["A","B","C"]:
		if _position().distance_to(world.locations[key])<70:loc={"A":"近镇仓库","B":"山坡维修站","C":"旧工业场"}[key]
	hud.compass.text=loc
	var conditions=_weather_conditions()
	var shelter="固定基地安全区" if _at_base() else "屋顶避风 · 仍会失温" if _sheltered_at(_position()+Vector3(0,1.2,0)) else "开放地带"
	if driving and not _at_base():shelter="车内暖风 · 消耗燃料" if sim.state.fuel>0 else "车内 · 无燃料供暖"
	elif not _at_base() and _vehicle_heating():shelter="展开车旁暖区 · 消耗燃料"
	hud.status.text="%s  %d°C  ·  风 %dm/s%s"%[conditions.label,roundi(conditions.temperature),roundi(conditions.wind),"" if _at_base() else "  ·  距家 %dm"%int(_position().length())]
	hud.show_forecast(conditions,shelter,started and not hud.modal.visible and not build_mode)
	var look_hint="移动鼠标观察"
	hud.hint.text=("WASD 驾驶 · E 下车 · X 收展 · "+look_hint) if driving else ("WASD 移动 · E 交互 · B 建造 · "+look_hint)
	hud.debug_text.text="FPS %d  |  帧时间 %.1f ms  |  绘制 %d  |  三角形 %d" % [Engine.get_frames_per_second(),Performance.get_monitor(Performance.TIME_PROCESS)*1000,Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)]
	var notice=str(conditions.id)+(":warning" if conditions.warning else "")
	if notice!=weather_notice and started:
		if conditions.severe:hud.toast("暴风雪已到。库内能避风，暖车能回温；固定基地始终安全。")
		elif conditions.id=="front":hud.toast("冷锋已到，暴风雪即将抵达。可查看地图安排返程。")
		elif conditions.warning:hud.toast("冷锋将至。查看地图评估回程，或先到有屋顶的地方避风。")
		weather_notice=notice
	last_cold_warning=_severe_weather()
	expedition_sites.refresh(sim.state)
	sky_weather=float(conditions.intensity)
	if started or not is_instance_valid(title_scene) or not title_scene.active:
		world.apply_weather(sky_weather)

func _update_waypoint()->void:
	var target=_navigation_destination()
	var p:Vector3=world.locations[target]
	var title={"base":"家","A":"A 仓库","B":"B 维修站","C":"C 工业场","recovery":"近郊回收","cache":"遗留物资"}.get(target,target)
	if target.begins_with("opening_"):title=OpeningFlow.TITLES.get(target.trim_prefix("opening_"),target)
	if salvage_points.has(salvage_target):
		var station:Dictionary=salvage_points[salvage_target]
		if str(station.site)==target and _position().distance_to(world.locations[station.site])<80:
			p=station.position
			title=station.title
	waypoint.position=p+Vector3(0,9,0)
	var distance=_position().distance_to(p)
	var delta_pos=p-_position()
	var target_angle=atan2(-delta_pos.x,-delta_pos.z)
	var view_angle=truck.rotation.y+car_orbit if driving else yaw
	var relative=wrapf(target_angle-view_angle,-PI,PI)
	var direction="前方" if absf(relative)<0.25 else ("左前方" if relative>0 else "右前方")
	if absf(relative)>PI*0.65:direction="后方"
	var local_target=salvage_points.has(salvage_target) and p==salvage_points[salvage_target].position
	waypoint.pixel_size=0.004 if local_target else 0.045
	var threshold=4.0 if local_target or target.begins_with("opening_") else 35.0
	hud.set_bearing(view_angle,relative,distance>threshold)
	hud.navigation.text=("%s · 直线 %d m · %s"%[title,int(distance),direction]) if distance>threshold else ""
	waypoint.visible=distance>threshold and distance<1900 and not build_mode
	if local_target:waypoint.position=p+Vector3(0,2.8,0)
	waypoint.text="%s · %d m"%[title,int(distance)]

func _navigation_destination()->String:
	if not navigation_target.is_empty() and world.locations.has(navigation_target):return navigation_target
	var target=sim.objective_target()
	if opening_sites.points.has(target):target="opening_"+target
	return target if world.locations.has(target) else "base"

func _show_map()->void:
	var map_states:Dictionary=sim.state.sites.duplicate(true)
	if sim.state.has("recovery_cache"):
		map_states["cache"]={"remaining":sim.state.recovery_cache.cargo.duplicate(true)}
		var plan:Dictionary=sim.state.get("salvage_plan",{})
		if plan.get("phase","")=="cached":
			var reward:Dictionary=sim.salvage_offer(str(plan.site)).reward
			for resource in reward:map_states.cache.remaining[resource]+=int(reward[resource])
	route_planner.configure(world._roads,world.locations)
	var conditions=_weather_conditions()
	var info:Dictionary={"fuel":float(sim.state.fuel),"forecast":"%s %d°C · %d:%02d 后%s。金线从工程车出发；选择地点后确认。"%[conditions.label,roundi(conditions.temperature),int(conditions.next_in)/60,int(conditions.next_in)%60,conditions.next_label]}
	var visible_locations:Dictionary=world.locations.duplicate()
	if not sim.state.progression.legacy:
		visible_locations.erase("recovery")
		if not sim.vehicle_owned():
			for key in ["A","B","C","winch","opening_trailer"]:visible_locations.erase(key)
		for key in opening_sites.points:
			map_states["opening_"+key]={"description":OpeningFlow.TITLES[key]+" · 徒步调查 / E交互"}
	info["vehicle_owned"]=sim.vehicle_owned()
	info["walking"]=not sim.vehicle_owned()
	if conditions.get("onboarding",false):info.forecast="近郊探索天气平稳。首次将主车开回基地后，开始播报冷锋；金线表示已知道路。"
	if not sim.vehicle_owned():info.forecast="近郊步行图 · 金线按已知道路从人物位置出发；补给与维修部件可沿路搜集。"
	for key in visible_locations:
		if not world.locations.has(key):continue
		var route:Dictionary=route_planner.plan(truck.position if sim.vehicle_owned() else player.position,key,sim.state.get("winch_cleared",false))
		info[key]={"route":route,"estimate":route_planner.estimate(route,sim.state.upgrades.G3)}
	var map_roads:Array=world._roads
	if not sim.vehicle_owned():
		map_roads=[]
		for road in world._roads:
			var local_road:Array=[]
			for point in road:
				if Vector2(point.x,point.z).length()<430:local_road.append(point)
			if local_road.size()>1:map_roads.append(local_road)
	hud.show_map(visible_locations,_position(),truck.position,map_roads,map_states,_navigation_destination(),sim.state.get("winch_cleared",false),info)

func _node_for_resource(site:String,resource:String)->String:
	return site+("_unique" if resource=="unique" else "_supply" if resource in ["P","F"] else "_parts")

func _node_accessible(id:String,max_distance:float=4.0)->bool:
	if not salvage_points.has(id) or driving:return false
	var point:Vector3=salvage_points[id].position
	if player.position.distance_to(point)>max_distance:return false
	var query=PhysicsRayQueryParameters3D.create(player.position+Vector3(0,1.5,0),point+Vector3(0,0.85,0))
	query.exclude=[player.get_rid(),truck.get_rid()]
	# The selected equipment is a valid interaction target, not an occluding wall.
	query.exclude+=expedition_sites.interaction_collision_rids(id)
	return get_world_3d().direct_space_state.intersect_ray(query).is_empty()

func _open_cursor()->void:
	_reset_look_reference()
	ignore_capture_motion=true
	fallback_keys.clear()
	Input.mouse_mode=Input.MOUSE_MODE_VISIBLE
	speed=0.0
	steer=0.0
	if is_instance_valid(player):player.velocity=Vector3.ZERO
	if is_instance_valid(truck):truck.velocity=Vector3.ZERO

func _sync_pointer_policy(stop_motion:bool=true)->void:
	_reset_look_reference()
	if remote_preview:remote_look=true
	if remote_look or not ready_world or not started or not window_focused or build_mode or hud.modal.visible or hud.task_open:
		if stop_motion:_open_cursor()
		else:
			ignore_capture_motion=true
			Input.mouse_mode=Input.MOUSE_MODE_VISIBLE
	else:
		ignore_capture_motion=true
		Input.mouse_mode=Input.MOUSE_MODE_CAPTURED

func _close_panel()->void:
	if load_scene_blocked:return
	if not started:
		if hud.modal_kind in ["confirm","settings","help"]:_show_title()
		return
	hud.close_panel()
	_sync_pointer_policy()

func _show_title()->void:
	if started:
		_show_pause()
		return
	_open_cursor()
	if is_instance_valid(title_scene):title_scene.enter()
	var available:=not save_path.is_empty() and FileAccess.file_exists(save_path)
	var mode="限时预览 · 自由光标" if remote_preview else "远程模式 · 自由光标" if remote_look else "本机模式 · 自由视角"
	hud.show_title({"title":"归途","subtitle":"生存与远征","continue_enabled":available,
		"continue_reason":"本次预览不读取正式存档" if remote_preview and save_path.is_empty() else "尚无旅程存档，从新的旅程开始",
		"new_command":"new_confirm" if available else "new","footer":mode,
		"version":str(ProjectSettings.get_setting("application/config/version",""))})

func _show_help()->void:
	_open_cursor()
	hud.show_panel("help","操作帮助","从林间养护站出发，把荒野中的物资与设备带回家。",[
		{"heading":"步行与驾驶"},{"text":"WASD 移动或驾驶 · 鼠标观察 · E 交互 / 上下车\n步行 Shift 快走、空格跳跃；驾驶时空格手刹。"},
		{"heading":"远征与整备"},{"text":"M 地图 · Tab 行装与货舱 · X 收展工作平台\nI 精确状态 · J 完整任务详情\nH 应急修理 · L 车灯 · B 基地建造 · F5 保存"},
		{"heading":"随时返回"},{"text":"Esc 取消作业或暂停 · F8 释放鼠标\n操作模式与画面选项可在设置中调整。"},
		{"label":"返回暂停菜单" if started else "返回主菜单","command":"pause" if started else "title"}])

func _new_game()->void:
	load_scene_blocked=false
	if is_instance_valid(title_scene):title_scene.exit()
	_reset_transient_vehicle_controls()
	sim.new_game()
	weather_notice=""
	navigation_target=""
	salvage_target=""
	last_receipt.clear()
	busy.clear()
	build_mode=false
	pending_facility=false
	hud.show_build(false)
	hud.set_progress(-1,"")
	ghost.hide()
	_restore_cache()
	_restore_winch()
	player.position=Vector3(-3,0.35,18)
	truck.global_transform=opening_sites.truck_transform()
	player.velocity=Vector3.ZERO
	truck.velocity=Vector3.ZERO
	driving=false
	deployed=false
	deployment=0
	speed=0
	yaw=-0.08
	pitch=-0.06
	player.collision_layer=1
	player.collision_mask=1
	_reset_vehicle_grounding()
	player.reset_physics_interpolation()
	truck.reset_physics_interpolation()
	_sync_buildings()
	_sync_caravan(true)
	_sync_opening()
	started=true
	_close_panel()
	hud.toast("先在住所落脚。M 查看近郊补给与工具路线，E 搜集，Tab 查看随身背包。")

func _show_pause()->void:
	_open_cursor()
	hud.show_panel("pause","旅程已暂停","关闭菜单后才会继续消耗时间与物资。",[{"label":"继续探索","command":"close"},{"label":"保存进度","command":"save"},{"label":"读取最近存档","command":"load","disabled":not FileAccess.file_exists(save_path)},{"label":"画面与操作设置","command":"settings"},{"label":"应急撤回基地（货物留在原区域）","command":"retreat_confirm"},{"label":"开始新的旅程…","command":"new_confirm"},{"label":"保存并退出","command":"quit"}])

func _show_settings()->void:
	_open_cursor()
	var sync=DisplayServer.window_get_vsync_mode()!=DisplayServer.VSYNC_DISABLED
	var look_label="限时远程预览 · 自由光标" if remote_preview else "自由光标 · 转向受窗口限制" if remote_look else "本机游玩 · 自由视角"
	hud.show_panel("settings","画面与操作","本机游玩会隐藏鼠标，直接移动即可连续转向，无需按住右键。Esc 暂停显示光标，F8 应急切为自由光标。",[{"label":"视角："+look_label+"  /  点击切换","command":"toggle_look_mode","disabled":remote_preview},{"text":"自由光标转向受窗口边界限制，方向键可补充转向。普通启动默认本机视角；远程访问请使用独立的限时预览入口。"},{"label":"垂直同步："+("开" if sync else "关")+"  /  点击切换","command":"toggle_vsync"},{"label":"抗锯齿："+("2×" if get_viewport().msaa_3d==Viewport.MSAA_2X else "关闭")+"  /  点击切换","command":"toggle_aa"},{"label":"鼠标灵敏度："+("标准" if mouse_sensitivity==1 else "低")+"  /  点击切换","command":"toggle_sensitivity"},{"label":"返回暂停菜单" if started else "返回主菜单","command":"pause" if started else "title"},{"text":"限时远程预览始终为窗口模式。\nF3 帧率信息 · F5 手动保存" if remote_preview else "F11 全屏切换 · F3 帧率信息\n其他画面设置随存档保存。F5 手动保存。"}])

func _show_inventory()->void:
	_open_cursor()
	hud.show_inventory(_inventory_model())

func _inventory_action_error(command:String)->String:
	if command in ["repair","portable_refuel"] and not sim.vehicle_owned():return "先找到并修复主车。"
	match command:
		"eat":
			if sim.state.food_bundles<=0:return "补给已用完，可前往近郊回收点补充。"
			if sim.state.stats.food>=100 and sim.state.stats.water>=100:return "食物与饮水充足，暂时无需使用。"
		"repair":
			if not driving and player.position.distance_to(truck.position)>=6:return "靠近工程车 6 米内才能修理。"
			if sim.state.repair_kits<=0:return "修理包已用完，可在基地用 S2、M1 制作。"
			if minf(sim.state.vehicle.power,minf(sim.state.vehicle.mobility,sim.state.vehicle.electrical))>=60:return "各系统均达到 60%，应急修理无需消耗。"
		"portable_refuel":
			if not driving and player.position.distance_to(truck.position)>6:return "靠近工程车 6 米内才能加油。"
			if sim.state.fuel>=80:return "油箱已满，无需加油。"
			if sim.state.cargo.F<=0:return "货舱没有备用燃料，可在基地燃料架装填。"
		"base":
			if not _at_base():return "返回养护站后可卸货、制作和整备。"
	return ""

func _inventory_action(command:String,label:String)->Dictionary:
	var reason=_inventory_action_error(command)
	return {"command":command,"label":label,"payload":null,"enabled":reason.is_empty(),"reason":reason}

func _inventory_model()->Dictionary:
	if not sim.state.progression.legacy:return opening_flow.inventory_model()
	return _legacy_inventory_model()

func _legacy_inventory_model()->Dictionary:
	var items:Array=[]
	items.append({"id":"food","label":"食物饮水套装","category":"supplies","icon":"food","quantity":sim.state.food_bundles,"description":"密封口粮与饮水，出发前的基本补给。","use":"使用一份恢复食物、饮水各 30。","unit_weight":null,"total_weight":null,"weight_note":"与工具统一预留 3 kg，不按剩余份数减重。","actions":[_inventory_action("eat","使用一份补给")]})
	items.append({"id":"repair_kit","label":"应急修理包","category":"supplies","icon":"kit","quantity":sim.state.repair_kits,"description":"只用于抢修最弱的车辆系统。","use":"低于 40% 恢复至 40%；否则恢复至 60%。更完整的维修需要返回基地。","unit_weight":null,"total_weight":null,"weight_note":"计入工具与补给预留的 3 kg。","actions":[_inventory_action("repair","修理最弱系统")]})
	var descriptions={"S":"回收的金属零件，用于基础建造与维修。","M":"可复用的机械组件，用于升级、养护和修理包。","E":"电气元件，用于车辆升级和完整维修。","P":"打包建材，用于扩建、集中维修和暖炉。","F":"装在货舱内的备用燃料，与油箱余量分开计量。"}
	var icons={"S":"metal","M":"mechanical","E":"electrical","P":"boards","F":"fuel"}
	for key in ["F","S","M","E","P"]:
		var amount=float(sim.state.cargo[key])
		var unit=float(sim.balance.resources[key].kg)
		items.append({"id":key,"label":"备用燃料" if key=="F" else NAMES[key],"category":"supplies" if key=="F" else "materials","icon":icons[key],"quantity":amount,"description":descriptions[key],"use":"每次最多向油箱补入 20 点，按实际缺口消耗。" if key=="F" else "回家卸货后进入基地库存，供建造和制作使用。","unit_weight":unit,"total_weight":amount*unit,"actions":[_inventory_action("portable_refuel","给工程车加油")] if key=="F" else []})
	var uses={"winch_drum":"卸货后安装 G1 绞盘，解锁牵引钢架和辅助装卸。","electric_hoist":"卸货后安装 G2 吊臂与货架，增加载重并加快机床装卸。","machine":"卸货后建设精密工坊，再制作效率改装。"}
	var equipment_icons={"winch_drum":"winch","electric_hoist":"hoist","machine":"machine"}
	var plan:Dictionary=sim.state.get("salvage_plan",{})
	if plan.get("phase","")=="loaded":
		var offer:Dictionary=sim.salvage_offer(str(plan.site))
		items.append({"id":"salvage_plan","label":str(offer.title)+"包","category":"equipment","icon":"boards","quantity":1,"description":"计划 #%d · 已装车的密封回收包。"%int(plan.id),"use":"回家卸货后拆包入库："+_salvage_contents(offer.reward),"unit_weight":offer.weight,"total_weight":offer.weight,"actions":[_inventory_action("base","回基地卸货")]})
	for key in sim.state.cargo_unique:
		var weight=sim._unique_weight(key)
		items.append({"id":key,"label":Simulation.LABELS[key],"category":"equipment","icon":equipment_icons[key],"quantity":1,"description":"已固定在工程车货舱中的回收设备。","use":uses[key],"unit_weight":weight,"total_weight":weight,"actions":[]})
	return {"title":"行装与货舱","subtitle":"随身补给与车上物资 · 基地库存需回家查看","weight":sim.cargo_weight(),"capacity":sim.cargo_capacity(),"reserved_weight":3.0,"items":items,"vehicle":sim.state.vehicle.duplicate(),"fuel":sim.state.fuel,"base_action":_inventory_action("base","基地整备")}

func _stock_text()->String:
	var m:Dictionary=sim.state.materials
	return "废金属 %d  ·  机械件 %d  ·  电气件 %d  ·  建材 %d  ·  基地燃料 %.1f"%[m.S,m.M,m.E,m.P,sim.state.base_fuel]

func _salvage_contents(reward:Dictionary)->String:
	var bits:Array[String]=[]
	for key in ["S","M","E","P"]:
		if int(reward.get(key,0))>0:bits.append("%s %d"%[NAMES[key],int(reward[key])])
	return " · ".join(bits)

func _salvage_plan_rows()->Array:
	var rows:Array=[]
	var plan:Dictionary=sim.state.get("salvage_plan",{})
	var phase=str(plan.get("phase",""))
	rows.append({"heading":"回收计划 · 已完成 %d 趟"%int(sim.state.get("salvage_completed",0))})
	rows.append({"text":"先从站点搬走独特设备，再回基地安排重复回收。现场打包、开车带回、卸货入库；每次只安排一处，不重置原来的设备与物资。"})
	if not plan.is_empty():
		rows.append({"heading":"当前计划 #%d · %s"%[int(plan.id),str(sim.salvage_offer(str(plan.site)).title)]})
		rows.append({"text":sim.get_objective()})
		rows.append({"label":"标记当前目的地","command":"plan_track"})
		if phase=="assigned":rows.append({"label":"取消本次计划 · 不消耗材料","command":"plan_cancel"})
		elif phase=="loaded":rows.append({"label":"卸下回收包与全部货物","command":"unload"})
		else:rows.append({"text":"回收包留在遗留物资点，取回后才能卸货或安排下一趟。"})
	route_planner.configure(world._roads,world.locations)
	for site in ["A","B","C"]:
		var offer:Dictionary=sim.salvage_offer(site)
		var locked=not bool(offer.ok)
		var committed=phase in ["loaded","cached"]
		rows.append({"heading":"%s · %s"%[site,str(offer.title)]})
		rows.append({"text":"入库材料：%s\n整包 %.0f kg · 现场作业 %.0f 秒 · 当前空位 %.1f kg"%[_salvage_contents(offer.reward),float(offer.weight),float(offer.seconds),maxf(0,sim.cargo_capacity()-sim.cargo_weight())]})
		var route:Dictionary=route_planner.plan(world.locations.base,site,sim.state.get("winch_cleared",false))
		var estimate:Dictionary=route_planner.estimate(route,sim.state.upgrades.G3)
		if bool(estimate.get("fuel_estimate_available",false)):
			var low=float(estimate.fuel_min)*2.0+float(offer.seconds)/30.0
			var high=float(estimate.fuel_max)*2.0+float(offer.seconds)/30.0
			rows.append({"text":"往返驾驶与作业约耗油 %.1f–%.1f · 油箱 %.1f / 80%s。估算不含绕路、碰撞和停车供暖。"%[low,high,float(sim.state.fuel)," · 建议先补油" if float(sim.state.fuel)<high else ""]})
		else:rows.append({"text":"此路线油耗暂不能可靠估计，出发前请检查地图与燃料。"})
		var selected=phase=="assigned" and str(plan.site)==site
		rows.append({"label":("已安排 · " if selected else "安排 · ")+str(offer.title),"command":"plan_select","payload":site,"disabled":locked or committed or selected,"reason":str(offer.message) if locked else "先运回当前回收包" if committed else ""})
	rows.append({"label":"近郊应急回收 · 步行补燃料和口粮","command":"navigate","payload":"recovery"})
	return rows

func _show_base(page:String="service")->void:
	if not _at_base():
		hud.toast("请回到养护站再进行基地整备。")
		return
	if page=="caravan":
		_show_caravan()
		return
	_open_cursor()
	sim.state.at_base=true
	var rows:Array=[{"tabs":[{"label":"整备补给","command":"base","payload":"service"},{"label":"车辆升级","command":"base","payload":"upgrades"},{"label":"车组改装","command":"base","payload":"caravan"},{"label":"回收计划","command":"base","payload":"expeditions"},{"label":"基地设施","command":"base","payload":"facilities"},{"label":"建设维修","command":"base","payload":"build"}],"selected":page}]
	if page=="service":
		if not sim.state.progression.legacy:
			rows.append({"heading":"随身物资"})
			rows.append({"label":"存放背包材料到基地","command":"opening","payload":{"command":"deposit"}})
			rows.append({"label":"近郊补给 / 工具与修车路线","command":"navigate","payload":"opening_supply"})
		rows.append_array([{"heading":"本次返家"},{"label":"卸下全部货物与设备","command":"unload"},{"label":"添加 20 点燃料（上限80，按实际缺口）","command":"refuel"},{"label":"休整五分钟（恢复健康与精力）","command":"rest"},{"label":"使用食物与饮水套装","command":"eat"},{"label":"车辆完整维修  /  废金属 2 · 机械件 1 · 电气件 1","command":"vehicle_repair"},{"label":"制作应急修理包  /  废金属 2 · 机械件 1","command":"craft","payload":"repair_kit"}])
		rows.append({"label":"补充暖炉燃料  /  建材 1 · 最多增加 30 分钟","command":"heater","disabled":float(sim.state.heater_minutes)>=120.0})
		rows.append({"text":"暖炉余量 %.0f / 120 分钟。住所始终可以避寒；暖炉点燃时帮助恢复体温。"%float(sim.state.heater_minutes)})
	elif page=="expeditions":
		rows.append_array(_salvage_plan_rows())
	elif page=="upgrades":
		rows.append({"heading":"设备要先运回并卸货，再安装"})
		for spec in [["G1","绞盘 · 牵引与辅助装卸","废金属 8 · 机械件 2 · 电气件 1 · 卷筒"],["G2","折叠吊臂与货架 · 160 kg","废金属 12 · 机械件 4 · 电气件 2 · 葫芦"],["workshop","精密工坊 · 选择安装位置","废金属 8 · 机械件 2 · 电气件 2 · 机床"],["G3","效率改装 · 驾驶油耗 −15%","废金属 10 · 机械件 3 · 电气件 3 · 需工坊"]]:
			rows.append({"label":("已完成  " if sim.state.upgrades[spec[0]] else "安装  ")+spec[1]+"   /   "+spec[2],"command":"craft","payload":spec[0],"disabled":sim.state.upgrades[spec[0]]})
	elif page=="facilities":
		rows.append({"heading":"把回收物资变成出发前的准备"})
		for kind in FACILITY_KINDS:
			if sim.has_facility(kind):
				rows.append({"label":"定位 "+NAMES[kind]+" · 到设施旁 E 使用","command":"facility_locate","payload":kind})
				rows.append({"label":"拆除 "+NAMES[kind]+" · 确认全额返料","command":"facility_remove_confirm","payload":kind})
			else:
				var cost="废金属 4 · 建材 4" if kind=="fuel_rack" else "废金属 4 · 机械件 1 · 建材 4"
				rows.append({"label":"建造 "+NAMES[kind]+" / "+cost,"command":"facility_build","payload":kind})
		rows.append({"text":"燃料架：基地燃料装进货舱，20点占5kg，可在野外靠车补油。\n养护台：S1＋基地燃料1，为指定系统恢复25，最高80；完整维修仍可到100。\n设施每种一座，放在东侧2米网格；可与地板、屋顶组合，取消预览不扣材料。"})
	else:
		rows.append_array([{"heading":"布局由你决定"},{"label":"进入自由建造  /  地板、墙、门框、屋顶、立柱","command":"build"},{"label":"维修所有损坏建筑（确认报价）","command":"repair_buildings_confirm"},{"text":"地板 P1/S1 · 墙 P1 · 门框 P1/S1 · 屋顶 P1 · 立柱 P1\n结构拆除全额返还；先放地板，再放墙面和屋顶。"}])
		for b in sim.state.buildings:
			if float(b.health)<100:
				rows.append({"label":"定位损坏构件 #%d · %s · %d%%"%[b.id,NAMES.get(b.kind,b.kind),b.health],"command":"locate_building","payload":b.id})
	for row: Dictionary in rows:
		var command := str(row.get("command",""))
		if command in ["unload","refuel","vehicle_repair","rest","eat","heater","craft"]:
			var preview: Dictionary = sim.preview_base_action(command,row.get("payload"))
			if command in ["unload","refuel","vehicle_repair"] and truck.position.length()>70.0:
				preview={"ok":false,"message":"先把工程车开回基地。"}
			if command in ["unload","refuel","vehicle_repair"] and not sim.vehicle_owned():preview={"ok":false,"message":"先去近郊找到并修复主车。"}
			row["disabled"]=not bool(preview.ok)
			row["reason"]="" if preview.ok else str(preview.message)
	hud.show_panel("base","养护站  /  "+{"service":"整备","upgrades":"升级","build":"建设","facilities":"设施","expeditions":"回收计划"}.get(page,"建设"),_stock_text(),rows)
	hud.modal.set_meta("page",page)

func _sync_caravan(snap:bool=false)->void:
	if not is_instance_valid(caravan_visual):return
	caravan_visual.sync(sim.state.caravan,snap)

func _caravan_near(id:int)->bool:
	var car:Dictionary=CaravanModel.get_car(sim.state.caravan,id)
	if car.is_empty():return false
	if driving:return bool(car.attached)
	var inside:Dictionary=caravan_visual.inside_car(player.position)
	if int(inside.get("car_id",0))==id:return true
	return player.position.distance_to(caravan_visual.entry_position(id,0))<7.0

func _caravan_editable()->bool:
	return _at_base() and Vector2(truck.position.x,truck.position.z).length()<65.0 and absf(speed)<0.15 and busy.is_empty()

func _show_caravan(id:int=0,floor_index:int=0,slot_index:int=-1)->void:
	if not started or build_mode or not busy.is_empty():return
	if not sim.vehicle_owned():hud.toast("先徒步取得工具、修复主车，再考虑车厢。");return
	if not _at_base() and not driving and player.position.distance_to(truck.position)>7.0 and caravan_visual.nearest_interaction(player.position,7.0).is_empty() and caravan_visual.inside_car(player.position).is_empty():
		hud.toast("靠近主车或车厢，再按 V 管理车组。")
		return
	var cars:Array=sim.state.caravan.cars
	var car:Dictionary=CaravanModel.get_car(sim.state.caravan,id)
	if car.is_empty() and not cars.is_empty():car=cars[0];id=int(car.id)
	if not car.is_empty():floor_index=clampi(floor_index,-1,int(car.floors)-1)
	caravan_selection={"id":id,"floor":floor_index,"slot":slot_index}
	var chain:Array[String]=[]
	for linked:Dictionary in CaravanModel.attached_cars(sim.state.caravan):chain.append("%02d号（%d层）"%[linked.id,linked.floors])
	var catalog:Array=[]
	for kind in CaravanModel.FURNITURE:
		var spec:Dictionary=CaravanModel.FURNITURE[kind]
		if bool(spec.exterior)!=(floor_index<0):continue
		catalog.append({"kind":kind,"label":spec.label,"cost":CaravanModel.cost_text(spec.cost)})
	_open_cursor()
	hud.show_panel("caravan","工程车组  /  编组与布置","",[])
	var dimensions=Vector2(minf(1160,hud.root.size.x-40),minf(700,hud.root.size.y-40))
	hud.place(hud.modal,Control.PRESET_CENTER,-dimensions*.5,dimensions)
	hud.modal_text.hide()
	var view=CaravanView.new()
	hud.modal_rows.add_child(view)
	view.configure({"legacy":sim.state.progression.legacy,"workshop":sim.state.upgrades.workshop,"cars":cars,"car":car,"id":id,"floor":floor_index,"slot":slot_index,"chain":" → ".join(chain) if not chain.is_empty() else "尚未挂接车厢","status":_stock_text()+"  ·  货舱 %.0f / %.0f kg"%[sim.cargo_weight(),sim.cargo_capacity()],"claimed":sim.state.caravan.starter_claimed,"editable":_caravan_editable(),"near":_caravan_near(id) and absf(speed)<0.15,"catalog":catalog,"descriptions":{"bed":"消耗1份补给，小睡两分钟恢复精力。野外仍会受寒，不恢复生命。","locker":"随车时共享货舱容量增加20kg；货物继续由背包统一管理。","rack":"随车时共享货舱容量增加15kg。","desk":"可自由布置的旅行书桌，目前没有加工功能。","lamp":"舱内照明装饰，不提供供暖。","awning":"展开后提供车侧遮棚，收起后随车保存。"}})
	view.action.connect(_on_action)

func _caravan_command(payload:Dictionary)->void:
	if not started or build_mode:return
	var command=str(payload.get("command",""))
	var id=int(payload.get("id",0))
	if not busy.is_empty() or absf(speed)>0.15:
		hud.toast("请先停车并结束当前作业。")
		return
	if command in ["deploy","rest"]:
		if not _caravan_near(id):hud.toast("请靠近这节车厢。");return
	else:
		if not _caravan_editable():hud.toast("玩家和主车都回到基地，停稳后再改装编组。");return
	if caravan_visual.transitioning():hud.toast("等待车厢完成收展后再操作。");return
	if command=="rest":
		var inside:Dictionary=caravan_visual.inside_car(player.position)
		if driving or int(inside.get("car_id",0))!=id: hud.toast("进入装有床铺的车厢后再休息。");return
	if command=="deploy" and bool(payload.get("value",false)):
		var error:String=caravan_visual.can_deploy(id)
		if not error.is_empty():hud.toast(error);return
	sim.state.at_base=_at_base()
	# Preview the complete transaction before any world geometry or cost changes.
	var preview=Simulation.new()
	preview.state=sim.state.duplicate(true)
	var result:Dictionary=preview.caravan_action(command,payload)
	if not result.ok:_result(result);return
	if command in ["claim","add","floor","attach","detach","forward","backward"] or (command in ["place","move"] and int(payload.get("floor",0))<0):
		var error:String=caravan_visual.can_configure(preview.state.caravan)
		if not error.is_empty():hud.toast(error);return
	var occupant:Dictionary=caravan_visual.inside_car(player.position) if not driving else {}
	result=sim.caravan_action(command,payload)
	_result(result)
	if not result.ok:return
	_sync_caravan(command in ["claim","add","attach","detach","forward","backward"])
	if command=="deploy":
		if not occupant.is_empty():
			player.position=caravan_visual.entry_position(int(occupant.car_id),int(occupant.floor))
			player.velocity=Vector3.ZERO
			player.reset_physics_interpolation()
		_close_panel()
		return
	if not occupant.is_empty() and command not in ["deploy","rest"]:
		player.position=caravan_visual.entry_position(int(occupant.car_id),int(occupant.floor))
		player.velocity=Vector3.ZERO
		player.reset_physics_interpolation()
	if sim.state.stats.health<=0:_close_panel();_emergency_return();return
	if command in ["claim","add"]:id=int(sim.state.caravan.next_id)-1
	_show_caravan(id,int(caravan_selection.floor),int(caravan_selection.slot))

func _caravan_travel(id:int,floor_index:int)->bool:
	var car:Dictionary=CaravanModel.get_car(sim.state.caravan,id)
	if car.is_empty() or floor_index<0 or floor_index>=int(car.floors):return false
	if driving or absf(speed)>0.15 or not busy.is_empty() or not _caravan_near(id):
		hud.toast("停车下车，靠近车厢入口后再进入。")
		return false
	if caravan_visual.transitioning():hud.toast("等待收展完成后再通行。");return false
	var destination:Vector3=caravan_visual.entry_position(id,floor_index)
	if not caravan_visual.standing_clear(destination):hud.toast("入口被阻挡，暂时无法通行。");return false
	_close_panel()
	player.position=destination
	player.velocity=Vector3.ZERO
	yaw=caravan_visual.cars[id].body.global_rotation.y
	pitch=-0.06
	player.reset_physics_interpolation()
	hud.toast("%02d号车厢 · %d层。V 布置，走到升降台按 E 换层。"%[id,floor_index+1])
	return true

func _caravan_exit(id:int)->bool:
	if driving or absf(speed)>0.15 or not _caravan_near(id):return false
	var destination:Vector3=caravan_visual.exit_position(id)
	if not destination.is_finite():hud.toast("车外没有安全落脚处，请从另一侧或相邻车厢离开。");return false
	_close_panel()
	player.position=destination
	player.velocity=Vector3.ZERO
	player.reset_physics_interpolation()
	return true

func _show_loot(site:String,node_id:String="")->void:
	if not sim.state.sites.has(site):return
	if not node_id.is_empty() and not _node_accessible(node_id):
		hud.toast("请走到物资旁边，隔着墙无法回收。")
		return
	_open_cursor()
	var info:Dictionary=sim.state.sites[site]
	var rows:Array=[]
	var spec:Dictionary={}
	for item in sim.balance.outings:
		if item.id==site:spec=item
	if node_id.is_empty():
		rows.append({"text":"这里是车辆装卸区。进建筑寻找设备和分类物资；可先标记要找的位置。"})
		for suffix in ["unique","parts","supply"]:
			var id=site+"_"+suffix
			var station:Dictionary=salvage_points[id]
			var note="已搬走" if info.unique_taken else "已拆卸 · 可装车" if sim.site_prepared(site) else "待拆卸"
			if suffix!="unique":
				var count=0
				for resource in station.resources:count+=int(info.remaining[resource])
				note="已取空" if count==0 else "还有物资"
				var active_plan:Dictionary=sim.state.get("salvage_plan",{})
				if suffix=="parts" and active_plan.get("phase","")=="assigned" and active_plan.get("site","")==site:note="本次回收计划作业点"
			rows.append({"label":"标记 "+str(station.title)+"  /  "+note,"command":"mark_salvage","payload":id})
		hud.show_panel("loot",{"A":"近镇仓库","B":"山坡维修站","C":"旧工业场"}[site]+" · 装卸区","车辆停在这里18米范围内即可从库内装车。",rows)
		return
	var station:Dictionary=salvage_points[node_id]
	var parked=truck.position.distance_to(interact_points[site])<=18.0
	var room=maxf(0,sim.cargo_capacity()-sim.cargo_weight())
	if station.unique and not info.unique_taken:
		var unique_name=Simulation.LABELS[spec.unique.id]
		if not sim.site_prepared(site):
			rows.append({"heading":"先解除设备固定"})
			rows.append({"text":"准备完成后会保留进度，随时可以离开或回家；装车仍需足够载重。"})
			rows.append({"label":str(station.prepare_label)+" · %d秒"%int(station.prepare_seconds),"command":"prepare_site","payload":node_id})
		else:
			var note="手动坡板 · 3分钟" if site=="C" and not sim.state.upgrades.G2 else "吊臂装卸 · 12秒" if site=="C" else "固定到货舱 · 8秒"
			rows.append({"text":"固定件已解除，可以装车。"})
			rows.append({"label":"装载 %s · %d kg  /  %s"%[unique_name,spec.unique.kg,note],"command":"load_item","payload":{"site":site,"node":node_id,"resource":"unique","amount":1},"disabled":not parked or room<float(spec.unique.kg)})
			if not parked:rows.append({"text":"请把工程车停到装卸区 18 米内，再开始装车。"})
			elif room<float(spec.unique.kg):rows.append({"text":"设备需要 %.0f kg 空位，目前仅 %.1f kg；请先回家卸货。"%[float(spec.unique.kg),room]})
	elif station.unique:rows.append({"text":"设备已经搬走，固定底座留在原处。不会重复刷新。"})
	for key in station.resources:
		var amount=int(info.remaining[key])
		if amount>0:
			var per=float(sim.balance.resources[key].kg)
			var fit=mini(amount,int(floor(room/per)))
			rows.append({"label":"装载 %s × %d  /  %.1f kg · 原地剩余 %d"%[NAMES[key],fit,per*fit,amount],"command":"load_item","payload":{"site":site,"node":node_id,"resource":key,"amount":fit},"disabled":not parked or fit<=0})
	var plan:Dictionary=sim.state.get("salvage_plan",{})
	if node_id==site+"_parts" and plan.get("site","")==site and plan.get("phase","")=="assigned":
		var offer:Dictionary=sim.salvage_offer(site)
		rows.append({"heading":"本次计划 · "+str(offer.title)})
		rows.append({"text":"打包内容：%s\n整包 %.0f kg，完成后装进车辆，返家卸货才入库。"%[_salvage_contents(offer.reward),float(offer.weight)]})
		rows.append({"label":"整理并装车 · %.0f 秒"%float(offer.seconds),"command":"plan_work","payload":node_id,"disabled":not parked or room<float(offer.weight)})
		if room<float(offer.weight):rows.append({"text":"货舱空位不足，先回家卸货；回收计划会保留。"})
	if not station.unique:
		if not parked:rows.append({"text":"请把工程车停到装卸区 18 米内；这里的物资会一直保留。"})
		elif room<0.5:rows.append({"text":"货舱已接近满载，先回家卸货再继续回收。"})
	if rows.is_empty():rows.append({"text":"这处物资已经取空，空容器留在原地。"})
	rows.append({"text":"只取货舱能装下的部分；剩余留在这里。作业可随时取消，菜单内暂停生存消耗。"})
	hud.show_panel("loot",station.title,"载货 %.1f / %.0f kg  ·  车辆距装卸区 %.0f m"%[sim.cargo_weight(),sim.cargo_capacity(),truck.position.distance_to(interact_points[site])],rows)

func _start_salvage_plan(node_id:String)->void:
	if not busy.is_empty() or not _node_accessible(node_id):return
	var plan:Dictionary=sim.state.get("salvage_plan",{})
	if plan.is_empty() or plan.get("phase","")!="assigned" or node_id!=str(plan.site)+"_parts":return
	var site=str(plan.site)
	var offer:Dictionary=sim.salvage_offer(site)
	if not bool(offer.ok):return
	if truck.position.distance_to(interact_points[site])>18:
		hud.toast("请把工程车停到装卸点18米以内。")
		return
	if sim.cargo_weight()+float(offer.weight)>sim.cargo_capacity():
		hud.toast("回收包需要 %.0f kg 空位，请先卸货。"%float(offer.weight))
		return
	busy={"kind":"salvage_plan","node":node_id,"site":site,"remaining":float(offer.seconds),"total":float(offer.seconds),"origin":player.position}
	_close_panel()
	deployed=true
	hud.toast("开始整理回收包。Esc或离开现场可取消；完成后再装车。")

func _start_preparing(node_id:String)->void:
	if not busy.is_empty() or not _node_accessible(node_id):return
	var station:Dictionary=salvage_points[node_id]
	if not station.unique:return
	if sim.site_prepared(station.site):
		_show_loot(station.site,node_id)
		return
	busy={"kind":"prepare","node":node_id,"site":station.site,"remaining":float(station.prepare_seconds),"total":float(station.prepare_seconds),"origin":player.position}
	_close_panel()
	hud.toast(station.prepare_label+"。Esc 可取消，完成后保留准备进度。")

func _show_unload_receipt(receipt:Dictionary)->void:
	last_receipt=receipt.duplicate(true)
	var rows:Array=[]
	for key in ["S","M","E","P"]:
		if int(receipt.materials.get(key,0))>0:rows.append({"text":NAMES[key]+"  +%d"%int(receipt.materials[key])})
	if float(receipt.F)>0:rows.append({"text":"基地燃料  +%.1f"%float(receipt.F)})
	for unique in receipt.unique:rows.append({"heading":"设备入库 · "+str(Simulation.LABELS.get(unique,unique))})
	if receipt.has("salvage"):
		rows.append({"heading":"回收计划 #%d 已完成 · %s"%[int(receipt.salvage.id),str(receipt.salvage.title)]})
		rows.append({"text":"回收包已拆封，材料计入上面的入库清单。可以安排下一趟。"})
	if rows.is_empty():
		_show_base()
		return
	rows.append({"label":"安排下一次回收","command":"base","payload":"expeditions"})
	rows.append({"label":"查看现在能安装的升级","command":"base","payload":"upgrades"})
	rows.append({"label":"补给与整备","command":"base","payload":"service"})
	rows.append({"label":"继续自由建设","command":"build"})
	hud.show_panel("receipt","物资已带回家","货物已从车辆转入基地库存。\n"+_stock_text(),rows)

func _on_action(command:String,payload:Variant)->void:
	if command=="opening":
		if payload is Dictionary:_opening_action(payload)
		return
	if command=="inventory_storage":
		opening_flow.storage=str(payload)
		_show_inventory()
		return
	match command:
		"caravan_select":
			if payload is Dictionary:_show_caravan(int(payload.get("id",0)),int(payload.get("floor",0)),int(payload.get("slot",-1)))
		"caravan_cmd":
			if payload is Dictionary:_caravan_command(payload)
		"caravan_enter":
			if payload is Dictionary:_caravan_travel(int(payload.get("id",0)),int(payload.get("floor",0)))
		"plan_select","plan_cancel":
			if not _at_base():return
			sim.state.at_base=true
			var result:Dictionary=sim.select_salvage_plan(str(payload)) if command=="plan_select" else sim.cancel_salvage_plan()
			_result(result)
			if result.ok:
				navigation_target=""
				salvage_target=str(payload)+"_parts" if command=="plan_select" else ""
			_show_base("expeditions")
		"plan_track":
			navigation_target=""
			var plan:Dictionary=sim.state.get("salvage_plan",{})
			salvage_target=str(plan.site)+"_parts" if plan.get("phase","")=="assigned" else ""
			_close_panel()
			_update_waypoint()
		"plan_work":_start_salvage_plan(str(payload))
		"facility_build":
			var kind=str(payload)
			if kind not in FACILITY_KINDS:return
			if sim.has_facility(kind):hud.toast("这类设施已经建好，可从基地设施列表定位。");return
			if not sim.can_afford_facility(kind):hud.toast("建造材料不足："+("废金属 4 · 建材 4" if kind=="fuel_rack" else "废金属 4 · 机械件 1 · 建材 4"));return
			_begin_build(kind)
			if build_mode and build_kind==kind:pending_facility=true
		"facility_locate":
			var kind=str(payload)
			if not sim.has_facility(kind):return
			_begin_build("floor")
			if build_mode:
				var cell=sim.state.facilities[kind].cell
				build_target=Vector3(float(cell[0])*2,0,float(cell[1])*2)
				hud.toast("已定位"+NAMES[kind]+"，退出建造后到设施正面 E 使用。")
		"facility_remove_confirm":
			if not _at_base() or not sim.has_facility(str(payload)):return
			hud.show_panel("confirm","拆除"+NAMES[str(payload)]+"？","返还该设施的全部建造材料，已经用掉的服务费用不会返还。",[{"label":"确认拆除并返料","command":"facility_remove","payload":payload},{"label":"保留设施","command":"base","payload":"facilities"}])
		"facility_remove":
			if not _at_base():return
			sim.state.at_base=true
			_result(sim.remove_facility(str(payload)))
			_sync_buildings()
			_show_base("facilities")
		"facility_work":
			if payload is Dictionary:_start_facility_work(str(payload.get("kind","")),str(payload.get("system","")))
		"portable_refuel":
			if not driving and player.position.distance_to(truck.position)>6.0:
				hud.toast("请靠近工程车再使用随车燃料。")
				return
			var result=sim.refuel_portable(20)
			_result(result)
			_show_inventory()
		"navigate":
			if (str(payload) in ["base","A","B","C","recovery","cache"] or str(payload).begins_with("opening_")) and world.locations.has(str(payload)):
				navigation_target=str(payload)
				salvage_target=""
				_close_panel()
				_update_waypoint()
				hud.toast("目的地已标记。地图显示真实道路，方向提示为直线距离。")
		"mark_salvage":
			if salvage_points.has(str(payload)):
				salvage_target=str(payload)
				navigation_target=str(salvage_points[salvage_target].site)
				_close_panel()
				_update_waypoint()
		"prepare_site":_start_preparing(str(payload))
		"mouse_release":_emergency_mouse_release()
		"hud_disclosure":_sync_pointer_policy(false)
		"toggle_look_mode":
			if remote_preview:
				hud.toast("限时远程预览保持自由光标，不捕获鼠标。")
				return
			remote_look=not remote_look
			_open_cursor()
			_show_settings()
		"close":_close_panel()
		"new":_new_game()
		"new_confirm":
			hud.show_panel("confirm","重新开始旅程？","这会从头开始。原进度会在下一次保存时被替换。\n想接着之前的进度玩，请选择取消，再点「继续旅程」。" if not started else "这会结束当前旅程并从头开始。\n原进度会在下一次保存时被替换。",[{"label":"确认重新开始","command":"new"},{"label":"取消，保留当前旅程","command":"pause" if started else "title"}])
		"title":_show_title()
		"pause":_show_pause()
		"settings":_show_settings()
		"help":_show_help()
		"toggle_vsync":
			var enabled=DisplayServer.window_get_vsync_mode()!=DisplayServer.VSYNC_DISABLED
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED if enabled else DisplayServer.VSYNC_ENABLED)
			_show_settings()
		"toggle_aa":
			get_viewport().msaa_3d=Viewport.MSAA_DISABLED if get_viewport().msaa_3d==Viewport.MSAA_2X else Viewport.MSAA_2X
			_show_settings()
		"toggle_sensitivity":
			mouse_sensitivity=0.65 if mouse_sensitivity==1.0 else 1.0
			_show_settings()
		"save":_save(true)
		"load":_load()
		"quit":
			_request_quit()
		"quit_without_save":get_tree().quit()
		"base":_show_base(str(payload) if payload!=null else "service")
		"unload","refuel","vehicle_repair":
			if not sim.vehicle_owned():hud.toast("先取得主车；背包材料请使用「存放背包材料」。");return
			if truck.position.length()>70:
				hud.toast("先把车辆开回基地，不能远程卸货或整备。")
				return
			var result:Dictionary
			if command=="unload":result=sim.unload()
			elif command=="refuel":result=sim.refuel(20)
			else:result=sim.repair_vehicle()
			_result(result)
			if command=="unload" and result.ok and result.has("receipt"):
				navigation_target=""
				salvage_target=""
				_show_unload_receipt(result.receipt)
			else:_show_base()
		"rest":
			_result(sim.rest())
			_show_base()
		"heater":
			_result(sim.refuel_heater())
			_show_base()
		"eat":
			_result(sim.eat())
			if hud.modal_kind=="inventory":_show_inventory()
			elif hud.modal_kind=="base":_show_base()
		"repair":
			if driving or player.position.distance_to(truck.position)<6:_result(sim.emergency_repair())
			else:hud.toast("请先靠近车辆再使用修理包。")
			if hud.modal_kind=="inventory":_show_inventory()
		"craft":
			if str(payload)=="workshop" and sim.can_afford("workshop"):
				_begin_build("workshop")
				if build_mode and build_kind=="workshop":pending_facility=true
			else:
				_result(sim.craft(str(payload)))
				_sync_buildings()
				_show_base("upgrades")
		"build":_begin_build("floor")
		"build_kind":
			if not pending_facility:build_kind=str(payload);_update_build_preview()
		"build_end":_end_build()
		"repair_buildings_confirm":
			var metal=0
			var panels=0
			for b in sim.state.buildings:
				if float(b.health)<100:
					panels+=1
					if b.kind in ["floor","door"]:metal+=1
			hud.show_panel("confirm","集中维修报价","维修全部受损建筑：建材 P%d、废金属 S%d。健康构件不收费。"%[panels,metal],[{"label":"确认维修","command":"repair_buildings"},{"label":"返回","command":"base","payload":"build"}])
		"repair_buildings":
			_result(sim.repair_all());_sync_buildings();_show_base("build")
		"locate_building":
			for b in sim.state.buildings:
				if int(b.id)==int(payload):
					_begin_build("floor")
					build_target=Vector3(float(b.cell[0])*2,0,float(b.cell[1])*2)
					hud.toast("已定位构件 #%d；可在工作台集中维修。"%int(payload))
					break
		"load_item":_start_loading(payload)
		"retreat_confirm":
			hud.show_panel("confirm","应急撤回","人和车返回基地；车载货物留在当前区域的回收标记。" if sim.vehicle_owned() else "步行撤回住所，随身物资和已安装部件保留，故障车仍留在工地。",[{"label":"确认撤回","command":"retreat"},{"label":"取消","command":"pause"}])
		"retreat":_emergency_return();_close_panel()

func _facility_conflict(kind:String,cell:Vector2i)->String:
	for data in sim.state.get("facilities",{}).values():
		var other=Vector2i(int(data.cell[0]),int(data.cell[1]))
		if kind=="post" and cell==other:return "这个位置已有基地设施，不能再放立柱。"
		if kind=="workshop" and Vector2(cell-other).length()*2.0<2.0:return "精密工坊与已有基地设施距离不足。"
	return ""

func _facility_placement_error(kind:String,cell:Vector2i,rotation:int)->String:
	var error:String=sim.facility_placement_error(kind,cell,rotation)
	if not error.is_empty():return error
	var center=Vector3(float(cell.x)*2,0.85,float(cell.y)*2)
	if Vector2(center.x-truck.position.x,center.z-truck.position.z).length()<3.2:return "车辆占用了设施位置，请先移开。"
	if Vector2(center.x-player.position.x,center.z-player.position.z).length()<1.1:return "人物占用了设施位置，请先移开。"
	var box=BoxShape3D.new()
	box.size=Vector3(1.8,1.1,1.4)
	var query=PhysicsShapeQueryParameters3D.new()
	query.shape=box
	query.margin=0.005
	query.transform=Transform3D(Basis(Vector3.UP,float(rotation)*PI/2),center)
	if not get_world_3d().direct_space_state.intersect_shape(query,1).is_empty():return "设施位置有障碍物，换一格或旋转后放置。"
	return ""

func _facility_accessible(kind:String,max_distance:float=4.0)->bool:
	if driving or not _at_base() or not facility_nodes.has(kind) or not sim.has_facility(kind):return false
	var point:Vector3=interact_points.get("facility:"+kind,Vector3.INF)
	if player.position.distance_to(point)>max_distance:return false
	var query=PhysicsRayQueryParameters3D.create(player.position+Vector3(0,1.5,0),point)
	query.exclude=[player.get_rid(),truck.get_rid()]
	return get_world_3d().direct_space_state.intersect_ray(query).is_empty()

func _facility_vehicle_near(kind:String)->bool:
	if not facility_nodes.has(kind) or truck.position.length()>70:return false
	return truck.position.distance_to(facility_nodes[kind].global_position)<12.0

func _show_facility(kind:String)->void:
	if not _facility_accessible(kind):
		hud.toast("请走到设施正面，隔着墙无法使用。")
		return
	_open_cursor()
	var nearby=_facility_vehicle_near(kind)
	var rows:Array=[]
	if kind=="fuel_rack":
		rows.append({"text":"把基地燃料装入工程车货舱。20点燃料占5kg；会按库存和剩余载重取能装下的部分。"})
		rows.append({"label":"装填备用燃料 · 最多20点 / 8秒","command":"facility_work","payload":{"kind":kind},"disabled":not nearby or sim.state.base_fuel<=0 or sim.cargo_weight()>=sim.cargo_capacity()})
		rows.append({"text":"途中打开 Tab 行装，靠近车辆使用随车燃料。返家卸货会把未用的燃料归还基地。"})
	else:
		rows.append({"text":"每次消耗废金属1、基地燃料1，为指定系统恢复25点，最高80。完整维修仍可在工作台恢复到100。"})
		for system in SYSTEM_NAMES:
			rows.append({"label":"养护%s · 当前%d / 100 · 8秒"%[SYSTEM_NAMES[system],roundi(sim.state.vehicle[system])],"command":"facility_work","payload":{"kind":kind,"system":system},"disabled":not nearby or sim.state.vehicle[system]>=80 or sim.state.materials.S<1 or sim.state.base_fuel<1})
	rows.append({"text":("工程车已停在附近。" if nearby else "先把工程车停到设施12米内。")+"作业可按Esc取消，完成后才扣费用。"})
	rows.append({"label":"打开基地设施列表","command":"base","payload":"facilities"})
	hud.show_panel("facility",NAMES[kind],"基地燃料 %.1f · 随车燃料 %.1f · 载货 %.1f / %.0f kg"%[sim.state.base_fuel,sim.state.cargo.F,sim.cargo_weight(),sim.cargo_capacity()],rows)

func _start_facility_work(kind:String,service:String="")->void:
	if not busy.is_empty() or kind not in FACILITY_KINDS or not _facility_accessible(kind):return
	if not _facility_vehicle_near(kind):hud.toast("把工程车停到设施12米内再开始。");return
	if kind=="fuel_rack":
		if sim.state.base_fuel<=0 or sim.cargo_weight()>=sim.cargo_capacity():hud.toast("基地燃料不足或货舱已满。");return
	else:
		if not SYSTEM_NAMES.has(service):return
		if sim.state.vehicle[service]>=80: hud.toast("这个系统已达到养护上限80，无需收费养护。");return
		if sim.state.materials.S<1 or sim.state.base_fuel<1: hud.toast("养护需要废金属1和基地燃料1。");return
	busy={"kind":"facility","facility_id":kind,"system":service,"remaining":8.0,"total":8.0,"origin":player.position}
	_close_panel()
	hud.prompt.text=""
	hud.toast("开始作业。Esc取消；完成时才转移燃料或支付养护费用。")

func _result(result:Dictionary)->void:
	hud.toast(str(result.get("message","操作完成")))

func _start_loading(payload:Dictionary)->void:
	if not busy.is_empty():return
	if not sim.vehicle_owned():hud.toast("这些大宗物资要等修好主车后装运。");return
	var site=str(payload.get("site",""))
	var resource=str(payload.get("resource",""))
	if not sim.state.sites.has(site) or resource not in ["unique","S","M","E","P","F"]:return
	var node_id=str(payload.get("node",_node_for_resource(site,resource)))
	if node_id!=_node_for_resource(site,resource) or not _node_accessible(node_id):
		hud.toast("请走到对应物资旁，按 E 查看和装车。")
		return
	if resource=="unique" and (not sim.site_prepared(site) or sim.state.sites[site].unique_taken):
		hud.toast("设备需要先解除固定；已搬走的设备不会再出现。")
		return
	if truck.position.distance_to(interact_points[site])>18:
		hud.toast("先把工程车开到装卸点18米范围内。")
		return
	var amount=int(payload.get("amount",0))
	if amount<=0:return
	if resource!="unique":
		var per:float=sim.balance.resources[resource].kg
		amount=mini(amount,mini(int(sim.state.sites[site].remaining[resource]),int(floor((sim.cargo_capacity()-sim.cargo_weight())/per))))
		if amount<=0:hud.toast("货舱已经装满。可先回家卸货，剩余物资保留。");return
	else:
		var weights={"A":8.0,"B":18.0,"C":90.0}
		if sim.cargo_weight()+weights[site]>sim.cargo_capacity():hud.toast("装不下这件设备，请先腾出足够载重。");return
	var duration=3.0+float(amount)*0.12
	if resource=="unique":duration=8.0 if site!="C" else (12.0 if sim.state.upgrades.G2 else 180.0)
	busy={"kind":"load","node":node_id,"site":site,"resource":resource,"amount":amount,"remaining":duration,"total":duration,"origin":player.position}
	_close_panel()
	deployed=true
	hud.toast("开始装卸。可以观察周围，离开太远或按 Esc 会取消。")

func _update_work(delta:float)->void:
	if busy.is_empty():return
	if busy.kind=="opening":
		if not opening_flow.near(str(busy.key)) or driving:
			busy.clear()
			hud.set_progress(-1,"")
			hud.toast("已离开现场，作业取消；物品未消耗。")
			return
		busy.remaining-=delta
		hud.set_progress(1.0-float(busy.remaining)/float(busy.total),"正在处理 · %d秒"%ceili(float(busy.remaining)))
		if busy.remaining<=0.0:
			var work:Dictionary=busy.duplicate(true)
			busy.clear()
			hud.set_progress(-1,"")
			opening_flow.finish(work)
		return
	var station_lost=busy.has("node") and not _node_accessible(busy.node,5.0)
	var truck_lost=busy.kind in ["load","salvage_plan"] and truck.position.distance_to(interact_points[busy.site])>18
	if busy.kind=="facility":
		station_lost=not _facility_accessible(busy.facility_id,4.0)
		truck_lost=not _facility_vehicle_near(busy.facility_id)
	if driving or player.position.distance_to(busy.origin)>10 or station_lost or truck_lost:
		busy.clear()
		_restore_winch()
		expedition_sites.set_work("",-1.0,truck.global_transform)
		hud.set_progress(-1,"")
		hud.toast("已离开作业区域，当前作业取消；物资仍保留。")
		return
	busy.remaining-=delta
	var title="回收近郊物资"
	if busy.kind=="load":title="正在装载 "+("设备" if busy.resource=="unique" else NAMES[busy.resource])
	elif busy.kind=="salvage_plan":title="正在整理 "+str(sim.salvage_offer(str(busy.site)).title)+"包"
	elif busy.kind=="facility":
		title="装填随车备用燃料" if busy.facility_id=="fuel_rack" else "养护车辆 · "+str(SYSTEM_NAMES.get(busy.system,""))
		facility_nodes[busy.facility_id].set_work(1.0-clampf(float(busy.remaining)/float(busy.total),0,1))
	elif busy.kind=="prepare":title=salvage_points[busy.node].prepare_label
	elif busy.kind=="winch":
		title="绞盘牵引钢架"
		var ratio=1.0-clampf(float(busy.remaining)/float(busy.total),0,1)
		winch_gate.position=winch_home+winch_gate.transform.basis.x*5.0*ratio
		var a=truck.position-truck.transform.basis.z*2.2+Vector3(0,0.7,0)
		var b=winch_gate.position+Vector3(0,0.6,0)
		var direction=b-a
		winch_rope.position=(a+b)*0.5
		winch_rope.quaternion=Quaternion(Vector3.UP,direction.normalized())
		winch_rope.mesh.height=direction.length()
		winch_rope.show()
	if busy.has("node"):
		expedition_sites.set_work(busy.node,1.0-clampf(float(busy.remaining)/float(busy.total),0.0,1.0),truck.global_transform,busy.kind)
	hud.set_progress(1.0-float(busy.remaining)/float(busy.total),title+" · %d秒"%int(ceil(busy.remaining)))
	if busy.remaining<=0:
		var work=busy.duplicate()
		busy.clear()
		hud.set_progress(-1,"")
		if work.kind=="recovery":
			sim.state.recovery_pending=true
			hud.toast("应急物资已收好。走回养护站后自动入库。")
		elif work.kind=="salvage_plan":
			sim.state.at_base=_at_base()
			var result:Dictionary=sim.load_salvage_plan(str(work.site))
			_result(result)
			if result.ok:
				navigation_target=""
				salvage_target=""
				_show_inventory()
		elif work.kind=="facility":
			sim.state.at_base=_at_base()
			_result(sim.pack_fuel(20.0) if work.facility_id=="fuel_rack" else sim.service_vehicle(work.system))
			facility_nodes[work.facility_id].set_work(-1.0)
			_show_facility(work.facility_id)
		elif work.kind=="prepare":
			_result(sim.prepare_site(work.site))
			expedition_sites.refresh(sim.state)
			_show_loot(work.site,work.node)
		elif work.kind=="winch":
			sim.state["winch_cleared"]=true
			_restore_winch()
			hud.toast("钢架已拖开，捷径可以通行。")
		else:
			_result(sim.collect(work.site,work.resource,int(work.amount)))
			expedition_sites.refresh(sim.state)
			if work.resource=="unique":
				salvage_target=""
				navigation_target="base"
			_show_loot(work.site,work.node)
		expedition_sites.set_work("",-1.0,truck.global_transform)

func _begin_build(kind:String)->void:
	if not busy.is_empty():
		hud.toast("当前作业尚未结束。完成作业或按 Esc 取消后再进入建造。")
		return
	if not _at_base():
		hud.toast("首轮建造区域在养护站周围，先回基地。")
		return
	if driving and not _exit_vehicle():return
	sim.state.at_base=true
	build_mode=true
	_close_panel()
	build_kind=kind
	build_target=Vector3(25,0,0)
	build_rotation=0
	_open_cursor()
	hud.show_build(true,NAMES.get(kind,kind),build_rotation)
	_update_build_preview()

func _end_build()->void:
	build_mode=false
	pending_facility=false
	ghost.hide()
	hud.show_build(false)
	_sync_pointer_policy()
	_save(false)

func _move_build_camera(delta:float)->void:
	var x=float(_key_down(KEY_D))-float(_key_down(KEY_A))
	var z=float(_key_down(KEY_S))-float(_key_down(KEY_W))
	build_target+=Vector3(x,0,z)*delta*20
	build_target.x=clampf(build_target.x,-25,65)
	build_target.z=clampf(build_target.z,-45,45)

func _update_build_preview()->void:
	if not build_mode:return
	var mouse=get_viewport().get_mouse_position()
	var origin=camera.project_ray_origin(mouse)
	var dir=camera.project_ray_normal(mouse)
	if absf(dir.y)<0.001:return
	var point=origin+dir*(-origin.y/dir.y)
	build_cell=Vector2i(roundi(point.x/2),roundi(point.z/2))
	var p=Vector3(build_cell.x*2,0,build_cell.y*2)
	build_valid=p.x>=10 and p.x<=50 and absf(p.z)<=24
	if build_kind not in ["floor","remove","workshop"] and build_kind not in FACILITY_KINDS:
		var has_floor=false
		for b in sim.state.buildings:
			if b.kind=="floor" and int(b.cell[0])==build_cell.x and int(b.cell[1])==build_cell.y:has_floor=true
		build_valid=build_valid and has_floor
	if build_kind=="workshop":build_valid=build_valid or (p.x>=-6 and p.x<=0 and p.z<=-2 and p.z>=-8)
	if build_kind in FACILITY_KINDS:build_valid=_facility_placement_error(build_kind,build_cell,build_rotation).is_empty() and sim.can_afford_facility(build_kind)
	elif build_kind!="remove":build_valid=build_valid and _facility_conflict(build_kind,build_cell).is_empty()
	if Simulation.PART_COSTS.has(build_kind):build_valid=build_valid and sim.build_piece_error(build_kind,build_cell,build_rotation).is_empty()
	var mesh=BoxMesh.new()
	mesh.size=Vector3(1.96,0.2,1.96)
	if build_kind in ["wall","door"]:mesh.size=Vector3(2,2.6,0.16)
	elif build_kind=="post":mesh.size=Vector3(0.18,2.6,0.18)
	elif build_kind=="workshop":mesh.size=Vector3(1.8,1.4,1)
	elif build_kind in FACILITY_KINDS:mesh.size=Vector3(1.8,1.1,1.4)
	ghost.mesh=mesh
	ghost.position=p+Vector3(0,0.2,0)
	ghost.rotation.y=build_rotation*PI/2
	if build_kind in ["wall","door"]:
		ghost.position+=Basis(Vector3.UP,ghost.rotation.y)*Vector3(0,1.4,-1)
	elif build_kind=="post":ghost.position.y=1.6
	elif build_kind=="roof":ghost.position.y=3.0
	elif build_kind=="workshop":ghost.position.y=0.8
	elif build_kind in FACILITY_KINDS:ghost.position.y=0.85
	var material=StandardMaterial3D.new()
	material.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color=Color(0.38,0.85,0.66,0.45) if build_valid else Color(0.95,0.25,0.18,0.5)
	material.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	ghost.material_override=material
	ghost.visible=true
	hud.show_build(true,NAMES.get(build_kind,build_kind),build_rotation)

func _place_building()->void:
	if Simulation.PART_COSTS.has(build_kind):
		var error=sim.build_piece_error(build_kind,build_cell,build_rotation)
		if not error.is_empty():hud.toast(error);return
	if not build_valid:
		if build_kind in FACILITY_KINDS:
			var error=_facility_placement_error(build_kind,build_cell,build_rotation)
			hud.toast(error if not error.is_empty() else "建造材料不足，未扣库存。")
		else:hud.toast("红色位置不可建造，请检查地板、设施和障碍物。")
		return
	var location=Vector3(build_cell.x*2,0,build_cell.y*2)
	if build_kind!="remove" and (Vector2(location.x-truck.position.x,location.z-truck.position.z).length()<3.2 or Vector2(location.x-player.position.x,location.z-player.position.z).length()<1.1):
		hud.toast("人物或车辆占用了这里，先移开再建造。")
		return
	sim.state.at_base=true
	if build_kind in FACILITY_KINDS:
		var error=_facility_placement_error(build_kind,build_cell,build_rotation)
		if not error.is_empty():hud.toast(error);return
		var result=sim.build_facility(build_kind,build_cell,build_rotation)
		_result(result)
		if result.ok:
			_sync_buildings()
			_end_build()
		return
	elif build_kind!="remove":
		var conflict=_facility_conflict(build_kind,build_cell)
		if not conflict.is_empty():hud.toast(conflict);return
	if build_kind=="remove":
		for i in range(sim.state.buildings.size()-1,-1,-1):
			var b=sim.state.buildings[i]
			if int(b.cell[0])==build_cell.x and int(b.cell[1])==build_cell.y:
				_result(sim.remove_piece(int(b.id)))
				_sync_buildings()
				return
		hud.toast("这里没有玩家建造的构件。")
	elif build_kind=="workshop":
		var result=sim.craft("workshop")
		if result.ok:
			sim.state["workshop_position"]=[build_cell.x*2,0,build_cell.y*2]
			_sync_buildings()
			_end_build()
		_result(result)
	else:
		_result(sim.build_piece(build_kind,build_cell,build_rotation))
		_sync_buildings()

func _sync_buildings()->void:
	for kind in facility_nodes:interact_points.erase("facility:"+str(kind))
	facility_nodes.clear()
	for child in structure_root.get_children():
		structure_root.remove_child(child)
		child.queue_free()
	for b in sim.state.buildings:
		var part=Node3D.new()
		part.set_meta("building_id",int(b.id))
		structure_root.add_child(part)
		part.position=Vector3(float(b.cell[0])*2,0,float(b.cell[1])*2)
		part.rotation.y=float(b.rotation)*PI/2
		var wood=Color("#8e7257") if float(b.health)>65 else Color("#694939")
		match b.kind:
			"floor":
				_make_box(part,Vector3(2,0.24,2),Vector3(0,0.12,0),wood,true)
				for z in range(6):_make_box(part,Vector3(1.96,0.02,0.028),Vector3(0,0.25,-0.8+z*0.32),Color("#4c443a"))
			"wall":
				_make_box(part,Vector3(2,2.65,0.16),Vector3(0,1.57,-1),wood,true)
				for y in range(8):_make_box(part,Vector3(2.02,0.025,0.19),Vector3(0,0.4+y*0.33,-1),Color("#665141"))
			"door":
				_make_box(part,Vector3(0.46,2.65,0.18),Vector3(-0.77,1.57,-1),wood,true)
				_make_box(part,Vector3(0.46,2.65,0.18),Vector3(0.77,1.57,-1),wood,true)
				_make_box(part,Vector3(1.08,0.45,0.18),Vector3(0,2.67,-1),wood,true)
			"roof":
				_make_box(part,Vector3(2.06,0.17,2.06),Vector3(0,3.0,0),Color("#434e52"),true)
				for x in range(5):_make_box(part,Vector3(0.03,0.04,2.06),Vector3(-0.8+x*0.4,3.1,0),Color("#687577"))
			"post":
				_make_box(part,Vector3(0.18,2.65,0.18),Vector3(0,1.57,0),wood,true)
		# Use the same physically scaled surfaces as the starter house. Geometry,
		# structure health, snapping and collision remain owned by construction.
		for visual in part.get_children():
			if visual is MeshInstance3D:
				var original=visual.material_override as StandardMaterial3D
				var trim=original and original.albedo_color in [Color("#4c443a"),Color("#665141"),Color("#687577")]
				var surface="steel" if trim and b.kind=="roof" else "roof" if b.kind=="roof" else "wood_dark" if trim or float(b.health)<=65 else "wood"
				visual.material_override=world.surface_material(surface)
	if sim.state.upgrades.workshop:
		var p=sim.state.get("workshop_position",[-4,0,-5])
		var facility=Node3D.new()
		structure_root.add_child(facility)
		facility.position=Vector3(p[0],p[1],p[2])
		_make_machine(facility,Vector3.ZERO)
	for kind in sim.state.get("facilities",{}):
		var data:Dictionary=sim.state.facilities[kind]
		var facility=FacilityVisual.new()
		facility.name=str(kind)
		facility.set_meta("facility_id",kind)
		structure_root.add_child(facility)
		facility.position=Vector3(float(data.cell[0])*2,0,float(data.cell[1])*2)
		facility.rotation.y=float(data.rotation)*PI/2
		facility.setup(kind,world)
		facility_nodes[kind]=facility
		interact_points["facility:"+kind]=facility.to_global(facility.interaction_offset())

func _save(show_message:bool)->bool:
	if load_scene_blocked:
		if show_message:hud.toast("车组位置尚未恢复，本次不会覆盖存档。")
		return false
	if verification or performance_mode:return true
	if remote_preview and save_path.is_empty():
		if show_message:hud.toast("此次预览不写入正式存档。")
		return true
	sim.state["session"]={"player":[player.position.x,player.position.y,player.position.z],"truck":[truck.position.x,truck.position.y,truck.position.z],"truck_yaw":truck.rotation.y,"yaw":yaw,"pitch":pitch,"driving":driving,"deployed":deployed}
	sim.state["session"]["settings"]={"sensitivity":mouse_sensitivity,"vsync":DisplayServer.window_get_vsync_mode()!=DisplayServer.VSYNC_DISABLED,"antialiasing":get_viewport().msaa_3d==Viewport.MSAA_2X}
	var occupant:Dictionary=caravan_visual.inside_car(player.position) if not driving else {}
	if not occupant.is_empty():sim.state.session["caravan_occupant"]={"id":int(occupant.car_id),"floor":int(occupant.floor)}
	sim.state.session["caravan_poses"]=caravan_visual.snapshot_poses()
	var ok=sim.save_game(save_path)
	if show_message:hud.toast("进度已保存。" if ok else "存档写入失败，原存档未被覆盖。")
	return ok

func _load()->void:
	if save_path.is_empty():return
	var previous={"state":sim.state.duplicate(true),"started":started,"player":player.global_transform,"truck":truck.global_transform,"yaw":yaw,"pitch":pitch,"driving":driving,"deployed":deployed,"deployment":deployment,"poses":caravan_visual.snapshot_poses(),"sensitivity":mouse_sensitivity,"vsync":DisplayServer.window_get_vsync_mode(),"aa":get_viewport().msaa_3d}
	if not sim.load_game(save_path):
		hud.toast("无法读取存档；如有有效备份会自动恢复。")
		return
	if is_instance_valid(title_scene):title_scene.exit()
	_reset_transient_vehicle_controls()
	var generation=load_generation
	started=false
	load_scene_blocked=true
	_open_cursor()
	hud.show_panel("loading","恢复旅程","正在恢复车组位置与布置……",[])
	build_mode=false
	weather_notice=""
	navigation_target=""
	salvage_target=""
	last_receipt.clear()
	pending_facility=false
	hud.show_build(false)
	hud.set_progress(-1,"")
	ghost.hide()
	var session:Dictionary=sim.state.get("session",{})
	var options=session.get("settings",{})
	if options is Dictionary:
		mouse_sensitivity=clampf(float(options.get("sensitivity",1.0)),0.5,1.5)
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if options.get("vsync",false) else DisplayServer.VSYNC_DISABLED)
		get_viewport().msaa_3d=Viewport.MSAA_2X if options.get("antialiasing",true) else Viewport.MSAA_DISABLED
	var p=session.get("player",[-3,0.4,18])
	var v=session.get("truck",[5,0.4,7])
	player.position=Vector3(float(p[0]),float(p[1]),float(p[2]))
	truck.position=Vector3(float(v[0]),float(v[1]),float(v[2]))
	truck.rotation.y=float(session.get("truck_yaw",0))
	yaw=float(session.get("yaw",-0.08))
	pitch=clampf(float(session.get("pitch",-0.06)),-1.35,1.3)
	driving=sim.vehicle_owned() and bool(session.get("driving",false))
	deployed=sim.vehicle_owned() and bool(session.get("deployed",false))
	if not sim.vehicle_owned():truck.global_transform=opening_sites.truck_transform()
	deployment=1.0 if deployed else 0.0
	player.collision_layer=0 if driving else 1
	player.collision_mask=0 if driving else 1
	player.velocity=Vector3.ZERO
	truck.velocity=Vector3.ZERO
	speed=0
	_reset_vehicle_grounding()
	player.reset_physics_interpolation()
	truck.reset_physics_interpolation()
	busy.clear()
	_sync_buildings()
	_restore_cache()
	_restore_winch()
	_sync_caravan(true)
	_sync_opening()
	var occupant:Dictionary=session.get("caravan_occupant",{})
	if not session.get("caravan_poses",[]).is_empty():
		await get_tree().physics_frame
		if generation!=load_generation:return
	if session.has("caravan_poses") and not caravan_visual.restore_poses(session.caravan_poses):
		await _rollback_caravan_load(previous,generation)
		return
	if not occupant.is_empty() and not driving:
		player.position=caravan_visual.entry_position(int(occupant.id),int(occupant.floor))
		player.reset_physics_interpolation()
	load_scene_blocked=false
	started=true
	_close_panel()
	hud.toast("旅程已恢复。")
	expedition_sites.refresh(sim.state)
	_resolve_loaded_equipment.call_deferred(load_generation)

func _rollback_caravan_load(previous:Dictionary,generation:int)->void:
	sim.state=previous.state
	truck.global_transform=previous.truck
	player.global_transform=previous.player
	yaw=previous.yaw;pitch=previous.pitch
	driving=previous.driving;deployed=previous.deployed;deployment=previous.deployment
	player.collision_layer=0 if driving else 1
	player.collision_mask=player.collision_layer
	player.reset_physics_interpolation();truck.reset_physics_interpolation()
	mouse_sensitivity=previous.sensitivity
	DisplayServer.window_set_vsync_mode(previous.vsync)
	get_viewport().msaa_3d=previous.aa
	_sync_buildings();_restore_cache();_restore_winch();_sync_caravan(true);_sync_opening()
	await get_tree().physics_frame
	if generation!=load_generation:return
	var restored:bool=caravan_visual.restore_poses(previous.poses)
	load_scene_blocked=not restored
	started=bool(previous.started) and restored
	expedition_sites.refresh(sim.state)
	if restored:
		if started:_show_pause()
		else:_show_title()
		hud.toast("存档中的车组位置与场景冲突，已保留当前旅程；存档和物资未改动。")
	else:
		hud.show_panel("load_error","车组位置无法恢复","已暂停并禁止保存，原存档未覆盖。可重试读取，或退出后检查存档。",[{"label":"重新读取","command":"load"},{"label":"退出，不保存","command":"quit_without_save"}])
		hud.modal_close.hide()

func _reset_transient_vehicle_controls()->void:
	load_generation+=1
	car_orbit=0.0
	car_pitch=-0.24
	steer=0.0
	compact_deployment=false
	bump_cooldown=0.0
	save_timer=0.0
	nearest=""
	car_visual.set_lights(false)
	car_visual.set_meta("lights_on",false)

func _actor_query(actor:CharacterBody3D,position:Vector3)->PhysicsShapeQueryParameters3D:
	var shape:CollisionShape3D=actor.get_child(0)
	var query=PhysicsShapeQueryParameters3D.new()
	query.shape=shape.shape
	query.transform=Transform3D(actor.global_basis,position)*shape.transform
	query.exclude=[actor.get_rid()]
	if driving:query.exclude.append(player.get_rid())
	query.margin=0.015
	return query

func _resolve_loaded_equipment(generation:int)->void:
	# Let deferred resource removal and PhysicsServer transforms settle first.
	await get_tree().physics_frame
	if generation!=load_generation or not started:return
	var moved=false
	var unresolved=false
	for actor:CharacterBody3D in [truck,player]:
		if actor==player and driving:continue
		var space=get_world_3d().direct_space_state
		var overlapping=false
		var initial_query=_actor_query(actor,actor.global_position)
		initial_query.margin=0.0 # Nearby contact alone must not relocate a valid old save.
		for hit in space.intersect_shape(initial_query,64):
			if hit.collider is Node and (expedition_sites.is_ancestor_of(hit.collider) or opening_sites.is_ancestor_of(hit.collider)):overlapping=true;break
		if not overlapping:continue
		var origin=actor.global_position
		var found=false
		var limit=6.0 if actor==truck else 3.0
		for step in range(1,int(limit*2)+1):
			if found:break
			for direction in range(16):
				var angle=TAU*float(direction)/16.0
				var point=origin+Vector3(sin(angle),0,cos(angle))*float(step)*0.5
				var ray=PhysicsRayQueryParameters3D.create(point+Vector3(0,1,0),point-Vector3(0,1.5,0))
				ray.exclude=[player.get_rid(),truck.get_rid()]
				var floor_hit=space.intersect_ray(ray)
				if floor_hit.is_empty() or floor_hit.normal.y<0.85 or absf(floor_hit.position.y-world.ground_height(point.x,point.z))>0.45:continue
				point.y=floor_hit.position.y+0.05
				if not space.intersect_shape(_actor_query(actor,point),1).is_empty():continue
				actor.global_position=point
				actor.velocity=Vector3.ZERO
				actor.reset_physics_interpolation()
				found=true
				moved=true
				break
		if not found:unresolved=true
	if driving:player.position=truck.position+Vector3(0,0.4,0);player.reset_physics_interpolation()
	if moved:
		speed=0
		_reset_vehicle_grounding()
		hud.toast("旧存档位置与新增设备重叠，已调整到附近空位，物资保持不变。")
	if unresolved:hud.toast("旧存档位置被设备包围，附近没有安全空位；可从暂停菜单应急撤回基地。")

func _emergency_return()->void:
	var had_cargo=sim.cargo_weight()>3
	if had_cargo:
		if sim.state.has("recovery_cache"):
			for key in sim.state.cargo:sim.state.recovery_cache.cargo[key]+=sim.state.cargo[key]
			sim.state.recovery_cache.unique.append_array(sim.state.cargo_unique)
		else:
			var closest="A"
			var dist=INF
			for key in ["A","B","C","recovery"]:
				var d=truck.position.distance_squared_to(world.locations[key])
				if d<dist:dist=d;closest=key
			var point:Vector3=world.locations[closest]+Vector3(6,0,10)
			point.y=world.ground_height(point.x,point.z)
			sim.state["recovery_cache"]={"cargo":sim.state.cargo.duplicate(true),"unique":sim.state.cargo_unique.duplicate(),"position":[point.x,point.y,point.z]}
		sim.cache_salvage_plan()
		for key in sim.state.cargo:sim.state.cargo[key]=0
		sim.state.cargo_unique.clear()
	sim.state.stats.health=maxf(35,sim.state.stats.health)
	sim.state.stats.warmth=70.0
	driving=false
	player.collision_layer=1
	player.collision_mask=1
	player.position=Vector3(-3,0.5,18)
	if sim.vehicle_owned():truck.position=Vector3(5,0.5,7)
	_reset_vehicle_grounding()
	player.reset_physics_interpolation()
	truck.reset_physics_interpolation()
	player.velocity=Vector3.ZERO
	truck.velocity=Vector3.ZERO
	speed=0
	busy.clear()
	_restore_winch()
	hud.set_progress(-1,"")
	navigation_target=""
	salvage_target=""
	_restore_cache()
	hud.toast("已撤回基地。地图上的遗留物资可以再次取回。")
	for car:Dictionary in sim.state.caravan.cars:car.deployed=false
	_sync_caravan(true)
	_sync_opening()

func _restore_cache()->void:
	if is_instance_valid(cache_label):
		cache_label.queue_free()
		cache_label=null
	if sim.state.has("recovery_cache"):
		var a=sim.state.recovery_cache.position
		interact_points["cache"]=Vector3(float(a[0]),float(a[1]),float(a[2]))
		world.locations["cache"]=interact_points.cache
		cache_label=_make_label("遗留物资  /  E 分批回收",interact_points.cache+Vector3(0,2.3,0),80)
	else:
		interact_points.erase("cache")
		world.locations.erase("cache")

func _restore_winch()->void:
	if is_instance_valid(winch_gate):
		winch_gate.position=winch_home
		if sim.state.get("winch_cleared",false):winch_gate.position+=winch_gate.transform.basis.x*5.0
		winch_gate.reset_physics_interpolation()
	if is_instance_valid(winch_rope):winch_rope.hide()

func _recover_cache()->void:
	if not sim.state.has("recovery_cache"):return
	if truck.position.distance_to(interact_points.cache)>18:hud.toast("请将车开到回收点附近。");return
	var cache:Dictionary=sim.state.recovery_cache
	var moved=false
	# Recover the assigned sealed package first, before loose materials consume its room.
	if sim.state.get("salvage_plan",{}).get("phase","")=="cached":
		moved=bool(sim.recover_salvage_plan().ok)
	for id in cache.unique.duplicate():
		if sim.cargo_weight()+sim._unique_weight(id)<=sim.cargo_capacity():
			sim.state.cargo_unique.append(id)
			cache.unique.erase(id)
			moved=true
	for key in cache.cargo:
		var per:float=sim.balance.resources[key].kg
		var amount:float
		if key=="F":amount=minf(float(cache.cargo[key]),maxf(0,(sim.cargo_capacity()-sim.cargo_weight())/per))
		else:amount=mini(int(cache.cargo[key]),int(floor((sim.cargo_capacity()-sim.cargo_weight())/per)))
		if amount>0:
			sim.state.cargo[key]+=amount
			cache.cargo[key]-=amount
			moved=true
	var remaining=not cache.unique.is_empty() or sim.state.get("salvage_plan",{}).get("phase","")=="cached"
	for key in cache.cargo:
		if float(cache.cargo[key])>0:remaining=true
	if not remaining:sim.state.erase("recovery_cache")
	navigation_target=""
	salvage_target=""
	_restore_cache()
	hud.toast(("已回收能装下的物资，剩余保留。" if remaining else "遗留物资已全部装回车辆。") if moved else "货舱没有足够空间，先回家卸货。")

func _notification(what:int)->void:
	if what==NOTIFICATION_APPLICATION_FOCUS_OUT:
		window_focused=false
		_open_cursor()
		if ready_world and started and not hud.modal.visible:_show_pause()
	elif what==NOTIFICATION_APPLICATION_FOCUS_IN:
		window_focused=true
		_reset_look_reference()
	elif what==NOTIFICATION_WM_MOUSE_EXIT:
		_reset_look_reference()
	elif what==NOTIFICATION_WM_MOUSE_ENTER or what==NOTIFICATION_WM_SIZE_CHANGED:
		_reset_look_reference()
	if what==NOTIFICATION_WM_CLOSE_REQUEST:
		_request_quit()

func _request_quit()->void:
	if ready_world and started and not _save(false):
		_open_cursor()
		hud.show_panel("save_error","尚未保存成功","游戏仍保持打开。请检查文件夹是否可写，再重试保存。",[{"label":"重试保存并退出","command":"quit"},{"label":"返回游戏","command":"close"},{"label":"放弃本次未保存进度并退出","command":"quit_without_save"}])
		return
	get_tree().quit()

func _run_verification()->void:
	# Quick scene smoke check; full acceptance lives under res://tests/.
	_new_game()
	for i in range(120):await get_tree().physics_frame
	print("HAVEN_SCENE_READY")
	get_tree().quit()

func _run_performance()->void:
	_new_game()
	deployed=true
	await get_tree().create_timer(4).timeout
	var image=get_viewport().get_texture().get_image()
	image.save_png(ProjectSettings.globalize_path("res://../evidence/runtime-base.png"))
	await get_tree().create_timer(16).timeout
	var sorted=frame_times.duplicate()
	sorted.sort()
	var data={"frames":sorted.size(),"fps":Engine.get_frames_per_second(),"draw_calls":Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),"triangles":Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)}
	if not sorted.is_empty():
		data["p50_ms"]=sorted[int(sorted.size()*0.5)]
		data["p95_ms"]=sorted[mini(sorted.size()-1,int(sorted.size()*0.95))]
		data["p99_ms"]=sorted[mini(sorted.size()-1,int(sorted.size()*0.99))]
	var file=FileAccess.open(ProjectSettings.globalize_path("res://../evidence/runtime-performance.json"),FileAccess.WRITE)
	if file:file.store_string(JSON.stringify(data,"\t"));file.close()
	print("HAVEN_PERFORMANCE "+JSON.stringify(data))
	get_tree().quit()
