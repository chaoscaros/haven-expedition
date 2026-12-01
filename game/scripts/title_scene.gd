extends Node3D
class_name HavenTitleScene
## A reversible presentation of the real base. No simulation, input, body motion,
## weather clock, material or collision ownership; no per-frame processing.
## Main keeps normal world.apply_weather suspended while this presentation is active.

const CAMERA_PROPERTIES := ["projection", "keep_aspect", "fov", "size", "frustum_offset", "h_offset", "v_offset", "near", "far"]
const ENVIRONMENT_PROPERTIES := ["background_energy_multiplier", "ambient_light_color", "ambient_light_energy", "fog_light_color", "fog_light_energy", "fog_density", "fog_sky_affect"]
const SUN_PROPERTIES := ["light_color", "light_energy"]
const CANDIDATES := {
	"hearth_and_truck": {"position":Vector3(10.0,2.65,19.0), "target":Vector3(-16.5,2.0,-9.0), "fov":72.0},
	"close_arrival": {"position":Vector3(9.0,2.35,16.5), "target":Vector3(-16.0,1.85,-9.0), "fov":76.0},
	"woodland_home": {"position":Vector3(13.0,3.0,23.0), "target":Vector3(-16.5,2.15,-10.0), "fov":68.0},
}

var active := false
var candidate_id := "hearth_and_truck"
var _world: Node3D
var _camera: Camera3D
var _vehicle: Node3D
var _environment: Environment
var _sun: DirectionalLight3D
var _original_camera: Dictionary = {}
var _original_environment: Dictionary = {}
var _original_sun: Dictionary = {}
var _original_lamps: Array[Dictionary] = []
var _vehicle_fill: SpotLight3D

func configure(world: Node3D, camera: Camera3D, vehicle: Node3D) -> void:
	exit()
	_world=world
	_camera=camera
	_vehicle=vehicle
	_environment=null
	_sun=null
	if not is_instance_valid(_world):return
	for child in _world.get_children():
		if child is WorldEnvironment:_environment=child.environment
		elif child is DirectionalLight3D and not is_instance_valid(_sun):_sun=child
	set_process(false)
	set_physics_process(false)
	physics_interpolation_mode=Node.PHYSICS_INTERPOLATION_MODE_OFF

func enter() -> bool:
	if active:return true
	if not is_instance_valid(_world) or not is_instance_valid(_camera):return false
	_original_camera=_capture(_camera,CAMERA_PROPERTIES)
	_original_camera["global_transform"]=_camera.global_transform
	_original_environment=_capture(_environment,ENVIRONMENT_PROPERTIES)
	_original_sun=_capture(_sun,SUN_PROPERTIES)
	if is_instance_valid(_sun):_original_sun["rotation"]=_sun.rotation
	_original_lamps.clear()
	var house:=_world.get_node_or_null("HearthHouse")
	if house:
		for node in house.find_children("*","OmniLight3D",true,false):
			_original_lamps.append({"node":node,"energy":node.light_energy,"color":node.light_color})
	active=true
	apply_candidate(candidate_id)
	_apply_lighting()
	return true

func exit() -> void:
	if not active:return
	active=false
	_restore(_camera,_original_camera)
	_restore(_environment,_original_environment)
	_restore(_sun,_original_sun)
	for record in _original_lamps:
		if is_instance_valid(record.node):
			record.node.light_energy=record.energy
			record.node.light_color=record.color
	_original_lamps.clear()
	_original_camera.clear()
	_original_environment.clear()
	_original_sun.clear()
	if is_instance_valid(_vehicle_fill):
		_vehicle_fill.free()
	_vehicle_fill=null
	if is_instance_valid(_camera):_camera.reset_physics_interpolation()

func apply_candidate(id: String) -> bool:
	if not CANDIDATES.has(id):return false
	candidate_id=id
	if not active:return true
	if not is_instance_valid(_camera):return false
	var view: Dictionary=CANDIDATES[id]
	_camera.projection=Camera3D.PROJECTION_PERSPECTIVE
	# Lock horizontal framing: the left menu reserve survives both 16:9 and 16:10.
	# Candidate fov is therefore a horizontal angle, not the usual vertical FOV.
	_camera.keep_aspect=Camera3D.KEEP_WIDTH
	_camera.fov=float(view.fov)
	_camera.h_offset=0.0
	_camera.v_offset=0.0
	_camera.frustum_offset=Vector2.ZERO
	_camera.near=0.09
	_camera.far=1600.0
	_camera.global_position=view.position
	_camera.look_at(view.target,Vector3.UP)
	_camera.reset_physics_interpolation()
	return true

func candidates() -> Dictionary:
	return CANDIDATES.duplicate(true)

func debug_snapshot() -> Dictionary:
	return {"active":active,"candidate":candidate_id,"camera_position":_camera.global_position if is_instance_valid(_camera) else Vector3.ZERO,
		"horizontal_fov":_camera.fov if is_instance_valid(_camera) else 0.0,"menu_reserved_fraction":0.35,
		"saved_camera_properties":_original_camera.size(),"saved_home_lights":_original_lamps.size(),
		"temporary_shadowless_lights":1 if is_instance_valid(_vehicle_fill) else 0,
		"per_frame_processing":is_processing(),"physics_processing":is_physics_processing(),
		"vehicle_transform_mutated":false,"weather_clock_mutated":false}

func _apply_lighting() -> void:
	if _environment:
		# Lower the bright sky independently; keep enough cool ambient light to read
		# the forest, materials and truck. No added fog or exposure trick.
		_environment.background_energy_multiplier=0.62
		_environment.ambient_light_color=Color("91abc2")
		_environment.ambient_light_energy=0.38
		_environment.fog_light_color=Color("7e98ab")
		_environment.fog_light_energy=0.50
		_environment.fog_density=0.00055
		_environment.fog_sky_affect=0.20
	if is_instance_valid(_sun):
		_sun.rotation_degrees=Vector3(-21.0,-34.0,0.0)
		_sun.light_color=Color("ffe0b7")
		_sun.light_energy=0.72
	for record in _original_lamps:
		var lamp: OmniLight3D=record.node
		if is_instance_valid(lamp):
			lamp.light_energy=float(record.energy)*1.14
			lamp.light_color=Color("ffc382")
	if is_instance_valid(_vehicle):
		_vehicle_fill=SpotLight3D.new()
		_vehicle_fill.name="TitleTruckFill"
		_vehicle_fill.light_color=Color("c7d9e5")
		_vehicle_fill.light_energy=0.85
		_vehicle_fill.spot_range=14.0
		_vehicle_fill.spot_angle=46.0
		_vehicle_fill.spot_attenuation=1.6
		_vehicle_fill.shadow_enabled=false
		_vehicle_fill.physics_interpolation_mode=Node.PHYSICS_INTERPOLATION_MODE_OFF
		add_child(_vehicle_fill)
		_vehicle_fill.global_position=_vehicle.global_position+Vector3(4.5,5.0,5.0)
		_vehicle_fill.look_at(_vehicle.global_position+Vector3(0,1.3,0),Vector3.UP)

func _capture(object: Object, properties: Array) -> Dictionary:
	var result: Dictionary={}
	if not is_instance_valid(object):return result
	for property in properties:result[property]=object.get(property)
	return result

func _restore(object: Object, properties: Dictionary) -> void:
	if not is_instance_valid(object):return
	for property in properties:object.set(property,properties[property])

func _exit_tree() -> void:
	exit()
