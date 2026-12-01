extends SceneTree
## CPU/import contract; does not claim native coverage or frame-time acceptance.
const Art=preload("res://scripts/world_art.gd")
var checks:=0
var failures:Array[String]=[]
var measured:Array=[]

func _initialize()->void:call_deferred("run")
func check(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);push_error(label)

func run()->void:
	var material:=Art.bark_material()
	var needles:=Art.plant_material("fir")
	var scene:=load("res://assets/environment/forest/fir_forest.glb") as PackedScene
	check(scene!=null,"optimized local GLB imports")
	var imported:=scene.instantiate()
	check(imported.find_children("*","CollisionObject3D",true,false).is_empty(),"asset adds no collision")
	check(imported.find_children("*","Light3D",true,false).is_empty(),"asset adds no lights")
	for child in imported.find_children("*","MeshInstance3D",true,false):
		check(child.transform.is_equal_approx(Transform3D.IDENTITY),"imported mesh has baked identity transform "+str(child.name))
	imported.free()
	for variant in 3:
		var counts:Array[int]=[]
		for lod in 3:
			var mesh:=Art.pine(material,variant,needles,lod)
			var triangles:=0
			var leaf_levels:Dictionary={}
			var min_color:=1.0
			var max_color:=0.0
			var tilted_normals:=0
			var total_normals:=0
			var attributes_valid:=true
			check(mesh.get_surface_count()==(2 if lod==0 else 1),"bounded material surfaces %s/%s"%[variant,lod])
			check(absf(mesh.get_aabb().position.y)<0.001,"root exactly at ground %s/%s"%[variant,lod])
			check(absf(mesh.get_aabb().end.y-[11.4,13.3,9.8][variant])<0.001,"established tree height %s/%s"%[variant,lod])
			check(mesh.get_aabb().size.x<8.0 and mesh.get_aabb().size.z<8.0,"crown remains inside existing render bounds %s/%s"%[variant,lod])
			for surface in mesh.get_surface_count():
				var arrays:=mesh.surface_get_arrays(surface)
				var vertices:PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
				var uvs:PackedVector2Array=arrays[Mesh.ARRAY_TEX_UV]
				var normals:PackedVector3Array=arrays[Mesh.ARRAY_NORMAL]
				var colors:PackedColorArray=arrays[Mesh.ARRAY_COLOR]
				var tangents:PackedFloat32Array=arrays[Mesh.ARRAY_TANGENT]
				var indices:PackedInt32Array=arrays[Mesh.ARRAY_INDEX]
				triangles+=indices.size()/3
				check(uvs.size()==vertices.size() and normals.size()==vertices.size() and colors.size()==vertices.size() and tangents.size()==vertices.size()*4,"authored UV/normal/AO/tangent present %s/%s/%s"%[variant,lod,surface])
				var is_leaf:=mesh.surface_get_material(surface)==needles
				for i in vertices.size():
					if colors[i].a<0.999 or colors[i].g<0.5 or not uvs[i].is_finite():attributes_valid=false
					if is_leaf and uvs[i].x>0.16:
						var h:float=vertices[i].y/[11.4,13.3,9.8][variant]
						leaf_levels[mini(7,int(h*8))]=true
						min_color=minf(min_color,colors[i].g)
						max_color=maxf(max_color,colors[i].g)
						total_normals+=1
						if absf(normals[i].y)>0.15 and absf(normals[i].y)<0.95:tilted_normals+=1
			check(triangles<=[6000,1800,450][lod],"hard per-tree triangle cap %s/%s"%[variant,lod])
			check(leaf_levels.size()>=5 and leaf_levels.has(7),"foliage occupies height bands including crown tip %s/%s"%[variant,lod])
			check(max_color-min_color>0.10,"offline crown depth/occlusion color variation %s/%s"%[variant,lod])
			check(total_normals>0 and float(tilted_normals)/total_normals>0.1,"non-horizontal folded twig shading %s/%s"%[variant,lod])
			check(attributes_valid,"authored alpha/occlusion/UV data survives GLB export %s/%s"%[variant,lod])
			counts.append(triangles)
			measured.append({"variant":variant,"lod":lod,"triangles":triangles,"surfaces":mesh.get_surface_count(),"bounds":str(mesh.get_aabb()),"foliage_height_bands":leaf_levels.keys(),"color_range":[min_color,max_color]})
		check(counts[1]<counts[0]*.6 and counts[2]<counts[1]*.3,"LOD reductions are substantive "+str(variant))
	var manifest:Dictionary=JSON.parse_string(FileAccess.get_file_as_string("res://assets/environment/forest/forest_sources.json"))
	check(manifest.sha256==FileAccess.get_sha256(manifest.file),"source derivative SHA256 matches actual GLB")
	check(manifest.bytes<4*1024*1024 and not manifest.original.packaged,"only bounded optimized source derivative ships")
	check(manifest.license=="CC0" and manifest.authors.size()==2,"license and source authors recorded")
	var report:={"checks":checks,"passed":checks-failures.size(),"failed":failures.size(),"failures":failures,"measurements":measured,"scope":"Headless asset import and CPU mesh contract only. No native visual or frame-time claim."}
	var f:=FileAccess.open("res://../evidence/forest-source-check-0.1.18.json",FileAccess.WRITE)
	f.store_string(JSON.stringify(report,"\t"));f.close()
	print(JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
