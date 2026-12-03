extends SceneTree
## Independent observation of the actual skeleton; no world, input or save setup.
const Actor=preload("res://scripts/player_visual.gd")
var checks:=0
var failures:Array[String]=[]
var observations:Dictionary={}
var output_path:="res://../evidence/player-presence-v0124.json"

func _initialize()->void:run.call_deferred()
func check(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr(label)

func head_relative_to_torso(skeleton:Skeleton3D)->Basis:
	var head:=skeleton.find_bone("Head")
	var torso:=skeleton.find_bone("Torso")
	var head_delta:=skeleton.get_bone_global_pose(head).basis*skeleton.get_bone_global_rest(head).basis.inverse()
	var torso_delta:=skeleton.get_bone_global_pose(torso).basis*skeleton.get_bone_global_rest(torso).basis.inverse()
	return torso_delta.inverse()*head_delta

func bone_poses(skeleton:Skeleton3D)->Array:
	var poses:Array=[]
	for i in skeleton.get_bone_count():poses.append(skeleton.get_bone_pose(i))
	return poses

func measure(rate:int)->Dictionary:
	var actor:=Actor.new();root.add_child(actor);actor.setup()
	var skeleton:Skeleton3D=actor.find_children("*","Skeleton3D",true,false)[0]
	var node_count:=actor.find_children("*","Node",true,false).size()
	var snapshots:Dictionary={}
	var maximum_yaw:=0.0
	var minimum_yaw:=0.0
	var maximum_speed:=0.0
	var maximum_idle_breath_span:=0.0
	var torso_low:=INF
	var torso_high:=-INF
	var previous:=Basis.IDENTITY
	var all_finite:=true
	var dt:=1.0/rate
	for tick in 24*rate:
		var t:=float(tick)/rate
		var driving:=t>=6.0 and t<14.0
		var steering:=1.0 if t<9.0 else (-1.0 if t<12.0 else 0.0)
		var walking:=t>=14.0 and t<18.0
		var velocity:=Vector3(0,0,-4.6) if walking else Vector3.ZERO
		var pose:=Transform3D.IDENTITY
		pose.origin=Vector3(0,0,-4.6*clampf(t-14.0,0.0,4.0))
		actor.update_actor(dt,pose,Transform3D.IDENTITY,driving,velocity,steering,true,true)
		var head:=head_relative_to_torso(skeleton)
		var forward:=head*Vector3.FORWARD
		var yaw:=atan2(-forward.x,-forward.z)
		maximum_yaw=maxf(maximum_yaw,yaw);minimum_yaw=minf(minimum_yaw,yaw)
		maximum_speed=maxf(maximum_speed,previous.get_rotation_quaternion().angle_to(head.get_rotation_quaternion())/dt)
		previous=head
		if t<6.0:
			var y:=skeleton.get_bone_global_pose(skeleton.find_bone("Torso")).origin.y
			torso_low=minf(torso_low,y);torso_high=maxf(torso_high,y)
		for bone in skeleton.get_bone_count():
			var transform:=skeleton.get_bone_global_pose(bone)
			all_finite=all_finite and transform.origin.is_finite() and transform.basis.is_finite()
		if tick+1 in [3*rate,8*rate,11*rate,17*rate,23*rate]:
			snapshots[str((tick+1)/rate)]={"head":head,"yaw":yaw,"driving":driving}
	maximum_idle_breath_span=torso_high-torso_low
	check(all_finite,str(rate)+"Hz all real bone transforms finite across state changes")
	check(maximum_yaw>0.09 and maximum_yaw<0.145,str(rate)+"Hz visible but bounded positive driver attention")
	check(minimum_yaw<-.09 and minimum_yaw>-.145,str(rate)+"Hz visible but bounded negative driver attention")
	check(absf(float(snapshots["3"].yaw))>0.025 and absf(float(snapshots["3"].yaw))<0.080,str(rate)+"Hz actual idle head turns subtly relative to chest")
	check(absf(float(snapshots["17"].yaw))<0.01,str(rate)+"Hz walking returns attention forward")
	check(maximum_speed<1.2,str(rate)+"Hz head motion has no pose snap at transition or 18s cycle wrap")
	check(maximum_idle_breath_span>.004 and maximum_idle_breath_span<.010,str(rate)+"Hz actual torso breathes within millimetre budget")
	check(actor.find_children("*","Node",true,false).size()==node_count,str(rate)+"Hz no duplicated skin or eye/lid objects")
	check(actor.find_children("*","Skeleton3D",true,false).size()==1,str(rate)+"Hz one continuous player skeleton")
	check(actor.find_children("*","Camera3D",true,false).is_empty(),str(rate)+"Hz presentation creates no camera")
	var before:=bone_poses(skeleton)
	for tick in 90:actor.update_actor(dt,pose_for_end(),Transform3D.IDENTITY,false,Vector3.ZERO,0.0,false,true)
	check(before==bone_poses(skeleton),str(rate)+"Hz paused head torso arms and feet are exactly frozen")
	var result:={"maximum_yaw":maximum_yaw,"minimum_yaw":minimum_yaw,"maximum_angular_speed_radians_s":maximum_speed,"torso_vertical_breath_span_m":maximum_idle_breath_span,"snapshots":snapshots}
	actor.free();return result

func pose_for_end()->Transform3D:
	return Transform3D(Basis.IDENTITY,Vector3(0,0,-18.4))

func run()->void:
	if DisplayServer.get_name()!="headless":quit(2);return
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--output="):output_path=argument.trim_prefix("--output=")
	var save_hash:=FileAccess.get_sha256("res://../saves/slot1.json")
	var runtime_hash:=FileAccess.get_sha256("res://scripts/player_visual.gd")
	var a:=measure(30);var b:=measure(60)
	for time:String in a.snapshots:
		var angle:float=(a.snapshots[time].head as Basis).get_rotation_quaternion().angle_to((b.snapshots[time].head as Basis).get_rotation_quaternion())
		check(angle<.003,"30/60Hz actual head pose agreement at "+time+"s")
	observations={"30hz":a,"60hz":b}
	check(FileAccess.get_sha256("res://../saves/slot1.json")==save_hash,"formal save unchanged")
	check(FileAccess.get_sha256("res://scripts/player_visual.gd")==runtime_hash,"runtime frozen during test")
	var report:={"completed":true,"checks":checks,"passed":checks-failures.size(),"failures":failures,"observations":observations,"runtime_sha256":runtime_hash,"asset_sha256":FileAccess.get_sha256("res://assets/player/survivor.glb"),"scope":"Headless actual skeleton over 24 seconds at 30/60Hz; no mock, no world/save/input initialization. Does not establish native visual naturalness, facial animation or human input."}
	var file:=FileAccess.open(output_path,FileAccess.WRITE);file.store_string(JSON.stringify(report,"\t"));file.close()
	print("PLAYER_PRESENCE_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"output":output_path}))
	quit(0 if failures.is_empty() else 1)
