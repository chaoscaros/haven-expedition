extends Node3D
## Fixed-budget, opaque, world-space weather for Compatibility rendering.
## wind is metres/second. elapsed is the simulation clock in seconds.
## No process callback: the owner explicitly supplies pause/focus/shelter policy.

const SNOW_LIMIT := 192
const STREAK_LIMIT := 16
const FLAG_PANELS := 6
const FIELD_HALF := Vector3(18,10,18)
const FLOW := Vector3(0.8,0.0,0.6)
const SEED := 573912
const GROUND_GUARD_SLOPE := 8.0 # Conservative for this world's continuous rolling terrain.
const VEHICLE_BOUNDS := AABB(Vector3(-1.34,0.1,-2.8),Vector3(2.68,3.0,5.6))

## Optional owner query includes both authored shelters and player-built roofs.
var shelter_test: Callable
var _world: Node3D
var _camera: Camera3D
var _vehicle: Node3D
var _rng := RandomNumberGenerator.new()
var _snow: MultiMeshInstance3D
var _streaks: MultiMeshInstance3D
var _flag: MultiMeshInstance3D
var _mast: MeshInstance3D
var _snow_material: StandardMaterial3D
var _positions: PackedVector3Array=PackedVector3Array()
var _floors: PackedFloat32Array=PackedFloat32Array()
var _floor_samples: PackedVector3Array=PackedVector3Array()
var _sizes: PackedFloat32Array=PackedFloat32Array()
var _phases: PackedFloat32Array=PackedFloat32Array()
var _valid_particles: PackedByteArray=PackedByteArray()
var _line_positions: PackedVector3Array=PackedVector3Array()
var _line_ages: PackedFloat32Array=PackedFloat32Array()
var _line_lives: PackedFloat32Array=PackedFloat32Array()
var _line_floors: PackedFloat32Array=PackedFloat32Array()
var _line_floor_samples: PackedVector3Array=PackedVector3Array()
var _valid_lines: PackedByteArray=PackedByteArray()
var _anchor := Vector3.ZERO
var _bounds_center := Vector3.INF
var _clock := 0.0
var _last_elapsed := -1.0
var _last_intensity := -1.0
var _seeded := false
var _was_sheltered := false
var _ready_visual := false

func setup(world: Node3D,camera: Camera3D) -> void:
	if _ready_visual:return
	_world=world
	_camera=camera
	if world.get_parent():_vehicle=world.get_parent().get_node_or_null("ExpeditionTruck") as Node3D
	_rng.seed=SEED
	_snow_material=_material(Color("d9e3e5"),true)
	_snow=_multimesh("WorldSnow",_snow_mesh(),SNOW_LIMIT,_snow_material)
	_streaks=_multimesh("WindSpindrift",_streak_mesh(),STREAK_LIMIT,_material(Color("a6babd"),true))
	(_streaks.material_override as StandardMaterial3D).cull_mode=BaseMaterial3D.CULL_DISABLED
	_snow.hide()
	_streaks.hide()
	_positions.resize(SNOW_LIMIT)
	_floors.resize(SNOW_LIMIT)
	_floor_samples.resize(SNOW_LIMIT)
	_sizes.resize(SNOW_LIMIT)
	_phases.resize(SNOW_LIMIT)
	_valid_particles.resize(SNOW_LIMIT)
	_line_positions.resize(STREAK_LIMIT)
	_line_ages.resize(STREAK_LIMIT)
	_line_lives.resize(STREAK_LIMIT)
	_line_floors.resize(STREAK_LIMIT)
	_line_floor_samples.resize(STREAK_LIMIT)
	_valid_lines.resize(STREAK_LIMIT)
	# A modest wind pennant beside the existing woodpile, clear of construction/doors.
	_anchor=Vector3(-24.8,_ground(-24.8,2.8)+3.35,2.8)
	var pole := CylinderMesh.new()
	pole.top_radius=0.032
	pole.bottom_radius=0.046
	pole.height=3.35
	pole.radial_segments=8
	_mast=MeshInstance3D.new()
	_mast.name="WindPennantMast"
	_mast.mesh=pole
	_mast.material_override=_material(Color("615c50"),false)
	_mast.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mast.visibility_range_end=100.0
	add_child(_mast)
	_mast.top_level=true
	_mast.global_position=_anchor-Vector3(0,1.675,0)
	var cloth_material := _material(Color("b4824b"),false)
	cloth_material.cull_mode=BaseMaterial3D.CULL_DISABLED
	_flag=_multimesh("WindPennantCloth",_cloth_mesh(),FLAG_PANELS,cloth_material)
	_flag.visibility_range_end=100.0
	_flag.multimesh.visible_instance_count=FLAG_PANELS
	_update_flag(0.0,3.0)
	_ready_visual=true

func update_weather(sample: Dictionary,elapsed: float,delta: float,sheltered: bool,paused: bool) -> void:
	if not _ready_visual or not is_instance_valid(_camera):return
	# Returning before any transform/time/RNG write also freezes on application focus loss.
	if paused:return
	if not is_finite(elapsed) or not is_finite(delta):return
	var dt := clampf(delta,0.0,0.10)
	var intensity := clampf(float(sample.get("intensity",0.0)),0.0,1.0)
	var wind := clampf(float(sample.get("wind",3.0)),0.0,30.0)
	if not is_finite(intensity) or not is_finite(wind):return
	if _last_elapsed>=0.0 and elapsed<_last_elapsed-0.01:
		_rng.seed=SEED
		_seeded=false
	_last_elapsed=elapsed
	_clock=elapsed
	_update_flag(_clock,wind)
	if sheltered:
		_snow.hide()
		_streaks.hide()
		_was_sheltered=true
		return
	var center := _camera.global_position+Vector3(0,2.0,0)
	if not center.is_finite():return
	if _was_sheltered:
		_seeded=false
		_was_sheltered=false
	if not _seeded:_seed_field(center)
	var snow_count := roundi(32.0+160.0*intensity)
	var line_count := roundi(2.0+14.0*intensity)
	_snow.show()
	_streaks.show()
	if absf(intensity-_last_intensity)>0.01:
		_snow_material.albedo_color=Color("c5d4d7").lerp(Color("edf0ed"),intensity)
		_last_intensity=intensity
	if not _bounds_center.is_finite() or center.distance_squared_to(_bounds_center)>1.0:
		var bounds := AABB(center-FIELD_HALF-Vector3.ONE*2.0,FIELD_HALF*2.0+Vector3.ONE*4.0)
		_snow.multimesh.custom_aabb=bounds
		_streaks.multimesh.custom_aabb=bounds
		_bounds_center=center
	var flow_speed := 0.42+wind*0.20
	var drawn_snow := 0
	for i in range(snow_count):
		var p: Vector3=_positions[i]
		var flutter := sin(_clock*1.8+_phases[i])
		p+=FLOW*flow_speed*dt+Vector3(0.17*flutter,-0.62-intensity*0.75,0.12*cos(_clock+_phases[i]))*dt
		var ground_sample: Vector3=_floor_samples[i]
		var horizontal := Vector2(p.x-ground_sample.x,p.z-ground_sample.z).length()
		if p.y<=ground_sample.y+0.20+horizontal*GROUND_GUARD_SLOPE:
			_floors[i]=_ground(p.x,p.z)
			_floor_samples[i]=Vector3(p.x,_floors[i],p.z)
		if _outside(p,center) or p.y<_floors[i]+0.10 or _excluded(p):
			_spawn_snow(i,center,false)
			p=_positions[i]
		else:_positions[i]=p
		var scale := _sizes[i]
		var distance := p.distance_to(_camera.global_position)
		if distance<1.5 or _valid_particles[i]==0:continue # No near-clip or indoor flakes.
		_snow.multimesh.set_instance_transform(drawn_snow,Transform3D(Basis.IDENTITY.scaled(Vector3.ONE*scale),p))
		drawn_snow+=1
	_snow.multimesh.visible_instance_count=drawn_snow
	var direction := Vector3(FLOW.x,-0.08,FLOW.z).normalized()
	var orientation := Basis(Quaternion(Vector3.RIGHT,direction))
	var drawn_lines := 0
	for i in range(line_count):
		_line_ages[i]+=dt
		_line_positions[i]+=direction*(1.5+wind*0.30)*dt
		var p: Vector3=_line_positions[i]
		var ground_sample: Vector3=_line_floor_samples[i]
		var horizontal := Vector2(p.x-ground_sample.x,p.z-ground_sample.z).length()
		if p.y<=ground_sample.y+0.20+horizontal*GROUND_GUARD_SLOPE:
			_line_floors[i]=_ground(p.x,p.z)
			_line_floor_samples[i]=Vector3(p.x,_line_floors[i],p.z)
		if _line_ages[i]>=_line_lives[i] or _outside(_line_positions[i],center) or _line_positions[i].y<_line_floors[i]+0.10 or _excluded(_line_positions[i]):_spawn_streak(i,center,false)
		var envelope := sin(PI*clampf(_line_ages[i]/maxf(_line_lives[i],0.1),0.0,1.0))
		var width := 0.006+intensity*0.007
		if _line_positions[i].distance_to(_camera.global_position)<2.5 or _valid_lines[i]==0 or envelope<0.001:continue
		var basis := orientation.scaled(Vector3(0.32+intensity*0.55,width*envelope,width*envelope))
		_streaks.multimesh.set_instance_transform(drawn_lines,Transform3D(basis,_line_positions[i]))
		drawn_lines+=1
	_streaks.multimesh.visible_instance_count=drawn_lines

func _seed_field(center: Vector3) -> void:
	for i in range(SNOW_LIMIT):
		_sizes[i]=_rng.randf_range(0.025,0.061)
		_phases[i]=_rng.randf()*TAU
		_spawn_snow(i,center,true)
	for i in range(STREAK_LIMIT):_spawn_streak(i,center,true)
	_seeded=true

func _spawn_snow(index: int,center: Vector3,fill: bool) -> void:
	var point := center
	var accepted := false
	var floor_height := 0.0
	for attempt in range(7):
		point=center+Vector3(_rng.randf_range(-17.0,17.0),_rng.randf_range(-5.0,9.0) if fill else _rng.randf_range(5.0,9.0),_rng.randf_range(-17.0,17.0))
		floor_height=_ground(point.x,point.z)
		if point.y>floor_height+0.2 and not _excluded(point):
			accepted=true
			break
	# A fully roofed volume may contain no valid particle space. Keep it above view.
	if not accepted:
		point=center+Vector3(0,FIELD_HALF.y+4.0,0)
		floor_height=_ground(point.x,point.z)
	_positions[index]=point
	_floors[index]=floor_height
	_floor_samples[index]=Vector3(point.x,_floors[index],point.z)
	_valid_particles[index]=1 if accepted else 0

func _spawn_streak(index: int,center: Vector3,fill: bool) -> void:
	var point := center
	var accepted := false
	var floor_height := 0.0
	for attempt in range(6):
		point=center+Vector3(_rng.randf_range(-16.0,16.0),_rng.randf_range(-3.5,5.0),_rng.randf_range(-16.0,16.0))
		floor_height=_ground(point.x,point.z)
		if point.y>floor_height+0.2 and not _excluded(point):
			accepted=true
			break
	if not accepted:
		point=center+Vector3(0,FIELD_HALF.y+4.0,0)
		floor_height=_ground(point.x,point.z)
	_line_positions[index]=point
	_line_floors[index]=floor_height
	_line_floor_samples[index]=Vector3(point.x,_line_floors[index],point.z)
	_valid_lines[index]=1 if accepted else 0
	_line_lives[index]=_rng.randf_range(1.4,2.8)
	_line_ages[index]=_rng.randf()*_line_lives[index] if fill else 0.0

func _ground(x: float,z: float) -> float:
	return float(_world.ground_height(x,z)) if is_instance_valid(_world) and _world.has_method("ground_height") else 0.0

func _excluded(point: Vector3) -> bool:
	if shelter_test.is_valid():
		if bool(shelter_test.call(point)):return true
	elif is_instance_valid(_world) and _world.has_method("shelter_at") and bool(_world.shelter_at(point)):return true
	return is_instance_valid(_vehicle) and VEHICLE_BOUNDS.has_point(_vehicle.to_local(point))

func _outside(point: Vector3,center: Vector3) -> bool:
	var d := (point-center).abs()
	return d.x>FIELD_HALF.x or d.y>FIELD_HALF.y or d.z>FIELD_HALF.z

func _update_flag(time: float,wind: float) -> void:
	var strength := clampf(wind/17.0,0.12,1.4)
	var lateral := Vector3(-FLOW.z,0,FLOW.x)
	var previous := _anchor
	for i in range(FLAG_PANELS):
		var t := float(i+1)/FLAG_PANELS
		var wave := sin(time*(2.4+strength)+i*0.88)*0.18*strength*t
		var end := _anchor+FLOW*(float(i+1)*0.25)+lateral*wave
		end.y+=sin(time*2.05-i*0.74)*0.085*strength*t-0.13*(1.0-strength)*t
		var x := (end-previous).normalized()
		var z := x.cross(Vector3.UP).normalized()
		var y := z.cross(x).normalized()
		var basis := Basis(x,y,z).scaled(Vector3(previous.distance_to(end),0.34*(1.0-t*0.35),1))
		_flag.multimesh.set_instance_transform(i,Transform3D(basis,(end+previous)*0.5-Vector3(0,0.15,0)))
		previous=end

func _material(color: Color,unshaded: bool) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color=color
	material.roughness=1.0
	if unshaded:material.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	return material

func _multimesh(label: String,mesh: Mesh,count: int,material: Material) -> MultiMeshInstance3D:
	var multi := MultiMesh.new()
	multi.transform_format=MultiMesh.TRANSFORM_3D
	multi.mesh=mesh
	multi.instance_count=count
	multi.visible_instance_count=0
	var node := MultiMeshInstance3D.new()
	node.name=label
	# These world-space instances are advanced by main._process, not physics ticks.
	# Opt out locally before their first instance transform is submitted.
	node.physics_interpolation_mode=Node.PHYSICS_INTERPOLATION_MODE_OFF
	node.multimesh=multi
	node.material_override=material
	node.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	node.top_level=true
	node.global_transform=Transform3D.IDENTITY
	return node

func _mesh(vertices: Array[Vector3]) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for point: Vector3 in vertices:st.add_vertex(point)
	st.generate_normals()
	return st.commit()

func _snow_mesh() -> ArrayMesh:
	var top := Vector3(0,1,0)
	var bottom := Vector3(0,-1,0)
	var ring := [Vector3.RIGHT,Vector3.FORWARD,Vector3.LEFT,Vector3.BACK]
	var vertices: Array[Vector3]=[]
	for i in range(4):
		var j := (i+1)%4
		vertices.append_array([top,ring[j],ring[i],bottom,ring[i],ring[j]])
	return _mesh(vertices)

func _streak_mesh() -> ArrayMesh:
	return _mesh([Vector3(-0.5,-0.5,0),Vector3(0.5,0.5,0),Vector3(-0.5,0.5,0),Vector3(-0.5,-0.5,0),Vector3(0.5,-0.5,0),Vector3(0.5,0.5,0),Vector3(-0.5,0,-0.5),Vector3(-0.5,0,0.5),Vector3(0.5,0,0.5),Vector3(-0.5,0,-0.5),Vector3(0.5,0,0.5),Vector3(0.5,0,-0.5)])

func _cloth_mesh() -> ArrayMesh:
	return _mesh([Vector3(-0.5,-0.5,0),Vector3(0.5,0.5,0),Vector3(-0.5,0.5,0),Vector3(-0.5,-0.5,0),Vector3(0.5,-0.5,0),Vector3(0.5,0.5,0)])

func debug_snapshot() -> Dictionary:
	return {"snow_capacity":SNOW_LIMIT,"snow_visible":_snow.multimesh.visible_instance_count,"streak_capacity":STREAK_LIMIT,"streak_visible":_streaks.multimesh.visible_instance_count,"snow_layer_visible":_snow.visible,"streak_layer_visible":_streaks.visible,"flag_panels":FLAG_PANELS,"clock":_clock,"rng_state":_rng.state,"seeded":_seeded,"opaque_mesh_batches":4,"uses_transparency":false,"shelter_particle_checks":true}
