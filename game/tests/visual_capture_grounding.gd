extends RefCounted
## Test-only physical settling for frozen compositions. Does not tick main/simulation,
## change input/pause policy, reposition the body, or retouch captured pixels.

const MAX_TICKS := 120
const GRAVITY := 18.0
const STABLE_TICKS := 2
var _last_body_id := 0
var _last_transform := Transform3D.IDENTITY
var _last_support: Dictionary = {}

func settle(game: Node3D) -> Dictionary:
	var truck := game.get("truck") as CharacterBody3D
	if not is_instance_valid(truck):
		return {"ok":false,"error":"missing CharacterBody3D truck","settled_frames":0}
	if game.is_processing() or game.is_physics_processing() or game.get_tree().paused:
		return {"ok":false,"error":"capture requires already-frozen gameplay and an unpaused physics world","settled_frames":0}
	if not game.has_method("_update_vehicle_grounding"):
		return {"ok":false,"error":"production _update_vehicle_grounding is required","settled_frames":0}
	var policy := _policy(game)
	var support := _support(game,truck)
	var unchanged := truck.get_instance_id()==_last_body_id and truck.global_transform.is_equal_approx(_last_transform)
	var reuse: bool=unchanged and truck.is_on_floor() and _same_support(support,_last_support)
	var frames := 0
	var stable := STABLE_TICKS if reuse else 0
	if not reuse:
		truck.velocity=Vector3.ZERO
		var step := 1.0/maxf(1.0,float(Engine.physics_ticks_per_second))
		for tick in range(MAX_TICKS):
			# Physics-frame synchronization makes freshly staged transforms/colliders visible.
			# Main remains disabled; only this body receives gravity and collision movement.
			await game.get_tree().physics_frame
			var before := truck.global_position
			truck.velocity.x=0.0
			truck.velocity.z=0.0
			truck.velocity.y-=GRAVITY*step
			truck.move_and_slide()
			frames+=1
			if truck.is_on_floor() and truck.global_position.distance_to(before)<0.003 and absf(truck.velocity.y)<0.10:
				stable+=1
			else:
				stable=0
			if stable>=STABLE_TICKS:
				break
		support=_support(game,truck)
	var ok: bool=stable>=STABLE_TICKS and truck.is_on_floor() and not support.is_empty()
	if ok:
		truck.velocity=Vector3.ZERO
		game.call("_update_vehicle_grounding",0.0,true)
		truck.reset_physics_interpolation()
		var visual := game.get("car_visual") as Node3D
		if is_instance_valid(visual):visual.reset_physics_interpolation()
		_last_body_id=truck.get_instance_id()
		_last_transform=truck.global_transform
		_last_support=support.duplicate()
	var result := _report(game,truck,support,frames,reuse)
	result["ok"]=ok
	if not ok:result["error"]="truck failed to reach stable supported floor within %d physics ticks"%MAX_TICKS
	if _policy(game)!=policy:
		result["ok"]=false
		result["error"]="settling changed simulation/work/menu/input/pause policy"
	return result

func _policy(game: Node3D) -> Dictionary:
	var simulation=game.get("sim")
	var hud=game.get("hud")
	var work: Dictionary=game.get("busy")
	return {"simulation":simulation.state.duplicate(true),"busy":work.duplicate(true),
		"modal_visible":hud.modal.visible,"modal_kind":hud.modal_kind,
		"process":game.is_processing(),"physics":game.is_physics_processing(),
		"input":game.is_processing_input(),"unhandled":game.is_processing_unhandled_input(),
		"unhandled_keys":game.is_processing_unhandled_key_input(),
		"tree_paused":game.get_tree().paused,"gui_disabled":game.get_viewport().gui_disable_input,
		"mouse_mode":Input.mouse_mode,"build_mode":game.get("build_mode")}

func _support(game: Node3D,truck: CharacterBody3D) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(truck.global_position+Vector3(0,0.5,0),truck.global_position-Vector3(0,4.0,0))
	var excluded: Array[RID]=[truck.get_rid()]
	var player := game.get("player") as CollisionObject3D
	if is_instance_valid(player):excluded.append(player.get_rid())
	query.exclude=excluded
	var hit := truck.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():return {}
	return {"height":float(hit.position.y),"normal":hit.normal,"collider_id":hit.collider_id,"collider_name":str(hit.collider.name) if hit.collider is Node else ""}

func _same_support(a: Dictionary,b: Dictionary) -> bool:
	return not a.is_empty() and not b.is_empty() and a.collider_id==b.collider_id and is_equal_approx(a.height,b.height)

func _report(game: Node3D,truck: CharacterBody3D,support: Dictionary,frames: int,reused: bool) -> Dictionary:
	var visual := game.get("car_visual") as Node3D
	return {"settled_frames":frames,"max_physics_ticks":MAX_TICKS,"reused_settle":reused,
		"truck_on_floor":truck.is_on_floor(),"truck_position":[truck.global_position.x,truck.global_position.y,truck.global_position.z],
		"truck_floor_normal":[truck.get_floor_normal().x,truck.get_floor_normal().y,truck.get_floor_normal().z],
		"support_found":not support.is_empty(),"support_height":support.get("height",null),"support_collider":support.get("collider_name",""),
		"support_sample":"physics down-ray at body center; visual fit uses production wheel samples",
		"visual_support_valid":game.get("vehicle_support_valid"),
		"visual_offset_y":visual.position.y if is_instance_valid(visual) else null,
		"visual_rotation":[visual.rotation.x,visual.rotation.y,visual.rotation.z] if is_instance_valid(visual) else [],
		"method":"bounded gravity + CharacterBody3D.move_and_slide, then production visual grounding"}
