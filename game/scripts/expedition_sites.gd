extends Node3D
## Physical resource stations. Simulation alone owns rewards, preparation and persistence.
## setup after HavenWorld.build_world; positions returned by get_points are world positions.

var nodes: Dictionary = {}
var _world: Node3D
var _materials: Dictionary = {}
var _visuals: Dictionary = {}
var _prepared: Dictionary = {}
var _taken: Dictionary = {}
var _signatures: Dictionary = {}
var _active := ""
var _working := ""
var _ring: MeshInstance3D
var _font: SystemFont
var _station_bodies: Dictionary = {}

const GROUPS = ["unique","parts","supply"]
const OFFSETS = {
	"A":[Vector3(0,0,-10),Vector3(3.5,0,-5.5),Vector3(-7.5,0,2.2)],
	"B":[Vector3(1,0,-7),Vector3(-5,0,0),Vector3(6,0,-0.5)],
	"C":[Vector3(1,0,-9),Vector3(7,0,-3),Vector3(-6,0,3)]
}
const UNIQUE_NAMES = {"A":"绞盘卷筒","B":"电动吊装设备","C":"机床模块"}
const PREPARE_LABELS = {"A":"解开卷筒固定绑带","B":"拆下吊装固定件","C":"松开机床地脚螺栓"}
const PREPARE_SECONDS = {"A":4.0,"B":7.0,"C":10.0}

func setup(world: Node3D) -> void:
	if not nodes.is_empty():return
	_world=world
	_font=SystemFont.new()
	_font.font_names=PackedStringArray(["Microsoft YaHei UI","Microsoft YaHei","Noto Sans CJK SC"])
	for key in ["wood","wood_dark","wood_light","steel","iron","black","canvas","yellow","white","rust","glow"]:
		_materials[key]=world.surface_material(key)
	_make_interior_materials()
	for site in ["A","B","C"]:
		_dress_interior(site)
		for index in range(GROUPS.size()):
			var group: String=GROUPS[index]
			var id: String=site+"_"+group
			var unique := group=="unique"
			var position: Vector3=world.locations[site]+OFFSETS[site][index]
			var title: String=UNIQUE_NAMES[site] if unique else ("机材分拣台" if group=="parts" else "建材与燃料区")
			nodes[id]={"site":site,"resources":[] if unique else (["S","M","E"] if group=="parts" else ["P","F"]),"unique":unique,"title":title,"prompt":"E 检查 "+title,"position":position,"prepare_label":PREPARE_LABELS[site] if unique else "","prepare_seconds":PREPARE_SECONDS[site] if unique else 0.0}
			_make_station(id,site,group,position)
	_make_fixed_equipment_collisions()
	_ring=MeshInstance3D.new()
	_ring.name="ActiveStationRing"
	var torus := TorusMesh.new()
	torus.inner_radius=0.97
	torus.outer_radius=1.025
	torus.rings=32
	torus.ring_segments=6
	_ring.mesh=torus
	var highlight := StandardMaterial3D.new()
	highlight.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	highlight.albedo_color=Color("d6ae68")
	_ring.material_override=highlight
	_ring.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ring.hide()
	add_child(_ring)

func get_points() -> Dictionary:
	return nodes

func interaction_collision_rids(id: String) -> Array[RID]:
	# Only the inspected station is transparent to its interaction ray. Shelves,
	# neighbouring stations and the original building remain real occluders.
	var result: Array[RID]=[]
	for body: StaticBody3D in _station_bodies.get(id,[]):
		result.append(body.get_rid())
	return result

func _make_station(id: String,site: String,group: String,point: Vector3) -> void:
	var station := Node3D.new()
	station.name=id
	add_child(station)
	station.global_position=point
	var fixtures := Node3D.new()
	station.add_child(fixtures)
	var payload := Node3D.new()
	station.add_child(payload)
	var contents: Dictionary={}
	var fasteners: Array=[]
	if group=="unique":
		_pallet(fixtures,Vector3.ZERO,Vector2(2.6,1.5) if site=="C" else Vector2(1.55,1.1))
		_work_light(station,fixtures,site)
		for side in [-1.0,1.0]:
			_box(fixtures,Vector3(side*1.40,0.05,0.20),Vector3(0.065,0.015,1.75),"yellow")
			_box(fixtures,Vector3(side*0.99,0.05,1.05),Vector3(0.88,0.015,0.065),"yellow")
		if site=="A":_winch(payload,fasteners)
		elif site=="B":_hoist(payload,fasteners)
		else:_machine(payload,fasteners)
	else:
		if group=="parts":
			_table(fixtures)
			for resource in ["S","M","E"]:
				var content := Node3D.new()
				content.name="Contents_"+resource
				payload.add_child(content)
				contents[resource]=content
				_parts_content(content,resource)
		else:
			_pallet(fixtures,Vector3(-0.62,0,0),Vector2(1.25,1.15))
			# The empty crate and drum cradle remain after their contents leave.
			for x in [-1.18,-0.06]:_box(fixtures,Vector3(x,0.48,0),Vector3(0.09,0.67,1.03),"wood_dark")
			_box(fixtures,Vector3(-0.62,0.48,-0.49),Vector3(1.2,0.67,0.09),"wood_dark")
			for resource in ["P","F"]:
				var content := Node3D.new()
				content.name="Contents_"+resource
				payload.add_child(content)
				contents[resource]=content
				_supply_content(content,resource)
	var tag := "01 设备" if group=="unique" else ("02 机材 / S·M·E" if group=="parts" else "03 补给 / P·F")
	_box(fixtures,Vector3(-1.2,0.65,0.72),Vector3(0.065,1.3,0.065),"iron")
	_box(fixtures,Vector3(-1.2,1.30,0.72),Vector3(1.20,0.40,0.06),"wood_dark")
	var sign := _label(station,site+" / "+tag,Vector3(-1.2,1.30,0.758),0.006)
	var status := _label(station,nodes[id].title,Vector3(0,1.65,0.25),0.0025)
	status.billboard=BaseMaterial3D.BILLBOARD_ENABLED
	status.visibility_range_end=12.0
	var bodies := _make_station_collisions(id,site,group,fixtures,payload,contents)
	_merge(fixtures)
	_merge(payload)
	for content: Node3D in contents.values():_merge(content)
	_visuals[id]={"station":station,"payload":payload,"contents":contents,"fasteners":fasteners,"status":status,"sign":sign,"fixed_body":bodies.fixed,"movable_bodies":bodies.movable}

func _collision_body(parent: Node3D,id: String,role: String) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name="Collision_"+role
	body.set_meta("station_id",id)
	body.set_meta("collision_role",role)
	parent.add_child(body)
	if not id.is_empty():
		if not _station_bodies.has(id):_station_bodies[id]=[]
		_station_bodies[id].append(body)
	return body

func _collision_box(body: StaticBody3D,p: Vector3,size: Vector3) -> void:
	var node := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size=size
	node.shape=shape
	node.position=p
	body.add_child(node)

func _collision_cylinder(body: StaticBody3D,p: Vector3,radius: float,height: float,rotation := Vector3.ZERO) -> void:
	var node := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius=radius
	shape.height=height
	node.shape=shape
	node.position=p
	node.rotation=rotation
	body.add_child(node)

func _set_body_present(body: StaticBody3D,present: bool) -> void:
	# Refresh can be called from a physics callback. Apply once at the safe boundary;
	# the same resource group owns both mesh visibility and all its collision shapes.
	for shape: CollisionShape3D in body.get_children():
		shape.set_deferred("disabled",not present)

func _make_station_collisions(id: String,site: String,group: String,fixtures: Node3D,payload: Node3D,contents: Dictionary) -> Dictionary:
	var fixed := _collision_body(fixtures,id,"fixed")
	var movable: Dictionary={}
	# Thin real sign, not a broad blocker around the interaction point.
	_collision_box(fixed,Vector3(-1.2,0.65,0.72),Vector3(0.065,1.3,0.065))
	_collision_box(fixed,Vector3(-1.2,1.30,0.72),Vector3(1.2,0.4,0.06))
	if group=="unique":
		var size := Vector2(2.6,1.5) if site=="C" else Vector2(1.55,1.1)
		_collision_box(fixed,Vector3(0,0.11,0),Vector3(size.x,0.22,size.y))
		var body := _collision_body(payload,id,"unique")
		movable["unique"]=body
		if site=="A":
			_collision_box(body,Vector3(0,0.28,0),Vector3(1.02,0.14,0.82))
			for x in [-0.5,0.5]:_collision_box(body,Vector3(x,0.49,0),Vector3(0.1,0.47,0.72))
			_collision_cylinder(body,Vector3(0,0.65,0),0.278,0.58,Vector3(PI*0.5,0,0))
			for z in [-0.32,0.32]:_collision_cylinder(body,Vector3(0,0.65,z),0.38,0.055,Vector3(PI*0.5,0,0))
		elif site=="B":
			_collision_box(body,Vector3(0,0.77,0),Vector3(0.85,0.69,0.6))
			_collision_cylinder(body,Vector3(0.55,0.77,0),0.25,0.45,Vector3(0,0,PI*0.5))
			_collision_cylinder(body,Vector3(0.05,1.28,0),0.205,0.055,Vector3(PI*0.5,0,0))
		else:
			_collision_box(body,Vector3(0,0.39,0),Vector3(2.25,0.35,1.18))
			_collision_box(body,Vector3(0,0.68,-0.08),Vector3(2.12,0.27,0.62))
			_collision_box(body,Vector3(-0.73,1.12,-0.08),Vector3(0.62,0.9,0.78))
			_collision_box(body,Vector3(0.73,0.98,-0.08),Vector3(0.43,0.58,0.52))
			_collision_cylinder(body,Vector3(0.03,1.19,-0.08),0.12,1.37,Vector3(0,0,PI*0.5))
			_collision_cylinder(body,Vector3(-0.37,1.19,-0.08),0.27,0.2,Vector3(0,0,PI*0.5))
			_collision_box(body,Vector3(0.08,0.98,0.27),Vector3(0.52,0.35,0.45))
			_collision_cylinder(body,Vector3(0.08,1,0.55),0.195,0.06,Vector3(PI*0.5,0,0))
	elif group=="parts":
		_collision_box(fixed,Vector3(0,0.92,0),Vector3(2.1,0.12,0.88))
		_collision_box(fixed,Vector3(0,0.34,0),Vector3(1.9,0.08,0.72))
		for x in [-0.91,0.91]:
			for z in [-0.31,0.31]:_collision_box(fixed,Vector3(x,0.45,z),Vector3(0.1,0.9,0.1))
		for resource: String in contents:
			var body := _collision_body(contents[resource],id,resource)
			movable[resource]=body
			var x: float={"S":-0.66,"M":0.0,"E":0.66}[resource]
			_collision_box(body,Vector3(x,1.16 if resource=="S" else 1.21,0),Vector3(0.60,0.40,0.55) if resource=="S" else Vector3(0.49,0.50,0.40))
	else:
		_collision_box(fixed,Vector3(-0.62,0.11,0),Vector3(1.25,0.22,1.15))
		for x in [-1.18,-0.06]:_collision_box(fixed,Vector3(x,0.48,0),Vector3(0.09,0.67,1.03))
		_collision_box(fixed,Vector3(-0.62,0.48,-0.49),Vector3(1.2,0.67,0.09))
		for resource: String in contents:
			var body := _collision_body(contents[resource],id,resource)
			movable[resource]=body
			if resource=="P":_collision_box(body,Vector3(-0.62,0.46,0),Vector3(1.03,0.55,0.87))
			else:
				_collision_cylinder(body,Vector3(0.58,0.55,0),0.348,0.97)
				_collision_box(body,Vector3(1.08,0.34,0.27),Vector3(0.25,0.60,0.23))
	return {"fixed":fixed,"movable":movable}

func _make_fixed_equipment_collisions() -> void:
	# These dimensions follow world._shelf and the original Blender generator.
	# Compound shapes preserve shelf gaps and aisles; existing world machine boxes
	# and lift posts already collide and must not receive duplicates here.
	var fixed := Node3D.new()
	fixed.name="FixedEquipmentCollisions"
	add_child(fixed)
	for x in [-8.0,8.0]:
		for z in [-9.0,-3.0]:_shelf_collision(fixed,"A",Vector3(x,0,z),4.8,1.5)
	_shelf_collision(fixed,"B",Vector3(-7,0,-7),4.0,1.1)
	var a := _collision_body(fixed,"","A_imported_depot")
	a.position=_world.locations.A+Vector3(9,0,0)
	for p in [Vector3.ZERO,Vector3(1.6,0,-0.2)]:
		_collision_box(a,p+Vector3(0,0.13,0),Vector3(1.2,0.25,1.04))
	for p in [Vector3(-0.25,0.78,0),Vector3(0.4,0.78,-0.1),Vector3(1.4,0.78,-0.2)]:_collision_cylinder(a,p,0.358,1.04)
	_collision_box(a,Vector3(2.1,0.55,0.5),Vector3(1.1,0.8,0.75))
	# GLB uses Blender (x,y,z)->Godot (x,z,-y), metre for metre.
	var b := _collision_body(fixed,"","B_imported_compressor")
	b.position=_world.locations.B+Vector3(8,0,-8)
	_collision_cylinder(b,Vector3(0,0.62,0),0.38,1.5,Vector3(0,0,PI*0.5))
	_collision_box(b,Vector3(0,1.12,0),Vector3(0.62,0.38,0.48))
	for x in [-0.68,0.68]:
		for z in [-0.37,0.37]:_collision_cylinder(b,Vector3(x,0.24,z),0.22,0.12,Vector3(PI*0.5,0,0))
	_collision_cylinder(b,Vector3(2,0.475,0),0.395,0.90)
	_collision_box(b,Vector3(0,0.8,-1.5),Vector3(1.3,0.07,0.75))
	for x in [-0.53,0.53]:
		for z in [-1.2,-1.8]:_collision_box(b,Vector3(x,0.43,z),Vector3(0.04,0.75,0.04))
	for side in [-1.0,1.0]:
		var arm := _collision_body(fixed,"","B_lift_arm")
		arm.position=_world.locations.B+Vector3(side*6.8,0.3,-4)
		_collision_box(arm,Vector3.ZERO,Vector3(2.4,0.28,0.36))
	var c := _collision_body(fixed,"","C_imported_pump")
	c.position=_world.locations.C+Vector3(-9,0,-5)
	_collision_box(c,Vector3(0,0.16,0),Vector3(2.8,0.30,1.8))
	_collision_cylinder(c,Vector3(-0.55,0.7,0),0.38,1.1,Vector3(0,0,PI*0.5))
	_collision_cylinder(c,Vector3(0.4,0.7,0),0.42,0.7,Vector3(0,0,PI*0.5))
	_collision_cylinder(c,Vector3(0.8,1.25,0),0.12,1.0)
	_collision_box(c,Vector3(1.6,0.65,-0.65),Vector3(0.16,1.3,0.16))
	_collision_box(c,Vector3(1.6,1.45,-0.65),Vector3(0.65,0.55,0.3))
	for z in [-1.2,-1.55]:_collision_cylinder(c,Vector3(0,0.3,z),0.16,3.4,Vector3(0,0,PI*0.5))

func _shelf_collision(parent: Node3D,site: String,p: Vector3,width: float,depth: float) -> void:
	var body := _collision_body(parent,"",site+"_shelf")
	body.position=_world.locations[site]+p
	for x in [-width*0.5,width*0.5]:
		for z in [-depth*0.5,depth*0.5]:_collision_box(body,Vector3(x,1.3,z),Vector3(0.1,2.6,0.1))
	for y in [0.2,1.0,1.8,2.6]:_collision_box(body,Vector3(0,y,0),Vector3(width+0.12,0.08,depth+0.12))
	for i in range(5):_collision_box(body,Vector3(-width*0.3+(i%3)*width*0.3,0.48+(i/3)*1.6,0),Vector3(width*0.22,0.48,depth*0.8))

func _make_interior_materials() -> void:
	var wear := NoiseTexture2D.new()
	wear.width=256
	wear.height=256
	wear.seamless=true
	wear.generate_mipmaps=true
	var noise := FastNoiseLite.new()
	noise.seed=61928
	noise.frequency=0.065
	noise.fractal_octaves=3
	wear.noise=noise
	var ramp := Gradient.new()
	ramp.colors=PackedColorArray([Color(0.49,0.52,0.50),Color(0.93,0.94,0.91)])
	wear.color_ramp=ramp
	var panel := StandardMaterial3D.new()
	panel.albedo_color=Color("78817c")
	panel.albedo_texture=wear
	panel.roughness=0.94
	panel.metallic=0.08
	panel.uv1_triplanar=true
	panel.uv1_world_triplanar=true
	panel.uv1_scale=Vector3.ONE*0.52
	_materials["wall_panel"]=panel
	var kick := panel.duplicate() as StandardMaterial3D
	kick.albedo_color=Color("424c48")
	_materials["wall_kick"]=kick

func _dress_interior(site: String) -> void:
	var dimensions: Vector3={"A":Vector3(24,6.5,20),"B":Vector3(22,5.5,17),"C":Vector3(28,8,24)}[site]
	var half := dimensions.x*0.5
	var back := -dimensions.z*0.5-4.0
	var details := Node3D.new()
	details.name="InteriorDressing_"+site
	add_child(details)
	details.global_position=_world.locations[site]
	# Waist-height protection and regular ribs break up the hall without closing aisles.
	_box(details,Vector3(0,0.43,back+0.17),Vector3(dimensions.x-0.3,0.82,0.08),"wall_kick")
	_box(details,Vector3(0,1.58,back+0.17),Vector3(dimensions.x-0.3,1.42,0.075),"wall_panel")
	_box(details,Vector3(0,2.32,back+0.22),Vector3(dimensions.x-0.25,0.09,0.12),"steel")
	for side in [-1.0,1.0]:
		_box(details,Vector3(side*(half-0.17),0.43,-4),Vector3(0.08,0.82,dimensions.z-0.35),"wall_kick")
		_box(details,Vector3(side*(half-0.17),1.58,-4),Vector3(0.075,1.42,dimensions.z-0.35),"wall_panel")
		_box(details,Vector3(side*(half-0.22),2.32,-4),Vector3(0.12,0.09,dimensions.z-0.35),"steel")
	for x in range(int(-half+2),int(half),3):
		_box(details,Vector3(x,dimensions.y*0.50,back+0.24),Vector3(0.11,dimensions.y-0.15,0.18),"steel")
	# A rear cable tray and numbered inventory board communicate the hall's function.
	_box(details,Vector3(0,dimensions.y-0.85,back+0.34),Vector3(dimensions.x-0.5,0.16,0.22),"iron")
	var board_x := -dimensions.x*0.23
	_box(details,Vector3(board_x,2.78,back+0.29),Vector3(2.25,0.70,0.08),"wood_dark")
	var board_text: String={"A":"北岭仓储 / 机材库\n01 卷筒 · 02 零件 · 03 补给","B":"吊装检修 / 先解除固定\n机材回收区","C":"重件待运 / 保留回程出口\n机床与运输物资"}[site]
	_label(details,board_text,Vector3(board_x,2.78,back+0.34),0.0045)
	# Wall-mounted parts boards occupy existing wall space, never the walking lane.
	var notice_x := dimensions.x*0.27
	_box(details,Vector3(notice_x,2.72,back+0.29),Vector3(1.8,0.85,0.09),"wood_dark")
	for i in range(5):
		_box(details,Vector3(notice_x-0.65+i*0.31,2.72,back+0.36),Vector3(0.055,0.48,0.07),"steel",Vector3(0,0,(i-2)*0.07))
	_merge(details)

func _work_light(station: Node3D,fixtures: Node3D,site: String) -> void:
	var ceiling: float={"A":8.2,"B":7.1,"C":9.6}[site]
	var height := 3.5
	_box(fixtures,Vector3(0,height,0),Vector3(0.88,0.15,0.34),"iron")
	_box(fixtures,Vector3(0,height-0.084,0),Vector3(0.69,0.02,0.23),"glow")
	_cylinder(fixtures,Vector3(0,(ceiling+height)*0.5,0),0.018,ceiling-height,"iron")
	var light := OmniLight3D.new()
	light.name="SalvageWorkLight"
	light.position=Vector3(0,height-0.22,0)
	light.light_color=Color("ffe2b6") if site=="A" else Color("dce8e9")
	light.light_energy=0.85
	light.omni_range=7.5
	light.shadow_enabled=false
	light.distance_fade_enabled=true
	light.distance_fade_begin=60.0
	light.distance_fade_length=25.0
	station.add_child(light)

func refresh(state: Dictionary) -> void:
	var sites: Dictionary=state.get("sites",{})
	for id: String in nodes:
		var spec: Dictionary=nodes[id]
		var site: Dictionary=sites.get(spec.site,{})
		var remaining: Dictionary=site.get("remaining",{})
		var taken: bool=bool(site.get("unique_taken",false))
		var prepared: bool=bool(site.get("prepared",false)) or taken
		_prepared[id]=prepared if spec.unique else true
		_taken[id]=taken if spec.unique else false
		var plan:Dictionary=state.get("salvage_plan",{})
		var planned:bool=plan.get("phase","")=="assigned" and id==str(plan.get("site",""))+"_parts"
		var signature := str(taken,"|",prepared,"|",remaining,"|",planned)
		if _signatures.get(id,"")==signature:continue
		_signatures[id]=signature
		var visual: Dictionary=_visuals[id]
		if spec.unique:
			visual.payload.visible=not taken
			_set_body_present(visual.movable_bodies.unique,not taken)
			_set_fasteners(id,1.0 if prepared else 0.0)
			visual.status.text="已运走" if taken else ("已解除固定" if prepared else spec.title)
		else:
			var left := 0
			for resource: String in spec.resources:
				var quantity := int(remaining.get(resource,0))
				visual.contents[resource].visible=quantity>0
				_set_body_present(visual.movable_bodies[resource],quantity>0)
				left+=quantity
			visual.status.text=spec.title+(" · 已搬空" if left==0 else " · 有物资")
			if planned:visual.status.text=spec.title+" · 回收计划作业点"
		visual.status.modulate=Color("a5aaa5") if (taken if spec.unique else visual.status.text.ends_with("已搬空")) else Color("e8d7ae")

func set_active(node_id: String) -> void:
	if _active==node_id:return
	_active=node_id
	if not is_instance_valid(_ring):return
	_ring.visible=nodes.has(node_id)
	if _ring.visible:_ring.global_position=nodes[node_id].position+Vector3(0,0.075,0)

func set_work(node_id: String,progress: float,truck_transform: Transform3D,phase: String="load") -> void:
	if not _working.is_empty() and _working!=node_id:_reset_work(_working)
	if progress<0.0 or not _visuals.has(node_id):
		if _visuals.has(node_id):_reset_work(node_id)
		elif not _working.is_empty():_reset_work(_working)
		_working=""
		return
	_working=node_id
	var p := clampf(progress,0.0,1.0)
	var visual: Dictionary=_visuals[node_id]
	if phase=="prepare":
		_set_fasteners(node_id,1.0 if _prepared.get(node_id,false) else p)
		visual.payload.position=Vector3.ZERO
	else:
		_set_fasteners(node_id,1.0 if _prepared.get(node_id,false) else 0.0)
		var direction: Vector3=truck_transform.origin-nodes[node_id].position
		direction.y=0
		if direction.length_squared()>0.001:direction=direction.normalized()
		# A bounded lift/slide communicates handling; only Simulation completes transfer.
		var lift := 0.10 if nodes[node_id].site=="C" and nodes[node_id].unique else 0.21
		visual.payload.position=direction*(p*0.42)+Vector3(0,sin(p*PI*0.5)*lift,0)

func _reset_work(id: String) -> void:
	if not _visuals.has(id):return
	_visuals[id].payload.position=Vector3.ZERO
	_set_fasteners(id,1.0 if _prepared.get(id,false) else 0.0)

func _set_fasteners(id: String,progress: float) -> void:
	for item: Dictionary in _visuals[id].fasteners:
		item.node.position=item.origin+item.travel*progress
		item.node.rotation=item.rotation+item.turn*progress

func _fastener(parent: Node3D,items: Array,position: Vector3,size: Vector3,travel: Vector3,turn: Vector3,material: String="iron") -> void:
	var node := _box(parent,position,size,material)
	# Separate widgets remain unbatched because only these rigid pieces animate.
	node.set_meta("moving_fastener",true)
	items.append({"node":node,"origin":position,"rotation":Vector3.ZERO,"travel":travel,"turn":turn})

func _winch(parent: Node3D,items: Array) -> void:
	var axis := Vector3(PI*0.5,0,0)
	_cylinder(parent,Vector3(0,0.65,0),0.23,0.58,"iron",axis)
	for z in [-0.32,0.32]:_cylinder(parent,Vector3(0,0.65,z),0.38,0.055,"steel",axis)
	for i in range(7):_torus(parent,Vector3(0,0.65,-0.24+i*0.08),0.235,0.278,"black",axis)
	_box(parent,Vector3(0,0.28,0),Vector3(1.02,0.14,0.82),"steel")
	for x in [-0.50,0.50]:_box(parent,Vector3(x,0.49,0),Vector3(0.10,0.47,0.72),"yellow")
	for side in [-1.0,1.0]:_fastener(parent,items,Vector3(side*0.33,0.96,0),Vector3(0.09,0.08,0.86),Vector3(side*0.26,-0.22,0),Vector3(0,0,side*0.85),"canvas")

func _hoist(parent: Node3D,items: Array) -> void:
	_box(parent,Vector3(0,0.77,0),Vector3(0.85,0.69,0.60),"yellow")
	_cylinder(parent,Vector3(0.55,0.77,0),0.25,0.45,"iron",Vector3(0,0,PI*0.5))
	for z in [-0.22,0.22]:_box(parent,Vector3(-0.12,0.79,z),Vector3(0.92,0.12,0.08),"steel")
	_torus(parent,Vector3(0.05,1.28,0),0.15,0.205,"iron",Vector3(PI*0.5,0,0))
	for i in range(4):_torus(parent,Vector3(-0.27,0.50-i*0.075,0.34),0.035,0.057,"iron",Vector3(PI*0.5,PI*0.5*(i%2),0))
	for side in [-1.0,1.0]:_fastener(parent,items,Vector3(side*0.48,0.43,0),Vector3(0.16,0.35,0.86),Vector3(side*0.25,-0.10,0),Vector3(0,0,side*0.85),"steel")

func _machine(parent: Node3D,items: Array) -> void:
	_box(parent,Vector3(0,0.39,0),Vector3(2.25,0.35,1.18),"steel")
	_box(parent,Vector3(0,0.68,-0.08),Vector3(2.12,0.27,0.62),"iron")
	_box(parent,Vector3(-0.73,1.12,-0.08),Vector3(0.62,0.90,0.78),"canvas")
	_box(parent,Vector3(0.73,0.98,-0.08),Vector3(0.43,0.58,0.52),"canvas")
	_cylinder(parent,Vector3(0.03,1.19,-0.08),0.12,1.37,"steel",Vector3(0,0,PI*0.5))
	_cylinder(parent,Vector3(-0.37,1.19,-0.08),0.27,0.20,"iron",Vector3(0,0,PI*0.5))
	_box(parent,Vector3(0.08,0.98,0.27),Vector3(0.52,0.35,0.45),"steel")
	_torus(parent,Vector3(0.08,1.0,0.55),0.15,0.195,"iron",Vector3(PI*0.5,0,0))
	_cylinder(parent,Vector3(0.08,1.0,0.55),0.055,0.10,"steel",Vector3(PI*0.5,0,0))
	_box(parent,Vector3(-0.77,1.26,0.335),Vector3(0.36,0.20,0.035),"black")
	for x in [-0.88,0.88]:
		for z in [-0.48,0.48]:_fastener(parent,items,Vector3(x,0.59,z),Vector3(0.13,0.12,0.13),Vector3(0,0.10,0),Vector3(0,TAU*2.5,0),"iron")

func _parts_content(parent: Node3D,resource: String) -> void:
	var x: float={"S":-0.66,"M":0.0,"E":0.66}[resource]
	if resource=="S":
		for i in range(4):_box(parent,Vector3(x,1.0+i*0.055,0.08),Vector3(0.49,0.045,0.43),"rust",Vector3(0,i*0.13,0))
		for i in range(3):_cylinder(parent,Vector3(x+i*0.12-0.12,1.31,-0.11),0.045,0.46,"steel",Vector3(PI*0.5,0,0))
	elif resource=="M":
		_box(parent,Vector3(x,1.12,0),Vector3(0.45,0.32,0.38),"iron")
		_torus(parent,Vector3(x,1.32,0),0.13,0.20,"steel",Vector3.ZERO)
		_cylinder(parent,Vector3(x,1.37,0),0.065,0.18,"steel")
	else:
		_box(parent,Vector3(x,1.10,0),Vector3(0.49,0.28,0.40),"canvas")
		for i in range(3):_box(parent,Vector3(x-0.15+i*0.15,1.29,0),Vector3(0.10,0.09,0.24),"black")
		_torus(parent,Vector3(x,1.38,0),0.13,0.17,"black",Vector3.ZERO)

func _supply_content(parent: Node3D,resource: String) -> void:
	if resource=="P":
		for i in range(5):_box(parent,Vector3(-0.62,0.24+i*0.11,0),Vector3(1.03,0.095,0.87),"wood_light")
		for x in [-0.99,-0.25]:_box(parent,Vector3(x,0.51,0),Vector3(0.055,0.64,0.9),"canvas")
	else:
		_cylinder(parent,Vector3(0.58,0.55,0),0.34,0.94,"canvas")
		for y in [0.17,0.85]:_torus(parent,Vector3(0.58,y,0),0.326,0.348,"iron",Vector3.ZERO)
		_cylinder(parent,Vector3(0.68,1.04,0.11),0.055,0.07,"steel")
		_box(parent,Vector3(1.08,0.31,0.27),Vector3(0.25,0.54,0.23),"yellow")
		_box(parent,Vector3(1.08,0.64,0.27),Vector3(0.20,0.07,0.075),"iron")

func _pallet(parent: Node3D,p: Vector3,size: Vector2) -> void:
	for z in [-size.y*0.36,size.y*0.36]:_box(parent,p+Vector3(0,0.08,z),Vector3(size.x,0.16,0.12),"wood_dark")
	for i in range(6):_box(parent,p+Vector3(-size.x*0.44+i*size.x*0.176,0.18,0),Vector3(size.x*0.14,0.08,size.y),"wood")

func _table(parent: Node3D) -> void:
	_box(parent,Vector3(0,0.92,0),Vector3(2.1,0.12,0.88),"wood_dark")
	for x in [-0.91,0.91]:
		for z in [-0.31,0.31]:_box(parent,Vector3(x,0.45,z),Vector3(0.10,0.90,0.10),"iron")
	_box(parent,Vector3(0,0.34,0),Vector3(1.9,0.08,0.72),"wood_dark")

func _box(parent: Node3D,p: Vector3,size: Vector3,material: String,rotation := Vector3.ZERO) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size=size
	return _mesh(parent,mesh,p,material,rotation)

func _cylinder(parent: Node3D,p: Vector3,radius: float,height: float,material: String,rotation := Vector3.ZERO) -> void:
	var mesh := CylinderMesh.new()
	mesh.top_radius=radius
	mesh.bottom_radius=radius
	mesh.height=height
	mesh.radial_segments=12
	_mesh(parent,mesh,p,material,rotation)

func _torus(parent: Node3D,p: Vector3,inner: float,outer: float,material: String,rotation: Vector3) -> void:
	var mesh := TorusMesh.new()
	mesh.inner_radius=inner
	mesh.outer_radius=outer
	mesh.rings=16
	mesh.ring_segments=6
	_mesh(parent,mesh,p,material,rotation)

func _mesh(parent: Node3D,mesh: Mesh,p: Vector3,material: String,rotation: Vector3) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh=mesh
	node.material_override=_materials[material]
	node.position=p
	node.rotation=rotation
	node.visibility_range_end=150.0
	parent.add_child(node)
	return node

func _label(parent: Node3D,text: String,p: Vector3,pixel_size: float) -> Label3D:
	var label := Label3D.new()
	label.text=text
	label.font=_font
	label.font_size=32
	label.pixel_size=pixel_size
	label.outline_size=3
	label.modulate=Color("e8d7ae")
	label.position=p
	label.visibility_range_end=30.0
	label.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(label)
	return label

func _merge(parent: Node3D) -> void:
	var batches: Dictionary={}
	var old: Array[Node]=[]
	for child in parent.get_children():
		if child is MeshInstance3D and not child.has_meta("moving_fastener"):
			var material: Material=child.material_override
			if not batches.has(material):
				var st := SurfaceTool.new()
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
				batches[material]=st
			for surface in range(child.mesh.get_surface_count()):batches[material].append_from(child.mesh,surface,child.transform)
			old.append(child)
	for material: Material in batches:
		var node := MeshInstance3D.new()
		node.mesh=batches[material].commit()
		node.material_override=material
		node.visibility_range_end=150.0
		parent.add_child(node)
	for node in old:node.free()
