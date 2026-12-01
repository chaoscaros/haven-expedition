extends "res://tests/visual_weather_review.gd"
## Production inventory and callbacks, staged stock, private non-input desktop only.
func _run()->void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output-dir="):output_dir=arg.trim_prefix("--output-dir=")
	if output_dir.is_empty() or not output_dir.is_absolute_path() or not OS.get_cmdline_user_args().has("--remote-preview") or DisplayServer.get_name()=="headless":
		quit(2);return
	root.gui_disable_input=true
	game=load("res://main.tscn").instantiate()
	root.add_child(game)
	game.set_process_input(false)
	game.set_process_unhandled_input(false)
	game.set_process_unhandled_key_input(false)
	while not game.ready_world:await process_frame
	if not game.remote_preview or not game.save_path.is_empty():quit(3);return
	game.verification=true
	game.set_process(false)
	game.set_physics_process(false)
	root.size=Vector2i(1280,720)
	root.content_scale_size=Vector2i(1280,720)
	Engine.max_fps=0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	game._new_game()
	compose(Vector3(7,1.7,11),Vector3(5,1.2,7),0)
	game.sim.state.stats.food=55
	game.sim.state.stats.water=65
	game.sim.state.vehicle.mobility=20
	game.sim.state.upgrades.G2=true
	game.sim.state.cargo={"S":12,"M":4,"E":2,"P":6,"F":12.0}
	game.sim.state.cargo_unique=["machine"]
	for key in ["B","C"]:
		game.sim.state.sites[key].unique_taken=true
		game.sim.state.sites[key].prepared=true
	game._show_inventory()
	if not await shot("inventory-supplies","Actual inventory with staged post-expedition stock and low nutrition."):return
	game.hud.inventory_view.select_item("repair_kit")
	if not await shot("inventory-repair","Selected repair kit and current vehicle systems; conditional action from real model."):return
	game._on_action("repair",null)
	if not await shot("inventory-after-repair","Actual callback consumes one kit and updates condition; selected item is preserved."):return
	game.hud.clear_toast()
	game.hud.inventory_view.select_category("equipment")
	game.hud.inventory_view.select_item("machine")
	if not await shot("inventory-equipment","Recovered machine shows its actual weight and installation use."):return
	game.player.position=Vector3(80,0.4,0)
	game.hud.inventory_view.select_category("supplies")
	game.hud.inventory_view.select_item("F")
	game._show_inventory()
	if not await shot("inventory-unavailable","Distance prevents refuelling and exposes its reason without consuming fuel."):return
	game.sim.state.cargo_unique=[]
	game.sim.state.stored_unique=["machine"]
	game._show_inventory()
	game.hud.inventory_view.select_category("equipment")
	if not await shot("inventory-empty-category","Empty equipment category has an honest empty state."):return
	var report={"scene":"res://main.tscn","screenshots":screenshots,"renderer":RenderingServer.get_current_rendering_method(),"adapter":RenderingServer.get_video_adapter_name(),"save_path_empty":game.save_path.is_empty(),"repair_kits":game.sim.state.repair_kits,"mobility":game.sim.state.vehicle.mobility,"scope":"Staged inventory and frozen scene; actual production UI/actions, no user save or OS input. Not a playthrough."}
	var file=FileAccess.open(output_dir.path_join("inventory-render-review.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"));file.close()
	game.started=false
	print("INVENTORY_VISUAL_REVIEW_COMPLETE ",screenshots.size())
	quit(0)
