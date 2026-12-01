extends SceneTree
## Parent launches this headless fixture with preview flags and no save directory.
var game

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	game=load("res://main.tscn").instantiate()
	root.add_child(game)
	while not game.ready_world:
		await process_frame
	if not game.remote_preview or not game.save_path.is_empty():
		printerr("PREVIEW_EXIT_INVALID_ISOLATION")
		quit(8)
		return
	print("PREVIEW_EXIT_FIXTURE_READY")
	await create_timer(5.0).timeout
	printerr("PREVIEW_EXIT_TIMEOUT")
	quit(7)
