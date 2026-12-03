extends SceneTree
## Production 0.1.4 compositions on the isolated non-input desktop.
## Teleported fixtures; this records visual UI states, not a human playtest.
const CaptureGrounding=preload("res://tests/visual_capture_grounding.gd")
var capture_grounding=CaptureGrounding.new()
var game
var output_dir=""
var screenshots:Array=[]

func _initialize()->void:
	_run.call_deferred()

func disable_input()->void:
	root.gui_disable_input=true
	game.set_process_input(false)
	game.set_process_unhandled_input(false)
	game.set_process_unhandled_key_input(false)

func _run()->void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output-dir="):output_dir=arg.trim_prefix("--output-dir=")
	if output_dir.is_empty() or not output_dir.is_absolute_path() or not OS.get_cmdline_user_args().has("--remote-preview") or DisplayServer.get_name()=="headless":
		quit(2)
		return
	root.gui_disable_input=true
	game=load("res://main.tscn").instantiate()
	root.add_child(game)
	disable_input()
	while not game.ready_world:await process_frame
	if not game.remote_preview or not game.save_path.is_empty():
		quit(3)
		return
	game.verification=true
	game.set_process(false)
	game.set_physics_process(false)
	root.size=Vector2i(1280,720)
	root.content_scale_size=Vector2i(1280,720)
	Engine.max_fps=0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	game._new_game()
	disable_input()
	await physics_frame
	await physics_frame
	game._update_camera(1.0)
	game._refresh_hud(0.0)
	if output_dir.contains("g28-trailer"):
		await opening_trailer_review()
		return
	if output_dir.contains("g28-opening"):
		await opening_review()
		return
	preload("res://tests/legacy_scene_fixture.gd").prepare_scene(game)
	if output_dir.contains("g27-caravan"):
		await caravan_review()
		return
	if not await shot("initial","Production initial spawn, no player save loaded."):return
	var a:Vector3=game.world.locations.A
	game.truck.position=a+Vector3(4,0.4,11)
	compose(a+Vector3(-2,2.4,4),a+Vector3(1,1.2,-8))
	if not await shot("depot-interior","Staged warehouse camera: three actual salvage stations and interior signs."):return
	var p:Vector3=game.salvage_points.A_unique.position
	compose(p+Vector3(0,1.65,2.7),p+Vector3(0,0.7,0))
	game._start_preparing("A_unique")
	if game.busy.is_empty():
		printerr("EXPEDITION_VISUAL_PREP_FIXTURE_FAILED")
		quit(4)
		return
	game._update_work(2.0)
	game._update_interaction()
	if not await shot("preparing-equipment","Frozen halfway through the real four-second preparation operation."):return
	game._update_work(3.0)
	game._close_panel()
	var c:Vector3=game.world.locations.C
	compose(c+Vector3(-4,2.1,5),c+Vector3(1,1.1,-9))
	if not await shot("industrial-interior","Staged industrial interior with actual recoverable machine and grouped supplies."):return
	game._open_cursor()
	game._show_map()
	if not await shot("region-map","Production region map: surveyed roads, destinations and remaining site states."):return
	game._close_panel()
	game.sim.state.at_base=false
	for key in ["S","M","E","P","F"]:game.sim.collect("A",key,int(game.sim.state.sites.A.remaining[key]))
	game.sim.collect("A","unique",1)
	game.sim.state.at_base=true
	game.truck.position=Vector3(5,0.4,7)
	compose(Vector3(-3,1.7,18),Vector3(-5,1.5,-12))
	game._open_cursor()
	game._on_action("unload",null)
	game._refresh_hud(0.0)
	game._update_waypoint()
	if not await shot("return-receipt","Staged A cargo collected through production simulation and unloaded through production UI; no player progress written."):return
	game._on_action("plan_select","A")
	if game.sim.state.get("salvage_plan",{}).get("phase","")!="assigned":
		printerr("SALVAGE_VISUAL_SELECTION_FAILED");quit(9);return
	if not await shot("salvage-plan-board","Production base plan selection, route estimate and package capacity. A unlocked through actual collection above."):return
	game.hud.base_view.service_scroll.scroll_vertical=1000
	if not await shot("salvage-plan-other-routes","Scrolled production plan board: B/C unlock conditions and walking fallback."):return
	game._close_panel()
	var parts:Vector3=game.salvage_points.A_parts.position
	game.truck.position=game.interact_points.A+Vector3(3,0.4,0)
	compose(parts+Vector3(0,1.9,1.6),parts+Vector3(0,0.7,0))
	await physics_frame
	await physics_frame
	game.sim.state.at_base=false
	game._start_salvage_plan("A_parts")
	if game.busy.get("kind","")!="salvage_plan":
		printerr("SALVAGE_VISUAL_WORK_FIXTURE_FAILED");quit(10);return
	game._update_work(9.0)
	if not await shot("salvage-working","Halfway through production cancellable work; controlled time step, not real-time driving."):return
	game._update_work(10.0)
	game.hud.inventory_view.select_category("equipment")
	game.hud.inventory_view.select_item("salvage_plan")
	if not await shot("salvage-loaded-package","Production inventory: sealed package, contents and real cargo weight."):return
	game._close_panel()
	game.sim.state.at_base=true
	game.truck.position=Vector3(5,0.4,7)
	compose(Vector3(-3,1.7,18),Vector3(-5,1.5,-12))
	game._on_action("unload",null)
	if game.sim.state.salvage_completed!=1 or not game.last_receipt.has("salvage"):
		printerr("SALVAGE_VISUAL_RECEIPT_FAILED");quit(11);return
	if not await shot("salvage-delivered","Package materials entered base inventory once through the production unload action."):return
	var report={"scene":"res://main.tscn","renderer":RenderingServer.get_current_rendering_method(),"adapter":RenderingServer.get_video_adapter_name(),"resolution":[1280,720],"private_desktop":true,"input_disabled":true,"save_path_empty":game.save_path.is_empty(),"physics_frozen":true,"capture_grounding":"Manual bounded truck settling; gameplay processing stays disabled","screenshots":screenshots,"scope":"Native production scene + UI, teleported/staged fixtures and short fixed-view frame samples. No player save reads or writes. Not actual driving, RDP or long-session acceptance."}
	var file=FileAccess.open(output_dir.path_join("expedition-render-review.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	file.close()
	game.started=false
	print("EXPEDITION_VISUAL_REVIEW_COMPLETE ",screenshots.size())
	quit(0)

func caravan_review()->void:
	game.sim.state.materials={"S":200,"M":200,"E":200,"P":200}
	game._caravan_command({"command":"claim"})
	game._caravan_command({"command":"floor","id":1})
	for spec in [[0,0,"locker"],[0,3,"desk"],[1,0,"bed"],[1,4,"lamp"],[-1,1,"awning"]]:
		game._caravan_command({"command":"place","id":1,"floor":spec[0],"slot":spec[1],"kind":spec[2]})
	game._caravan_command({"command":"add"})
	game._caravan_command({"command":"floor","id":2})
	game._caravan_command({"command":"floor","id":2})
	await physics_frame
	game._show_caravan(1,1,0)
	if not await shot("caravan-layout","Production clickable carriage/floor layout. Fixture grants materials for visual coverage only."):return
	game._close_panel()
	compose(Vector3(22,12,32),Vector3(5,3.7,14))
	if not await shot("caravan-linked","Two real linked carriages: two and three floors, one fixed main truck."):return
	game.player.position=game.caravan_visual.exit_position(1)
	if not game._caravan_travel(1,1):printerr("CARAVAN_NATIVE_ENTER_FAILED");quit(7);return
	await physics_frame
	await physics_frame
	game._update_camera(1)
	game.camera.look_at(game.caravan_visual.cars[1].body.to_global(Vector3(-1.0,4.25,0.5)))
	if game.camera.global_position.distance_to(game.player.position+Vector3.UP*1.65)>0.1:printerr("CARAVAN_NATIVE_CAMERA_FAILED");quit(7);return
	game.hud.clear_toast()
	if not await shot("caravan-upper-floor","Player entered second floor through the actual game callback; furniture is preserved local layout."):return
	game._caravan_command({"command":"deploy","id":1,"value":true})
	for frame in range(78):
		game.caravan_visual.step(1.0/60.0,0.0)
		await process_frame
	compose(Vector3(15,7,22),Vector3(5,3.5,13))
	if not await shot("caravan-expanded","Independent side expansion and awning; fixed main and second carriage unchanged."):return
	game.player.position=game.caravan_visual.exit_position(1)
	game._caravan_command({"command":"deploy","id":1,"value":false})
	for frame in range(78):
		game.caravan_visual.step(1.0/60.0,0.0)
		await process_frame
	game.driving=true
	game.player.collision_layer=0;game.player.collision_mask=0
	var poses:Array=[]
	for frame in range(90):
		game.truck.rotation.y+=0.002
		game.truck.position-=game.truck.basis.z*0.035
		game.caravan_visual.step(1.0/60.0,2.1)
		game._update_vehicle_grounding(1.0/60.0)
		game._update_camera(1.0/60.0)
		game._update_player_visual(1.0/60.0)
		poses.append(game.caravan_visual.snapshot_poses())
		await process_frame
	if not await shot("caravan-driving","Continuous 90-step curved follow fixture, camera excludes own train; not human driving acceptance."):return
	var report={"completed":true,"screenshots":screenshots,"motion_frames":poses.size(),"poses":poses,"input_disabled":true,"save_path_empty":game.save_path.is_empty(),"scope":"Production scene/UI in private desktop; funded staged fixtures, controlled steps; no user save or human input/performance acceptance."}
	var file=FileAccess.open(output_dir.path_join("caravan-render-review.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"));file.close()
	game.started=false
	print("CARAVAN_VISUAL_REVIEW_COMPLETE ",screenshots.size())
	quit(0)

func opening_review()->void:
	if game.sim.vehicle_owned() or not game.sim.state.caravan.cars.is_empty():quit(7);return
	if not await shot("opening-home","Real new journey, walking spawn; disabled truck remains at worksite, no owned car."):return
	game._show_map()
	if not await shot("opening-map","Production walking map, no owned vehicle marker, nearby destinations."):return
	game._close_panel()
	for part in ["tools","power","fuel_line","starter"]:
		var result:Dictionary=game.sim.opening_action(part)
		if not result.ok:printerr(result.message);quit(7);return
	game._sync_opening()
	game.player.position=game.opening_sites.truck_service_position()+Vector3.UP*0.12
	game.player.reset_physics_interpolation()
	await physics_frame
	await physics_frame
	game.camera.position=game.player.position+Vector3.UP*1.65
	game.camera.look_at(game.truck.position+Vector3.UP*1.0)
	game.yaw=game.camera.rotation.y;game.pitch=game.camera.rotation.x
	game._show_opening("truck")
	if not await shot("opening-repair","Production repair panel; parts acquired via simulation for staged visual coverage only."):return
	game._show_inventory()
	if not await shot("opening-backpack","Actual separate 20kg backpack with protected repair parts; cargo unavailable."):return
	game._close_panel()
	for part in ["power","fuel_line","starter"]:game.sim.opening_action("install",{"part":part})
	game.sim.opening_action("start")
	game._sync_opening()
	compose(game.truck.position+Vector3(5,2.5,5),game.truck.position+Vector3.UP*1.2)
	if not await shot("opening-repaired-truck","Same physical truck repaired at worksite, ready for first drive home; no teleport reward."):return
	var report={"completed":true,"screenshots":screenshots,"input_disabled":true,"save_path_empty":game.save_path.is_empty(),"scope":"Production opening scene/UI on private desktop. Visual states use staged positions and component transactions; no human playthrough/pacing acceptance."}
	var file=FileAccess.open(output_dir.path_join("opening-render-review.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"));file.close()
	game.started=false
	print("OPENING_VISUAL_REVIEW_COMPLETE ",screenshots.size())
	quit(0)

func opening_trailer_review()->void:
	for command in ["tools","diagnose","power","fuel_line","starter"]:game.sim.opening_action(command)
	for part in ["power","fuel_line","starter"]:game.sim.opening_action("install",{"part":part})
	game.sim.opening_action("start")
	game.sim.opening_action("homecoming")
	# Visual-only unlock. End-to-end acquisition without grants lives in opening_scene_test.
	for resource in game.sim.state.materials:game.sim.state.materials[resource]=100
	game.sim.prepare_site("A")
	game.sim.collect("A","unique",1)
	game.sim.unload()
	game.sim.craft("G1")
	if not game.sim._valid_state(game.sim.state):printerr("OPENING_TRAILER_FIXTURE_INVALID");quit(7);return
	game.sim.state.at_base=false
	game.truck.global_transform=game.opening_sites.trailer_hitch_transform()
	game.truck.reset_physics_interpolation()
	var point:Vector3=game.opening_sites.points.trailer.position
	compose(point+Vector3(0,1.65,0),game.opening_sites.trailer_transform().origin+Vector3.UP)
	await physics_frame
	await physics_frame
	game._opening_action({"command":"release_trailer"})
	game._update_work(8.1)
	game._show_opening("trailer")
	if not await shot("trailer-release","Production inspection and hitch gate; staged G1 for native visual only."):return
	game._close_panel()
	game._opening_action({"command":"recover_trailer"})
	game._update_work(4.1)
	if game.sim.state.caravan.cars.size()!=1:printerr("OPENING_TRAILER_NATIVE_FAILED "+str(game.sim.state.last_message));quit(7);return
	await physics_frame
	await physics_frame
	var center:Vector3=game.opening_sites.trailer_transform().origin
	compose(center+Vector3(12,6,10),center+Vector3(0,1.2,-2))
	if not await shot("trailer-attached","The recovered physical carriage is now linked behind the same truck at B."):return
	var report={"completed":true,"screenshots":screenshots,"input_disabled":true,"save_path_empty":game.save_path.is_empty(),"source_carriage_hidden":not game.opening_sites._trailer_body.visible,"carriage_count":game.sim.state.caravan.cars.size(),"scope":"Native production callbacks with staged G1 and coordinates; not human driving acceptance."}
	var file=FileAccess.open(output_dir.path_join("opening-trailer-review.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"));file.close()
	game.started=false
	print("OPENING_TRAILER_REVIEW_COMPLETE")
	quit(0)

func compose(pos:Vector3,target:Vector3)->void:
	game.player.position=pos-Vector3(0,1.65,0)
	game.player.reset_physics_interpolation()
	game.camera.position=pos
	game.camera.look_at(target)
	game.yaw=game.camera.rotation.y
	game.pitch=game.camera.rotation.x
	game._update_interaction()
	game._refresh_hud(0.0)
	game._update_waypoint()
	game.hud.clear_toast()

func shot(label:String,description:String)->bool:
	var grounding:Dictionary=await capture_grounding.settle(game)
	if not grounding.ok:
		printerr("VISUAL_CAPTURE_GROUNDING_FAILED "+label+" "+JSON.stringify(grounding))
		quit(8)
		return false
	var warmup:=12 if label.begins_with("salvage-") else 30
	var count:=20 if label.begins_with("salvage-") else 45
	for n in warmup:await process_frame
	var samples:Array[float]=[]
	var previous=Time.get_ticks_usec()
	for n in count:
		await process_frame
		var now=Time.get_ticks_usec()
		samples.append((now-previous)/1000.0)
		previous=now
	await RenderingServer.frame_post_draw
	var bitmap=root.get_texture().get_image()
	if bitmap==null or bitmap.is_empty() or bitmap.save_png(output_dir.path_join(label+".png"))!=OK:
		quit(5)
		return false
	samples.sort()
	screenshots.append({"label":label,"description":description,"staged":label!="initial","grounding":grounding,"p50_ms":samples[count/2],"p95_ms":samples[int(float(count-1)*0.95)],"warmup_frames":warmup,"sample_frames":count,"draw_calls":Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),"triangles":Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)})
	return true
