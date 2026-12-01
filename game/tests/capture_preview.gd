extends SceneTree

## Posed native-engine screenshots only. This is not driving/performance evidence.
## Run serially after GPU benchmarks: godot --path game --script res://tests/capture_preview.gd
var game: Node3D

func _initialize() -> void:
	call_deferred("capture")

func capture() -> void:
	DisplayServer.window_set_size(Vector2i(1280,800))
	root.size = Vector2i(1280,800)
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	while not game.ready_world:
		await process_frame
	game.verification = true
	game._new_game()
	game.set_physics_process(false)
	game.set_process(false)
	game.hud.root.hide()
	game.waypoint.hide()
	for label in game.labels_3d:
		label.hide()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	# Explicit labels keep composed presentation separate from acceptance captures.
	var overlay := CanvasLayer.new()
	root.add_child(overlay)
	var caption := Label.new()
	caption.position = Vector2(24,20)
	caption.text = "原生引擎构图展示 · POSED SCREENSHOT · 非驾驶验证"
	caption.add_theme_font_size_override("font_size",17)
	caption.add_theme_color_override("font_color",Color("#f4e4c8"))
	caption.add_theme_color_override("font_outline_color",Color("#152125"))
	caption.add_theme_constant_override("outline_size",7)
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Microsoft YaHei UI","Microsoft YaHei"])
	caption.add_theme_font_override("font",font)
	overlay.add_child(caption)
	game.truck.position = Vector3(5,game.world.ground_height(5,7),7)
	game.truck.rotation = Vector3(0,0.22,0)
	game.player.position = Vector3(-3,0.5,18)
	game.truck.reset_physics_interpolation()
	game.player.reset_physics_interpolation()
	game.car_visual.set_lights(true)
	game.car_visual.update_visual(0.0,0.0,0.0,0.0,{"G1":false,"G2":false,"G3":false})
	game.camera.fov = 58
	game.camera.position = Vector3(16,6,19)
	game.camera.look_at(Vector3(-7,1.65,-5))
	await _save_frame("playable-home.png")
	game.car_visual.update_visual(0.0,0.0,0.0,1.0,{"G1":true,"G2":true,"G3":true})
	game.camera.fov = 48
	game.camera.position = Vector3(10.8,3.5,1.0)
	game.camera.look_at(Vector3(5,1.25,7))
	caption.text = "完整升级与展开形态 · POSED SCREENSHOT · 构图展示，非进度存档"
	await _save_frame("playable-vehicle.png")
	var evidence := {
		"kind":"posed screenshot",
		"description":"Native Godot render, composed cameras and vehicle pose. Not evidence of driving, performance, upgrade acquisition, or an actual save.",
		"saved_progress":false,
		"viewport":[1280,800],
		"home":{"file":"playable-home.png","vehicle_upgrades":[],"deployed":false},
		"vehicle":{"file":"playable-vehicle.png","vehicle_upgrades":["G1","G2","G3"],"deployed":true}
	}
	var file := FileAccess.open("res://../evidence/playable-preview-metadata.json",FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(evidence,"\t"))
		file.close()
	print("HAVEN_POSED_PREVIEWS_COMPLETE")
	quit()

func _save_frame(filename: String) -> void:
	for i in range(5):
		await process_frame
	await RenderingServer.frame_post_draw
	var screenshot := root.get_texture().get_image()
	var result := screenshot.save_png("res://../evidence/"+filename)
	if result != OK:
		push_error("Could not save posed screenshot: "+filename)
		quit(1)
	print("HAVEN_POSED_SCREENSHOT ",filename)
