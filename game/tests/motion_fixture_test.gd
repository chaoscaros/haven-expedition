extends SceneTree
const MotionMain=preload("res://tests/visual_motion_main.gd")
const Actor=preload("res://scripts/player_visual.gd")
var checks:=0
var failures:Array[String]=[]
func _initialize()->void: run.call_deferred()
func check(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr(label)
func run()->void:
	if DisplayServer.get_name()!="headless":quit(2);return
	# Main stays outside the tree: no _ready, world, input capture or save setup.
	var game=MotionMain.new()
	var player:=CharacterBody3D.new();root.add_child(player)
	var vehicle:=Node3D.new();root.add_child(vehicle)
	var actor:=Actor.new();root.add_child(actor);actor.setup()
	var modal:=Control.new();modal.hide()
	game.player=player;game.car_visual=vehicle;game.player_visual=actor;game.hud={"modal":modal}
	game.started=true;game.window_focused=true;game.yaw=0.0;game.review_full_body=true
	check(game.get_script().get_base_script().resource_path=="res://scripts/main.gd","inherits production main")
	var source:=FileAccess.get_file_as_string("res://tests/visual_motion_main.gd")
	check(source.count("func ")==1 and source.contains("func _update_player_visual("),"no process/physics/input/simulation override")
	check(actor.debug_snapshot().loaded,"real skinned actor loaded")
	player.velocity=Vector3(0,0,-4.6)
	var phases:Dictionary={}
	for tick in 70:
		player.position+=player.velocity/60.0
		player.reset_physics_interpolation()
		game._update_player_visual(1.0/60.0,true)
		var state:Dictionary=actor.debug_snapshot()
		phases[roundi(float(state.phase)*100)]=true
		check(state.full_body,"persistent inspection mode tick "+str(tick))
	check(phases.size()>8,"actual skinned gait advances instead of per-frame view-reset")
	check(game.review_visual_updates==70,"exactly one actor update per supplied callback")
	var before:Dictionary=actor.debug_snapshot()
	modal.show();game._update_player_visual(1.0/60.0,true)
	check(actor.debug_snapshot().phase==before.phase and actor.debug_snapshot().breath_phase==before.breath_phase,"modal still freezes production animation gating")
	modal.hide();game.window_focused=false;game._update_player_visual(1.0/60.0,true)
	check(actor.debug_snapshot().phase==before.phase,"unfocused animation remains frozen")
	game.window_focused=true;game.build_mode=true;game._update_player_visual(1.0/60.0,true)
	check(actor.debug_snapshot().phase==before.phase,"build mode remains frozen")
	game.build_mode=false;game.review_full_body=false;game._update_player_visual(0.0,false)
	check(actor.debug_snapshot().first_person_cutaway and not actor.debug_snapshot().full_body,"look mode can use unchanged production first person")
	game.started=false;game._update_player_visual(0.0,false)
	check(not actor.visible,"not-started actor still hidden")
	var report:={"completed":true,"checks":checks,"failures":failures,"distinct_gait_phases":phases.size(),"scope":"Real actor through test main presentation override only; production main never enters tree, so no world/save/input initialization. Native recording remains separate."}
	var file:=FileAccess.open("res://../evidence/motion-fixture-v0122-check.json",FileAccess.WRITE);file.store_string(JSON.stringify(report,"\t"));file.close()
	game.free();player.free();vehicle.free();actor.free();modal.free()
	print("MOTION_FIXTURE_RESULT ",JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
