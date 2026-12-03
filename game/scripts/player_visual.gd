class_name HavenPlayerVisual
extends Node3D
## One skinned body, driven by interpolated gameplay poses. Presentation only.
const MODEL_PATH := "res://assets/player/survivor.glb"
const PROFILE_PATH := "res://assets/player/manifest.json"
const PlayerMaterials = preload("res://assets/player/player_materials.gd")
const JOINT_NAMES := ["Pelvis","Torso","Head","UpperArm_L","Forearm_L","Hand_L","UpperArm_R","Forearm_R","Hand_R","Thigh_L","Shin_L","Foot_L","Thigh_R","Shin_R","Foot_R"]
const DRIVER_HIP := Vector3(-0.44,1.34,-1.03)
const WHEEL_CENTER := Vector3(-0.43,1.64,-1.41)
const WHEEL_NORMAL := Vector3(0.0,0.47942554,0.87758256)
const WHEEL_RADIUS := 0.17
const STEERING_ANGLE := 0.65
const FIRST_PERSON_OFFSET := Vector3(0.0,0.0,0.33)
var _model:Node3D
var _skeleton:Skeleton3D
var _bones:Dictionary={}
var _parents:PackedInt32Array=[]
var _rest_local:Array[Transform3D]=[]
var _rest_global:Array[Transform3D]=[]
var _pose_local:Array[Transform3D]=[]
var _pose_global:Array[Transform3D]=[]
var _aim_correction:Dictionary={}
var _mesh_modes:Array[Dictionary]=[]
var _palm_grips:Dictionary={}
var _finger_curls:Array[Dictionary]=[]
var _wheel_grip_tilt:=0.0
var _model_rest:Transform3D
var _hip_in_model:Vector3
var _skeleton_to_actor:Transform3D
var _loaded:=false
var _has_state:=false
var _driving:=false
var _show_head:=true
var _first_person_cutaway:=false
var _view_mode_initialized:=false
var _phase:=0.0
var _breath_phase:=0.0
var _speed:=0.0
var _walk_cycle_hz:=0.0
var _gait_weight:=0.0
var _running_blend:=0.0
var _steer:=0.0
var _state_switches:=0
var _last_walk_direction:=Vector3.FORWARD
var _hand_targets:Dictionary={}
var _animation_enabled:=false
var _full_body:=false
var _motion_dt:=0.0
var _walk_velocity_world:=Vector3.ZERO
var _feet:Dictionary={}
var _gait_active:=false
var _stance_duty:=0.60
var _step_span:=0.0
var _ik_targets:Dictionary={}
var _last_actor_origin:=Vector3.ZERO
var _last_actor_rotation:=Quaternion.IDENTITY
var _turning_blend:=0.0
var _idle_crouch:=0.0
var _idle_step_side:=""
var _next_idle_step_side:="L"
var _presence_time:=0.0
var _head_yaw:=0.0
var _head_pitch:=0.0
var _head_roll:=0.0

func setup()->void:
	if _loaded:return
	physics_interpolation_mode=Node.PHYSICS_INTERPOLATION_MODE_OFF
	set_process(false)
	set_physics_process(false)
	if ResourceLoader.exists(MODEL_PATH,"PackedScene"):
		var packed:=load(MODEL_PATH) as PackedScene
		if packed:_model=packed.instantiate() as Node3D
	elif FileAccess.file_exists(MODEL_PATH):
		var document:=GLTFDocument.new()
		var state:=GLTFState.new()
		if document.append_from_file(MODEL_PATH,state)==OK:_model=document.generate_scene(state)
	if not is_instance_valid(_model):
		push_error("Player visual requires the authored skinned survivor.glb")
		return
	add_child(_model)
	_model_rest=_model.transform
	var skeletons:=_model.find_children("*","Skeleton3D",true,false)
	if skeletons.size()!=1:
		push_error("Player visual requires exactly one Skeleton3D")
		return
	_skeleton=skeletons[0]
	_skeleton.physics_interpolation_mode=Node.PHYSICS_INTERPOLATION_MODE_OFF
	for name:String in JOINT_NAMES:
		var id:=_skeleton.find_bone(name)
		if id<0:
			push_error("Player skin missing bone: "+name)
			return
		_bones[name]=id
	for id in _skeleton.get_bone_count():
		var parent:=_skeleton.get_bone_parent(id)
		if parent>=id:
			push_error("Player skin requires parent-before-child bone order")
			return
		_parents.append(parent)
		_rest_local.append(_skeleton.get_bone_rest(id))
		_rest_global.append(_rest_global[parent]*_rest_local[id] if parent>=0 else _rest_local[id])
	_reset_pose()
	_skeleton_to_actor=global_transform.affine_inverse()*_skeleton.global_transform
	_hip_in_model=_model.to_local(_skeleton.to_global(_rest_global[_bones.Pelvis].origin))
	for chain in [["UpperArm_L","Forearm_L","Hand_L"],["UpperArm_R","Forearm_R","Hand_R"],["Thigh_L","Shin_L","Foot_L"],["Thigh_R","Shin_R","Foot_R"]]:
		for segment in 2:
			var id:int=_bones[chain[segment]]
			var child_id:int=_bones[chain[segment+1]]
			var direction:=(_rest_global[child_id].origin-_rest_global[id].origin).normalized()
			_aim_correction[id]=_basis_from_down(direction,_actor_direction_to_skeleton(Vector3.FORWARD)).inverse()*_rest_global[id].basis
	if not _cache_profile():return
	PlayerMaterials.apply(_model)
	_set_view_mode(true)
	_loaded=true

func _cache_profile()->bool:
	var document:Variant=JSON.parse_string(FileAccess.get_file_as_string(PROFILE_PATH))
	if not document is Dictionary or not document.get("rig") is Dictionary:
		push_error("Player manifest requires a skinned rig contract")
		return false
	var rig:Dictionary=document.rig
	_wheel_grip_tilt=float(rig.get("wheel_grip_tilt_radians",0.0))
	if not is_finite(_wheel_grip_tilt) or absf(_wheel_grip_tilt)>0.6:
		push_error("Player wheel grip tilt is outside authored range")
		return false
	var roles:Dictionary=rig.get("mesh_roles",{})
	var found_roles:Dictionary={}
	for mesh:MeshInstance3D in _model.find_children("*","MeshInstance3D",true,false):
		var role:=str(roles.get(str(mesh.name),""))
		if role.is_empty() or mesh.skin==null or mesh.get_node_or_null(mesh.skeleton)!=_skeleton:
			push_error("Player mesh needs an explicit role and the shared skin: "+str(mesh.name))
			return false
		_mesh_modes.append({"mesh":mesh,"role":role,"shadow":mesh.cast_shadow})
		found_roles[role]=true
	for role in ["head","jacket_full","fp_arms","legs"]:
		if not found_roles.has(role):
			push_error("Player mesh role missing: "+role)
			return false
	var anchors:Dictionary=rig.get("palm_grips",{})
	for side in ["L","R"]:
		var anchor:Dictionary=anchors.get(side,{})
		if str(anchor.get("bone",""))!="Hand_"+side:
			push_error("Player palm anchor missing for "+side)
			return false
		var position:=_vector(anchor.get("local_position",[]))
		var forward:=_vector(anchor.get("local_forward",[]))
		var up:=_vector(anchor.get("local_up",[]))
		if not position.is_finite() or not forward.is_finite() or not up.is_finite() or forward.cross(up).length_squared()<0.01:
			push_error("Player palm anchor contains invalid orientation: "+side)
			return false
		_palm_grips[side]={"position":position,"frame":_basis_from_forward(forward,up)}
	for value:Dictionary in rig.get("finger_curls",[]):
		var id:=_skeleton.find_bone(str(value.get("bone","")))
		var axis:=_vector(value.get("local_axis",[]))
		if id<0 or not axis.is_finite() or axis.length_squared()<0.01:
			push_error("Player finger curl requires an existing bone and local axis")
			return false
		_finger_curls.append({"bone":id,"axis":axis.normalized(),"relaxed":float(value.get("relaxed_angle",0.0)),"grip":float(value.get("grip_angle",0.0))})
	return true

func _vector(value:Variant)->Vector3:
	if not value is Array or value.size()!=3:return Vector3.INF
	return Vector3(float(value[0]),float(value[1]),float(value[2]))

func update_actor(delta:float,player_pose:Transform3D,vehicle_pose:Transform3D,is_driving:bool,walk_velocity:Vector3,steer:float,animate:bool,show_full_body:bool=false)->void:
	if not _loaded:return
	var pose:=vehicle_pose if is_driving else player_pose
	if not _finite_pose(pose):return
	global_transform=Transform3D(pose.basis.orthonormalized(),pose.origin)
	var changed:=not _has_state or _driving!=is_driving
	var reset_feet:=changed or _full_body!=show_full_body or pose.origin.distance_to(_last_actor_origin)>2.0
	var actor_rotation:=pose.basis.orthonormalized().get_rotation_quaternion()
	var turn_angle:=_last_actor_rotation.angle_to(actor_rotation) if _has_state and not changed else 0.0
	var vertical_displacement:=pose.origin.y-_last_actor_origin.y
	_last_actor_rotation=actor_rotation
	_last_actor_origin=pose.origin
	if reset_feet:
		_feet.clear()
		_gait_active=false
		_idle_step_side=""
		_next_idle_step_side="L"
		_turning_blend=0.0
		_idle_crouch=0.0
	elif animate and not is_driving:
		_follow_vertical_body_motion(vertical_displacement)
	if _has_state and changed:_state_switches+=1
	_driving=is_driving
	_has_state=true
	_full_body=show_full_body
	_animation_enabled=animate
	_model.position=DRIVER_HIP-_model.basis*_hip_in_model if is_driving else _model_rest.origin+(Vector3.ZERO if show_full_body else FIRST_PERSON_OFFSET)
	_skeleton_to_actor=global_transform.affine_inverse()*_skeleton.global_transform
	_set_view_mode(not is_driving and not show_full_body)
	var dt:=clampf(delta,0.0,0.10) if is_finite(delta) else 0.0
	_motion_dt=dt if animate else 0.0
	if animate:
		_breath_phase=fposmod(_breath_phase+dt*1.65,TAU)
		var horizontal:=Vector3(walk_velocity.x,0,walk_velocity.z) if walk_velocity.is_finite() else Vector3.ZERO
		_walk_velocity_world=horizontal
		_speed=minf(horizontal.length(),12.0)
		var local_velocity:=global_basis.inverse()*horizontal
		local_velocity.y=0
		if local_velocity.length_squared()>0.0025:_last_walk_direction=local_velocity.normalized()
		var target_weight:=clampf(_speed/1.0,0.0,1.0) if not is_driving else 0.0
		_gait_weight=lerpf(_gait_weight,target_weight,1.0-exp(-12.0*dt))
		_running_blend=lerpf(_running_blend,clampf((_speed-1.5)/3.1,0.0,1.0) if not is_driving else 0.0,1.0-exp(-10.0*dt))
		var turning:=clampf(turn_angle/maxf(dt,0.001)/1.2,0.0,1.0) if not is_driving and _speed<=0.08 else 0.0
		_turning_blend=lerpf(_turning_blend,turning,1.0-exp(-12.0*dt))
		var crouch_target:=0.040*maxf(_turning_blend,1.0 if not _idle_step_side.is_empty() else 0.0)
		_idle_crouch=lerpf(_idle_crouch,crouch_target,1.0-exp(-10.0*dt))
		if not is_driving and _speed>0.08:
			_walk_cycle_hz=2.0*pow(clampf(_speed/4.6,0.0,1.0),0.55)+0.5*clampf((_speed-4.6)/2.6,0.0,1.0)
			_phase=fposmod(_phase+_walk_cycle_hz*dt*TAU,TAU)
		else:_walk_cycle_hz=0.0
		if is_finite(steer):_steer=clampf(steer,-1.0,1.0)
		_advance_presence(dt)
	elif changed:
		_speed=0.0
		_walk_cycle_hz=0.0
		_gait_weight=0.0
		_running_blend=0.0
		if is_finite(steer):_steer=clampf(steer,-1.0,1.0)
	if not animate and not changed:return
	_reset_pose()
	_ik_targets.clear()
	if is_driving:_pose_driver()
	else:_pose_walk()
	_pose_attention()
	_pose_fingers()
	# Calculate in plain transforms first, then publish local poses in one pass.
	# Skeleton3D's global-pose setters otherwise recalculate the dirty hierarchy
	# repeatedly. No AnimationPlayer or modifier competes for these bones.
	for id in _pose_local.size():_skeleton.set_bone_pose(id,_pose_local[id])

func _finite_pose(pose:Transform3D)->bool:
	return pose.origin.is_finite() and pose.basis.x.is_finite() and pose.basis.y.is_finite() and pose.basis.z.is_finite() and absf(pose.basis.determinant())>0.0001

func _follow_vertical_body_motion(displacement:float)->void:
	# Grounding, jumps and exit settling move the physical capsule vertically.
	# Keep its visual support plane with that motion; only horizontal stance
	# anchors are world-locked. Otherwise the first airborne pose stays planted
	# above the ground until each foot happens to take a new horizontal step.
	if absf(displacement)<0.000001:return
	var offset:=Vector3.UP*displacement
	for side in _feet:
		var foot:Dictionary=_feet[side]
		for point in ["anchor","target","swing_start","settle_start","settle_end"]:
			if foot.has(point):foot[point]=(foot[point] as Vector3)+offset
		_feet[side]=foot

func _set_view_mode(first_person:bool)->void:
	if _view_mode_initialized and _first_person_cutaway==first_person:return
	_view_mode_initialized=true
	_first_person_cutaway=first_person
	_show_head=not first_person
	for entry in _mesh_modes:
		var mesh:MeshInstance3D=entry.mesh
		match entry.role:
			"head","jacket_full":
				mesh.visible=true
				mesh.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if first_person else entry.shadow
			"fp_arms":
				mesh.visible=first_person
				mesh.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_:
				mesh.visible=true
				mesh.cast_shadow=entry.shadow

func _reset_pose()->void:
	_pose_local.assign(_rest_local)
	_pose_global.assign(_rest_global)

func _rebuild_globals()->void:
	for id in _pose_local.size():
		var parent:=_parents[id]
		_pose_global[id]=_pose_global[parent]*_pose_local[id] if parent>=0 else _pose_local[id]

func _set_global_pose(id:int,pose:Transform3D)->void:
	var parent:=_parents[id]
	_pose_local[id]=_pose_global[parent].affine_inverse()*pose if parent>=0 else pose
	_rebuild_globals()

func _set_global_basis(id:int,basis:Basis)->void:
	_set_global_pose(id,Transform3D(basis,_pose_global[id].origin))

func _actor_direction_to_skeleton(direction:Vector3)->Vector3:
	return _skeleton_to_actor.basis.inverse()*direction

func _rotate_in_actor_space(id:int,rotation:Basis)->void:
	var conversion:=_skeleton_to_actor.basis
	_set_global_basis(id,conversion.inverse()*rotation*conversion*_pose_global[id].basis)

func _glance_pulse(time:float,start:float,end:float)->float:
	# Deliberate look / hold / return, with zero velocity at the boundaries.
	return smoothstep(start,start+0.75,time)*(1.0-smoothstep(end-0.80,end,time))

func _advance_presence(dt:float)->void:
	_presence_time=fposmod(_presence_time+dt,18.0)
	var glance:=0.065*_glance_pulse(_presence_time,1.8,4.5)-0.055*_glance_pulse(_presence_time,8.3,11.4)
	var idle_weight:=1.0-_gait_weight
	# Read the road through a small head turn. The gameplay camera never reads
	# these joints, and the independently constrained palms stay on the wheel.
	var yaw_target:=_steer*0.115+glance*0.25 if _driving else glance*idle_weight
	yaw_target=clampf(yaw_target,-0.12217305,0.12217305) # seven degrees total, including the glance
	var pitch_target:=sin(_breath_phase+0.45)*0.012*(0.7 if _driving else idle_weight)
	var roll_target:=-yaw_target*0.10
	var follow:=1.0-exp(-3.8*dt)
	_head_yaw=lerpf(_head_yaw,yaw_target,follow)
	_head_pitch=lerpf(_head_pitch,pitch_target,follow)
	_head_roll=lerpf(_head_roll,roll_target,follow)

func _pose_attention()->void:
	# No independent eyelid bones exist. Move the continuous head/neck skin;
	# do not attach floating lids or rotate a detached eye over the face.
	if _first_person_cutaway:return
	_rotate_in_actor_space(_bones.Head,Basis(Vector3.UP,_head_yaw)*Basis(Vector3.RIGHT,_head_pitch)*Basis(Vector3.FORWARD,_head_roll))

func _pose_walk()->void:
	_hand_targets.clear()
	var breath:=sin(_breath_phase)
	var run_weight:=clampf((_speed-4.6)/2.6,0.0,1.0)
	var pelvis:int=_bones.Pelvis
	var pelvis_pose:=_pose_global[pelvis]
	var lift:=-(0.065+0.040*_running_blend+0.025*run_weight)*_gait_weight+0.010*(1.0-cos(_phase*2.0))*_gait_weight-_idle_crouch*(1.0-_gait_weight)
	pelvis_pose.origin+=_actor_direction_to_skeleton(Vector3.UP*lift)
	_set_global_pose(pelvis,pelvis_pose)
	var idle_weight:=1.0-_gait_weight
	var relaxed_roll:=0.006*sin(_presence_time*TAU/18.0)*idle_weight if _full_body else 0.0
	_rotate_in_actor_space(_bones.Torso,Basis(Vector3.FORWARD,-0.025*sin(_phase)*_gait_weight+relaxed_roll)*Basis(Vector3.RIGHT,(0.010 if _full_body else 0.007)*breath))
	var torso_pose:=_pose_global[_bones.Torso]
	torso_pose.origin+=_actor_direction_to_skeleton(Vector3.UP*0.003*breath)
	_set_global_pose(_bones.Torso,torso_pose)
	# Contact time is constrained by actual speed and reachable leg span. At
	# gameplay's 4.6/7.2 m/s these are running gaits with short grounded phases;
	# stretching a walking phase across that travel caused visible foot sliding.
	var span_limit:=lerpf(0.70,0.78,run_weight)
	for suffix in ["L","R"]:
		var thigh:int=_bones["Thigh_"+suffix]
		var shin:int=_bones["Shin_"+suffix]
		var foot:int=_bones["Foot_"+suffix]
		var length:=_rest_global[thigh].origin.distance_to(_rest_global[shin].origin)+_rest_global[shin].origin.distance_to(_rest_global[foot].origin)
		var vertical:=absf((_skeleton_to_actor*_pose_global[thigh].origin).y-(_skeleton_to_actor*_rest_global[foot].origin).y)
		span_limit=minf(span_limit,1.80*sqrt(maxf(0.0001,length*length-vertical*vertical)))
	_stance_duty=minf(0.60,span_limit*_walk_cycle_hz/maxf(_speed,0.001)) if _walk_cycle_hz>0.0 else 0.60
	_step_span=_speed*_stance_duty/_walk_cycle_hz if _walk_cycle_hz>0.0 else 0.0
	if _speed>0.08 and not _gait_active:
		_gait_active=true
		_phase=TAU*_stance_duty*.5
		_feet.clear()
	elif _speed<=0.08:_gait_active=false
	if not _gait_active:
		_maintain_idle_support()
		_prepare_idle_step()
	else:_idle_step_side=""
	for side in [-1,1]:
		var suffix:="L" if side>0 else "R"
		var phase:=fposmod(_phase+(0.0 if side>0 else PI),TAU)
		var foot_pose:=_walk_foot_target(suffix,phase/TAU,run_weight)
		var ankle:Vector3=to_local(foot_pose.origin)
		_solve_two_bone("Thigh_"+suffix,"Shin_"+suffix,"Foot_"+suffix,ankle,Vector3(side*.10,0,-1))
		_set_global_basis(_bones["Foot_"+suffix],_skeleton.global_basis.inverse()*foot_pose.basis)
		var resting_arm:float=side*0.020*idle_weight+0.008*breath*idle_weight
		var arm_pitch:=-cos(phase)*(lerpf(0.22,0.50,_running_blend)+0.13*run_weight)*_gait_weight+0.025+resting_arm
		var arm_rotation:=Basis(Vector3.RIGHT,arm_pitch)*Basis(Vector3.BACK,side*0.07)
		var arm_direction:=_actor_direction_to_skeleton(arm_rotation*Vector3.DOWN)
		var upper:int=_bones["UpperArm_"+suffix]
		_set_global_basis(upper,_basis_from_down(arm_direction,_actor_direction_to_skeleton(Vector3.FORWARD))*_aim_correction[upper])
		var forearm:int=_bones["Forearm_"+suffix]
		# With actor forward -Z and the limb aimed down -Y, positive X flexion
		# brings the forearm forward. Negative X folds it behind the elbow.
		var elbow_pitch:=0.18+0.72*_running_blend+0.12*maxf(0,cos(phase))*_running_blend+(0.035 if side<0 else -0.015)*idle_weight
		var forearm_direction:=_actor_direction_to_skeleton(arm_rotation*Basis(Vector3.RIGHT,elbow_pitch)*Vector3.DOWN)
		_set_global_basis(forearm,_basis_from_down(forearm_direction,_actor_direction_to_skeleton(Vector3.FORWARD))*_aim_correction[forearm])

func _walk_foot_target(side:String,phase:float,run_weight:float)->Transform3D:
	var id:int=_bones["Foot_"+side]
	var rest_world:=_skeleton.global_transform*_rest_global[id]
	var direction:=_walk_velocity_world.normalized() if _speed>0.08 else global_basis*_last_walk_direction
	if not _feet.has(side):
		_feet[side]={"last_phase":phase,"stance":not _gait_active or phase<_stance_duty,"anchor":rest_world.origin,"basis":rest_world.basis,"target_basis":rest_world.basis,"target":rest_world.origin,"swing_start":rest_world.origin,"swing_phase":phase,"forced_swing":false,"settling":not _gait_active,"resting":not _gait_active,"settle_time":0.0,"settle_start":rest_world.origin,"settle_end":rest_world.origin,"settle_basis_start":rest_world.basis,"settle_basis_end":rest_world.basis,"step_phase":"stance"}
	var foot:Dictionary=_feet[side]
	var target:Vector3=foot.target
	var basis:Basis=foot.basis
	if not _gait_active:
		if not bool(foot.settling):
			foot.settling=true
			foot.resting=false
			foot.settle_time=0.0
			foot.settle_start=target
			foot.settle_end=rest_world.origin
			foot.settle_basis_start=foot.target_basis
			foot.settle_basis_end=rest_world.basis
			foot.step_phase="settling"
		if bool(foot.resting):
			# Completed steps retain their world anchor. Following rest_world
			# here made a planted boot silently orbit the hip on every yaw tick.
			target=foot.anchor
			basis=foot.basis
			foot.stance=true
			foot.step_phase="stance"
		else:
			foot.settle_time=float(foot.settle_time)+_motion_dt
			var is_turn:=str(foot.step_phase)=="turn_swing"
			var t:=clampf(float(foot.settle_time)/0.18,0.0,1.0)
			if t<0.75:
				foot.settle_end=(foot.settle_end as Vector3).lerp(rest_world.origin,1.0-exp(-18.0*_motion_dt))
				foot.settle_basis_end=(foot.settle_basis_end as Basis).slerp(rest_world.basis,1.0-exp(-18.0*_motion_dt))
			var smooth:=t*t*(3.0-2.0*t)
			var distance:float=(foot.settle_start as Vector3).distance_to(foot.settle_end)
			var clearance:=0.045 if is_turn else minf(0.07,distance*.4)
			target=(foot.settle_start as Vector3).lerp(foot.settle_end,smooth)+Vector3.UP*sin(PI*t)*clearance
			basis=(foot.settle_basis_start as Basis).slerp(foot.settle_basis_end,smooth)
			foot.stance=false
			if t>=1.0:
				foot.anchor=target
				foot.basis=basis
				foot.resting=true
				foot.stance=true
				foot.step_phase="stance"
				if _idle_step_side==side:
					_idle_step_side=""
					_next_idle_step_side="R" if side=="L" else "L"
	else:
		foot.settling=false
		foot.resting=false
		var wrapped:=phase<float(foot.last_phase)
		if wrapped:
			foot.forced_swing=false
			foot.stance=true
			# Correct for the fraction of a frame after the contact boundary.
			foot.anchor=rest_world.origin+direction*_step_span*.5-_walk_velocity_world*(phase/_walk_cycle_hz)
			foot.basis=rest_world.basis
		var should_stand:=phase<_stance_duty and not bool(foot.forced_swing)
		if should_stand:
			var thigh:int=_bones["Thigh_"+side]
			var hip:=_skeleton.to_global(_pose_global[thigh].origin)
			var shin:int=_bones["Shin_"+side]
			var reach:=_rest_global[thigh].origin.distance_to(_rest_global[shin].origin)+_rest_global[shin].origin.distance_to(_rest_global[id].origin)
			if hip.distance_to(foot.anchor)>reach-0.006:
				should_stand=false
				foot.forced_swing=true
		if not should_stand and bool(foot.stance):
			foot.swing_start=foot.target
			foot.swing_phase=phase
			foot.forced_swing=true
		foot.stance=should_stand
		foot.step_phase="stance" if should_stand else "swing"
		if should_stand:
			target=foot.anchor
			basis=foot.basis
		else:
			var t:=clampf((phase-float(foot.swing_phase))/maxf(0.001,1.0-float(foot.swing_phase)),0.0,1.0)
			var remaining:=(1.0-phase)/maxf(_walk_cycle_hz,0.001)
			var landing:=rest_world.origin+_walk_velocity_world*remaining+direction*_step_span*.5
			var smooth:=t*t*(3.0-2.0*t)
			target=(foot.swing_start as Vector3).lerp(landing,smooth)+Vector3.UP*sin(PI*t)*lerpf(0.14,0.23,run_weight)*_gait_weight
			basis=(foot.basis as Basis).slerp(rest_world.basis,smooth)
	# Limit only airborne targets. A contact that would exceed reach has already
	# ended above, so stance points stay fixed rather than silently dragging.
	if not bool(foot.stance):
		var thigh:int=_bones["Thigh_"+side]
		var shin:int=_bones["Shin_"+side]
		var hip:=_skeleton.to_global(_pose_global[thigh].origin)
		var reach:=_rest_global[thigh].origin.distance_to(_rest_global[shin].origin)+_rest_global[shin].origin.distance_to(_rest_global[id].origin)-0.002
		var offset:=target-hip
		if offset.length()>reach:target=hip+offset.normalized()*reach
	foot.last_phase=phase
	foot.target=target
	foot.target_basis=basis
	_feet[side]=foot
	return Transform3D(basis,target)

func _maintain_idle_support()->void:
	# A small knee bend provides room for the pelvis to turn above planted
	# boots. Additional correction only protects currently supporting legs.
	var lower_by:=0.0
	for side in ["L","R"]:
		if not _feet.has(side) or not bool(_feet[side].get("stance",false)):continue
		var thigh:int=_bones["Thigh_"+side]
		var shin:int=_bones["Shin_"+side]
		var ankle:int=_bones["Foot_"+side]
		var hip:=_skeleton.to_global(_pose_global[thigh].origin)
		var anchor:Vector3=_feet[side].anchor
		var reach:=_rest_global[thigh].origin.distance_to(_rest_global[shin].origin)+_rest_global[shin].origin.distance_to(_rest_global[ankle].origin)-0.002
		var horizontal:=Vector2(hip.x-anchor.x,hip.z-anchor.z).length()
		var available_y:=sqrt(maxf(0.0,reach*reach-horizontal*horizontal))
		lower_by=maxf(lower_by,hip.y-anchor.y-available_y)
	if lower_by>0.0:
		var pelvis:int=_bones.Pelvis
		var pose:=_pose_global[pelvis]
		pose.origin+=_skeleton.global_basis.inverse()*Vector3.DOWN*minf(lower_by,0.08)
		_set_global_pose(pelvis,pose)

func _prepare_idle_step()->void:
	if _feet.size()!=2 or not _idle_step_side.is_empty():return
	# Finish any stopping step before beginning a stationary turn step.
	for side in ["L","R"]:
		if not bool(_feet[side].get("resting",false)):return
	var needs_step:=false
	for side in ["L","R"]:
		var foot:Dictionary=_feet[side]
		var desired:=_skeleton.global_transform*_rest_global[_bones["Foot_"+side]]
		var displacement:=desired.origin-(foot.anchor as Vector3)
		var angle:float=(foot.basis as Basis).get_rotation_quaternion().angle_to(desired.basis.get_rotation_quaternion())
		if Vector2(displacement.x,displacement.z).length()>0.18 or angle>deg_to_rad(35.0):needs_step=true
	if not needs_step:return
	var side:=_next_idle_step_side
	var foot:Dictionary=_feet[side]
	var desired:=_skeleton.global_transform*_rest_global[_bones["Foot_"+side]]
	_idle_step_side=side
	foot.resting=false
	foot.stance=false
	foot.settling=true
	foot.settle_time=0.0
	foot.settle_start=foot.target
	foot.settle_end=desired.origin
	foot.settle_basis_start=foot.target_basis
	foot.settle_basis_end=desired.basis
	foot.step_phase="turn_swing"
	_feet[side]=foot

func _pose_fingers()->void:
	for finger in _finger_curls:
		var id:int=finger.bone
		var rest:=_rest_local[id]
		var angle:float=finger.grip if _driving else lerpf(finger.relaxed,finger.grip,0.40*_running_blend)
		_pose_local[id]=Transform3D(rest.basis*Basis(finger.axis,angle),rest.origin)
	_rebuild_globals()

func _pose_driver()->void:
	_rotate_in_actor_space(_bones.Torso,Basis(Vector3.RIGHT,-0.035+sin(_breath_phase)*0.009))
	var torso_pose:=_pose_global[_bones.Torso]
	torso_pose.origin+=_actor_direction_to_skeleton(Vector3.UP*0.0025*sin(_breath_phase))
	_set_global_pose(_bones.Torso,torso_pose)
	for side in [-1,1]:
		var suffix:="L" if side>0 else "R"
		_solve_two_bone("Thigh_"+suffix,"Shin_"+suffix,"Foot_"+suffix,Vector3(DRIVER_HIP.x+side*.12,0.94,-1.62),Vector3(side*.30,1,0))
		_set_global_basis(_bones["Foot_"+suffix],_rest_global[_bones["Foot_"+suffix]].basis)
		var wheel_rotation:=Basis(WHEEL_NORMAL,_steer*STEERING_ANGLE)
		var palm_target:=WHEEL_CENTER+wheel_rotation*Vector3(side*WHEEL_RADIUS,0,0)
		# At the lateral rim the two palms face inward, while the fingers reach
		# across the wheel tube along its axis. Mirrored radial normals keep the
		# real curled fingers from becoming two identically rolled flat hands.
		var target_frame:=wheel_rotation*Basis(Vector3.RIGHT,_wheel_grip_tilt)*_basis_from_forward(-WHEEL_NORMAL,Vector3(-side,0,0))
		var hand_basis:Basis=target_frame*(_palm_grips[suffix].frame as Basis).inverse()
		var wrist_target:Vector3=palm_target-hand_basis*(_palm_grips[suffix].position as Vector3)
		_solve_two_bone("UpperArm_"+suffix,"Forearm_"+suffix,"Hand_"+suffix,wrist_target,Vector3(side*.55,-.85,.35))
		_set_global_basis(_bones["Hand_"+suffix],_skeleton_to_actor.basis.inverse()*hand_basis)
		_hand_targets[suffix]=palm_target

func _solve_two_bone(upper_name:String,lower_name:String,end_name:String,actor_target:Vector3,actor_pole:Vector3)->void:
	var upper:int=_bones[upper_name]
	var lower:int=_bones[lower_name]
	var end:int=_bones[end_name]
	var origin:=_pose_global[upper].origin
	var target:=_skeleton_to_actor.affine_inverse()*actor_target
	var pole:=_actor_direction_to_skeleton(actor_pole)
	var first_length:=_rest_global[upper].origin.distance_to(_rest_global[lower].origin)
	var second_length:=_rest_global[lower].origin.distance_to(_rest_global[end].origin)
	var displacement:=target-origin
	_ik_targets[upper_name]={"distance":displacement.length(),"maximum":first_length+second_length,"overreach":maxf(0.0,displacement.length()-first_length-second_length),"target_actor":actor_target}
	if displacement.length_squared()<0.000001:return
	var direction:=displacement.normalized()
	var distance:=clampf(displacement.length(),absf(first_length-second_length)+0.00001,first_length+second_length-0.00001)
	var along:=(first_length*first_length-second_length*second_length+distance*distance)/(2*distance)
	var height:=sqrt(maxf(0,first_length*first_length-along*along))
	var bend:=pole-direction*pole.dot(direction)
	if bend.length_squared()<0.00001:bend=Vector3.RIGHT-direction*direction.x
	if bend.length_squared()<0.00001:bend=Vector3.UP-direction*direction.y
	var elbow:=origin+direction*along+bend.normalized()*height
	var reachable_target:=origin+direction*distance
	var front:=_actor_direction_to_skeleton(Vector3.FORWARD)
	_set_global_basis(upper,_basis_from_down((elbow-origin).normalized(),front)*_aim_correction[upper])
	_set_global_basis(lower,_basis_from_down((reachable_target-elbow).normalized(),front)*_aim_correction[lower])

func _basis_from_down(direction:Vector3,front:Vector3)->Basis:
	var y:=-direction.normalized()
	var x:=y.cross(-front)
	if x.length_squared()<0.00001:x=y.cross(Vector3.RIGHT)
	x=x.normalized()
	return Basis(x,y,x.cross(y).normalized())

func _basis_from_forward(forward:Vector3,up:Vector3)->Basis:
	var z:=-forward.normalized()
	var x:=up.cross(z).normalized()
	return Basis(x,z.cross(x).normalized(),z)

func debug_snapshot()->Dictionary:
	var positions:Dictionary={}
	var poses:Dictionary={}
	var palms:Dictionary={}
	var targets:Dictionary={}
	var errors:Dictionary={}
	if _loaded:
		for name:String in JOINT_NAMES:
			var pose:=_skeleton.global_transform*_skeleton.get_bone_global_pose(_bones[name])
			positions[name]=pose.origin
			poses[name]=pose
		for suffix in ["L","R"]:
			palms[suffix]=(poses["Hand_"+suffix] as Transform3D)*(_palm_grips[suffix].position as Vector3)
			if _hand_targets.has(suffix):
				targets[suffix]=to_global(_hand_targets[suffix])
				errors[suffix]=(palms[suffix] as Vector3).distance_to(targets[suffix])
	return {"loaded":_loaded,"rig":"skinned","driving":_driving,"phase":_phase,"breath_phase":_breath_phase,"speed":_speed,"walk_cycle_hz":_walk_cycle_hz,"steer":_steer,"gait_weight":_gait_weight,"stance_duty":_stance_duty,"step_span":_step_span,"foot_contacts":_feet.duplicate(true),"ik_targets":_ik_targets.duplicate(true),"animate":_animation_enabled,"head_visible":_show_head,"full_body":_full_body,"first_person_cutaway":_first_person_cutaway,"cutaway_meshes":0,"skin_meshes":_mesh_modes.size(),"bone_count":_rest_local.size(),"model_instances":1 if is_instance_valid(_model) else 0,"state_switches":_state_switches,"body_global":_model.global_transform if is_instance_valid(_model) else Transform3D.IDENTITY,"joints_global":positions,"joint_poses_global":poses,"hand_positions_global":palms,"hand_targets_global":targets,"hand_errors":errors}
