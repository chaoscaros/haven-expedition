extends SceneTree
## Passive raw-key recorder for real OS/computer-use input. No synthetic events.
## Run normally, without --headless. The main scene keeps its normal handlers.

class KeyRecorder extends Node:
	var events: Array = []
	var output_path := "res://../evidence/input-probe.json"
	var game
	var start_ms := Time.get_ticks_msec()

	func flush() -> void:
		var document := {
			"kind":"raw native InputEventKey probe; no synthetic input",
			"engine":Engine.get_version_info().string,
			"display_server":DisplayServer.get_name(),
			"saved_progress":false,
			"scene_ready":is_instance_valid(game) and game.ready_world,
			"event_count":events.size(),
			"events":events
		}
		var file := FileAccess.open(output_path,FileAccess.WRITE)
		if file:
			file.store_string(JSON.stringify(document,"\t"))
			file.close()

	func _input(event: InputEvent) -> void:
		if not event is InputEventKey:
			return
		var keyboard := event as InputEventKey
		var record := {
			"elapsed_ms":Time.get_ticks_msec()-start_ms,
			"keycode":int(keyboard.keycode),
			"physical_keycode":int(keyboard.physical_keycode),
			"unicode":int(keyboard.unicode),
			"pressed":keyboard.pressed,
			"echo":keyboard.echo,
			"key_name":OS.get_keycode_string(keyboard.keycode),
			"physical_key_name":OS.get_keycode_string(keyboard.physical_keycode),
			"event_text":keyboard.as_text(),
			"shift":keyboard.shift_pressed,
			"ctrl":keyboard.ctrl_pressed,
			"alt":keyboard.alt_pressed,
			"meta":keyboard.meta_pressed,
			"logical_B_down":Input.is_key_pressed(KEY_B),
			"physical_B_down":Input.is_physical_key_pressed(KEY_B),
			"logical_Escape_down":Input.is_key_pressed(KEY_ESCAPE),
			"physical_Escape_down":Input.is_physical_key_pressed(KEY_ESCAPE),
			"logical_F3_down":Input.is_key_pressed(KEY_F3),
			"physical_F3_down":Input.is_physical_key_pressed(KEY_F3)
		}
		events.append(record)
		flush()
		print("INPUT_PROBE_EVENT ",JSON.stringify(record))
		# Never mark input handled: normal main/HUD dispatch continues unchanged.

var game
var recorder: KeyRecorder

func _initialize() -> void:
	boot.call_deferred()

func boot() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	var deadline := Time.get_ticks_msec()+30000
	while not game.ready_world and Time.get_ticks_msec()<deadline:
		await process_frame
	if not game.ready_world:
		push_error("INPUT_PROBE: main scene did not become ready")
		quit(1)
		return
	game.verification = true
	game.save_path = ProjectSettings.globalize_path("user://tests/input-probe-unused.json")
	game._new_game()
	recorder = KeyRecorder.new()
	recorder.name = "RawNativeKeyRecorder"
	recorder.game = game
	# Added last so this passive observer receives _input before main/UI handlers.
	root.add_child(recorder)
	recorder.flush()
	print("INPUT_PROBE_READY: real OS key events -> ",ProjectSettings.globalize_path(recorder.output_path))
