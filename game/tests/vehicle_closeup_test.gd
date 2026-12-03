extends SceneTree
## CPU resource, articulation and real-speed gauge contract; no pixel claims.
var checks:=0
var failures:Array[String]=[]
var output:="res://../evidence/vehicle-closeup-v0124.json"
func _initialize()->void:run.call_deferred()
func check(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr(label)
func run()->void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output="):output=arg.trim_prefix("--output=")
	var visual=load("res://scripts/vehicle_visual.gd").new()
	root.add_child(visual);visual.setup()
	check(visual._wheels.size()==4 and visual._spins.size()==4,"four established wheel articulation groups")
	check(not visual.is_processing() and not visual.is_physics_processing(),"visual adds no independent frame callback")
	check(visual.find_children("*","CollisionObject3D",true,false).is_empty(),"visual adds no collision")
	check(visual.find_children("*","Light3D",true,false).size()==3,"only the existing two headlights and work light")
	var m:Dictionary=visual._materials
	for key in ["olive","paint_faded","orange"]:
		check(m[key].get_shader_parameter("bump_amount")==0.0,"no embossed microbump on "+key)
		check(m[key].get_shader_parameter("metalness")==0.0,"dielectric paint "+key)
	check(m.edge.get_shader_parameter("metalness")>.8,"exposed metal has metallic response")
	check(m.seat.get_shader_parameter("base_roughness")>.85,"seat remains rough cloth")
	check(m.rubber.get_shader_parameter("surface_specular")<.3,"rubber restrained reflection")
	check(m.seat.get_shader_parameter("cloth_surface"),"cloth material separately identified")
	check(m.seat.get_shader_parameter("seat_surface"),"seat upholstery inset and vinyl bolsters separately identified")
	var final_body_materials:Dictionary={}
	for mi in visual._body.find_children("*","MeshInstance3D",true,false):
		for surface in mi.mesh.get_surface_count():
			var active=mi.get_active_material(surface)
			if not active is ShaderMaterial:continue
			final_body_materials[active.resource_name]=true
			if active.resource_name in ["Vehicle olive","Vehicle paint_faded","Vehicle orange"]:
				check(active.shader.resource_path=="res://assets/vehicle/vehicle_surface.gdshader","actual painted mesh uses production surface shader "+str(mi.name))
				check(active.get_shader_parameter("bump_amount")==0.0,"actual imported painted mesh has no bump "+str(mi.name))
	for key in ["Vehicle olive","Vehicle paint_faded","Vehicle seat","Vehicle rubber","Vehicle glass"]:
		check(final_body_materials.has(key),"actual body override covers "+key)
	var states:Array=[]
	for speed in [0.0,8.333333,16.666667,33.333333,-8.333333]:
		visual.update_visual(0.0,speed,0.4,0.0,{})
		var angle:float=visual._speed_needle.rotation.z
		check(absf(angle-deg_to_rad(135-clampf(absf(speed)*3.6/120,0,1)*270))<.00001,"needle follows real signed speed magnitude "+str(speed))
		check(absf(visual._wheels[0].rotation.y-.184)<.00001,"steering articulation unchanged "+str(speed))
		states.append({"speed_mps":speed,"needle_degrees":rad_to_deg(angle)})
	check(visual._speed_needle.position.is_equal_approx(Vector3(-.43,1.60,-1.633)),"needle behind steering and hand volume")
	var report:={"checks":checks,"passed":checks-failures.size(),"failures":failures,"speed_states":states,"final_body_materials":final_body_materials.keys(),"geometry_budget":visual.visual_budget,"scope":"CPU actual vehicle scene and final MeshInstance overrides; no GPU shader or image acceptance. Zero bump does not prove diagonal shadow artifacts absent."}
	var f:=FileAccess.open(output,FileAccess.WRITE);f.store_string(JSON.stringify(report,"\t"));f.close()
	visual.free();print(JSON.stringify(report));quit(0 if failures.is_empty() else 1)
