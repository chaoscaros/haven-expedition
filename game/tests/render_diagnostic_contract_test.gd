extends "res://tests/visual_driving_review.gd"
## Lightweight headless fixtures. No main scene, native window or gameplay run.

class FixtureWorld extends Node3D:
	var _terrain_material:ShaderMaterial
	var _sun:DirectionalLight3D

func _run() -> void:
	var fixture:=FixtureWorld.new()
	fixture.name="RenderDiagnosticFixture"
	root.add_child(fixture)
	game={"world":fixture}
	var shader_source:=FileAccess.get_file_as_string("res://assets/environment/cold_forest_floor.gdshader")
	var terrain:=ShaderMaterial.new()
	terrain.shader=Shader.new()
	terrain.shader.code=shader_source
	fixture._terrain_material=terrain
	var terrain_nodes:Array[MeshInstance3D]=[]
	for index in range(2):
		var node:=MeshInstance3D.new()
		node.name="TerrainFixture%d"%index
		node.mesh=PlaneMesh.new()
		node.material_override=terrain
		fixture.add_child(node)
		terrain_nodes.append(node)
	var rock:=MeshInstance3D.new()
	rock.name="RockFixture"
	rock.mesh=BoxMesh.new()
	rock.material_override=StandardMaterial3D.new()
	fixture.add_child(rock)
	var rock_material:=rock.material_override
	var before_nodes:=get_node_count()
	var before_checks:=checks
	_apply_render_diagnostic()
	check(checks==before_checks,"empty diagnostic adds no checks to the original 44-check path")
	check(terrain_nodes[0].material_override==terrain,"empty diagnostic leaves production material unchanged")
	check(DIAGNOSTICS.has("") and not DIAGNOSTICS.has("no-foliag"),"unknown mode is absent from the explicit allowlist")
	diagnostic="no-terrain-detail"
	_apply_render_diagnostic()
	check(diagnostic_effects.applied and diagnostic_effects.affected_count==2,"terrain reports two affected real fixture instances")
	var replacement:=terrain_nodes[0].material_override as ShaderMaterial
	check(replacement!=terrain and replacement.shader!=terrain.shader,"terrain material and shader are separate resources")
	check(terrain.shader.code==shader_source,"terrain source resource remains byte-identical")
	check(replacement.shader.code.contains("float near_detail=0.0;"),"terrain detail branch is disabled")
	check(replacement.shader.code.contains("texture(forest_color,") and replacement.shader.code.contains("frost_islands("),"terrain albedo and frost computations remain")
	check(terrain_nodes[1].material_override==replacement,"all matching terrain instances share the diagnostic copy")
	check(rock.material_override==rock_material,"terrain diagnostic leaves other materials unchanged")
	check(get_node_count()==before_nodes,"terrain diagnostic adds no scene nodes")
	check(_without_terrain_detail(shader_source+"\nfloat near_detail=1.0;").is_empty(),"multiple detail declarations fail closed")
	check(_without_terrain_detail(shader_source.replace("forest_detail,","other_detail,")).is_empty(),"unrecognized texture branch fails closed")
	var nodes:Dictionary={}
	for node_name:String in ["PineLOD_0_1_2_0","1_2_birch","home_grass","YardDryGrass","WoodlandFloor_scrub_0_0","rock_0_0","YardStones","Snow"]:
		var node:=MultiMeshInstance3D.new()
		node.name=node_name
		node.multimesh=MultiMesh.new()
		node.multimesh.transform_format=MultiMesh.TRANSFORM_3D
		node.multimesh.mesh=BoxMesh.new()
		node.multimesh.instance_count=2
		fixture.add_child(node)
		nodes[node_name]=node
	var collider:=StaticBody3D.new()
	collider.name="1_2_birch_solid"
	fixture.add_child(collider)
	var collision:=CollisionShape3D.new()
	collision.shape=BoxShape3D.new()
	collider.add_child(collision)
	before_nodes=get_node_count()
	diagnostic="no-foliage"
	_apply_render_diagnostic()
	check(diagnostic_effects.applied and diagnostic_effects.affected_count==5,"foliage reports only five matching render groups")
	check(diagnostic_effects.render_instance_slots_hidden==10,"foliage reports actual instance slots separately from plants")
	check(diagnostic_effects.node_categories=={"pine":1,"birch":1,"grass":2,"groundcover":1},"foliage reports each category")
	for node_name:String in nodes:
		check(nodes[node_name].visible==_foliage_category(node_name).is_empty(),"foliage selection preserves unrelated render group "+node_name)
	check(not collision.disabled and collider.collision_layer==1,"tree collision remains enabled")
	check(get_node_count()==before_nodes,"foliage hides rendering without deleting nodes")
	root.msaa_3d=Viewport.MSAA_2X
	var cap_before:=Engine.max_fps
	var scale_before:=root.content_scale_size
	var size_before:=root.size
	diagnostic="no-aa"
	_apply_render_diagnostic()
	check(diagnostic_effects.applied and diagnostic_effects.affected_count>=1,"AA reports an actual enabled-to-disabled setting")
	check(root.msaa_3d==Viewport.MSAA_DISABLED and root.screen_space_aa==Viewport.SCREEN_SPACE_AA_DISABLED and not root.use_taa,"viewport AA modes disabled")
	check(Engine.max_fps==cap_before and root.content_scale_size==scale_before and root.size==size_before,"AA preserves cap and display dimensions")
	fixture._sun=DirectionalLight3D.new()
	fixture._sun.shadow_enabled=true
	fixture._sun.light_energy=1.15
	fixture.add_child(fixture._sun)
	diagnostic="no-sun-shadow"
	_apply_render_diagnostic()
	check(diagnostic_effects.applied and diagnostic_effects.affected_count==1,"sun reports one changed shadow")
	check(not fixture._sun.shadow_enabled and is_equal_approx(fixture._sun.light_energy,1.15),"sun light itself remains enabled at original energy")
	var aggregate:=_summarize_runtime_costs([[2.0,10.0,100.0,3.0,1.0],[2.1,20.0,200.0,5.0,2.0]])
	check(aggregate.sample_count==2 and aggregate.metrics.draw_calls.mean==15.0,"counter summary preserves sample count and mean")
	check(aggregate.metrics.primitives.max==200.0 and aggregate.metrics.process_ms.p95==5.0,"counter summary uses actual supplied counter values")
	check(_summarize_runtime_costs([]).metrics.physics_ms.observed_nonzero==false,"empty counters do not imply measured zero cost")
	var actual:=_runtime_cost_sample(2.5)
	check(actual.size()==COST_COLUMNS.size() and actual[0]==2.5,"real monitor snapshot follows declared columns")
	var report:Dictionary={"completed":true,"checks":checks,"failures":failures,"headless":true,"scope":"Lightweight render-diagnostic fixtures and real counter API reads; no native rendered cost, production-world capture or performance acceptance."}
	var file:=FileAccess.open("res://../evidence/render-diagnostic-v0123-contract.json",FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(report,"\t"))
		file.close()
	print("RENDER_DIAGNOSTIC_CONTRACT ",JSON.stringify(report))
	game=null
	fixture.queue_free()
	quit(0 if failures.is_empty() else 1)
