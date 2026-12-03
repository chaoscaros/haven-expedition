extends SceneTree
const LegacyFixture = preload("res://tests/legacy_scene_fixture.gd")
## Existing post-vehicle scenarios use an explicit legacy fixture; opening_scene_test covers the new journey.
## Save schema/counter regression using isolated fixtures, never a player's save.

const Simulation = preload("res://scripts/simulation.gd")
var checks := 0
var failures: Array[String] = []
var paths: Array[String] = []
var prefix := ""
var finished: Array[String] = []

func _initialize() -> void:
	prefix = "user://tests/save_counter_%d_%d_" % [OS.get_process_id(),Time.get_ticks_usec()]
	_test_empty_and_legacy()
	_test_malformed_counters()
	_test_existing_ids()
	_test_backups_and_protection()
	check(finished==["legacy","counter","ids","backup"],"every counter regression section completes")
	for path in paths:
		for suffix in ["",".bak",".tmp",".swap"]:
			if FileAccess.file_exists(path+suffix):DirAccess.remove_absolute(ProjectSettings.globalize_path(path+suffix))
	print("SAVE_COUNTER_VALIDATION_TEST: %d checks, %d failures" % [checks,failures.size()])
	for failure in failures:printerr("FAIL: ",failure)
	quit(0 if failures.is_empty() else 1)

func check(condition: bool, description: String) -> void:
	checks+=1
	if not condition:failures.append(description)

func snapshot(sim) -> Dictionary:
	var result: Dictionary=sim.state.duplicate(true)
	result.erase("last_message")
	return result

func path_for(label: String) -> String:
	var path:=prefix+label+".json"
	paths.append(path)
	return path

func write_state(path: String, state: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path).get_base_dir())
	var file:=FileAccess.open(path,FileAccess.WRITE)
	check(file!=null,"isolated fixture opens")
	if file!=null:
		file.store_string(JSON.stringify({"schema_version":1,"state":state}))
		file.close()

func legacy_state() -> Dictionary:
	var sim=LegacyFixture.new_sim()
	var value: Dictionary=sim.state.duplicate(true)
	value.erase("facilities")
	for site in value.sites.values():site.erase("prepared")
	return value

func _test_empty_and_legacy() -> void:
	var sim=LegacyFixture.new_sim()
	check(sim.state.next_building_id==1 and sim._valid_state(sim.state),"normal empty new game starts with valid counter one")
	var path:=path_for("empty")
	check(sim.save_game(path),"normal empty state saves")
	var restored=LegacyFixture.new_sim()
	check(restored.load_game(path),"normal empty save reloads")
	var result: Dictionary=restored.build_piece("floor",Vector2i(12,0))
	check(result.ok and result.id==1 and restored.state.next_building_id==2,"first piece receives positive ID and advances counter")
	check(restored.save_game(path),"first normal construction remains saveable")
	var old_path:=path_for("legacy")
	write_state(old_path,legacy_state())
	var digest:=FileAccess.get_sha256(old_path)
	check(restored.load_game(old_path),"schema one without later optional fields remains compatible")
	check(restored.state.next_building_id==1 and restored.state.facilities.is_empty(),"legacy migration preserves valid counter and fills only optional fields")
	check(FileAccess.get_sha256(old_path)==digest,"legacy read does not modify saved bytes")
	check(restored.build_piece("floor",Vector2i(12,0)).id==1 and restored.save_game(old_path),"legacy first construction saves normally")
	var retired: Dictionary=legacy_state()
	retired.next_building_id=37
	var retired_path:=path_for("empty_with_history")
	write_state(retired_path,retired)
	check(restored.load_game(retired_path) and restored.build_piece("floor",Vector2i(12,0)).id==37,"empty base after prior demolition retains historical positive counter")
	finished.append("legacy")

func _test_malformed_counters() -> void:
	var active=LegacyFixture.new_sim()
	active.state.materials.S=43
	active.state.elapsed=123.0
	var before: Dictionary=snapshot(active)
	for bad in [0,-1,0.5,1.5,"1",null,true,100000001]:
		var malformed: Dictionary=legacy_state()
		malformed.next_building_id=bad
		var path:=path_for("bad_%d" % checks)
		write_state(path,malformed)
		check(not active.load_game(path),"malformed building counter is rejected: "+str(bad))
		check(snapshot(active)==before,"bad counter load preserves current live progress")
	var missing: Dictionary=legacy_state()
	missing.erase("next_building_id")
	var missing_path:=path_for("missing")
	write_state(missing_path,missing)
	check(not active.load_game(missing_path) and snapshot(active)==before,"missing required counter is not silently invented")
	var numeric_float: Dictionary=legacy_state()
	numeric_float.next_building_id=1.0
	var float_path:=path_for("json_number")
	write_state(float_path,numeric_float)
	check(active.load_game(float_path),"integral JSON numeric counter remains accepted")
	finished.append("counter")

func _test_existing_ids() -> void:
	var sim=LegacyFixture.new_sim()
	check(sim.build_piece("floor",Vector2i(12,0)).ok and sim.build_piece("floor",Vector2i(13,0)).ok,"two ordinary construction records have unique positive IDs")
	var valid: Dictionary=sim.state.duplicate(true)
	check(valid.next_building_id==3 and sim._valid_state(valid),"counter exceeds all allocated building IDs")
	var variants: Array=[]
	var reused: Dictionary=valid.duplicate(true)
	reused.next_building_id=2
	variants.append(reused)
	var duplicate: Dictionary=valid.duplicate(true)
	duplicate.buildings[1].id=duplicate.buildings[0].id
	variants.append(duplicate)
	var zero_id: Dictionary=valid.duplicate(true)
	zero_id.buildings[0].id=0
	variants.append(zero_id)
	var negative_id: Dictionary=valid.duplicate(true)
	negative_id.buildings[0].id=-1
	variants.append(negative_id)
	var active=LegacyFixture.new_sim()
	for candidate in variants:
		var path:=path_for("existing_id_%d" % checks)
		write_state(path,candidate)
		check(not active.load_game(path),"existing duplicate/nonpositive/reused building ID is rejected")
		check(active.state.buildings.is_empty() and active.state.next_building_id==1,"rejected building list leaves current scene data intact")
	var valid_path:=path_for("valid_existing")
	write_state(valid_path,valid)
	check(active.load_game(valid_path) and active.state.buildings.size()==2,"valid populated old save is still accepted")
	check(active.build_piece("wall",Vector2i(12,0)).id==3 and active.save_game(valid_path),"next construction after valid populated save remains unique and saveable")
	finished.append("ids")

func _test_backups_and_protection() -> void:
	var sim=LegacyFixture.new_sim()
	var path:=path_for("protected")
	check(sim.save_game(path),"valid counter primary fixture saves")
	var digest:=FileAccess.get_sha256(path)
	sim.state.next_building_id=0
	check(not sim.save_game(path),"invalid live zero counter cannot be serialized")
	check(FileAccess.get_sha256(path)==digest,"invalid live counter cannot overwrite valid progress")
	var malformed: Dictionary=legacy_state()
	malformed.next_building_id=0
	var fallback_path:=path_for("fallback")
	write_state(fallback_path,malformed)
	var good_backup: Dictionary=legacy_state()
	good_backup.next_building_id=37
	write_state(fallback_path+".bak",good_backup)
	var primary_digest:=FileAccess.get_sha256(fallback_path)
	var backup_digest:=FileAccess.get_sha256(fallback_path+".bak")
	var restored=LegacyFixture.new_sim()
	check(restored.load_game(fallback_path) and restored.state.next_building_id==37,"invalid zero-counter primary falls back to valid schema one backup")
	check(restored.state.last_message.contains("备份"),"backup recovery is disclosed")
	check(FileAccess.get_sha256(fallback_path)==primary_digest and FileAccess.get_sha256(fallback_path+".bak")==backup_digest,"fallback load modifies neither primary nor backup file")
	check(restored.build_piece("floor",Vector2i(12,0)).id==37 and restored.save_game(fallback_path),"recovered backup can continue building and saving")
	finished.append("backup")
