extends SceneTree
## Actual native HUD controls and viewport event dispatch; no game/save/GUI launch.
const HUD=preload("res://scripts/hud.gd")
var hud
var view
var checks := 0
var failures: Array[String]=[]
var events: Array=[]
var layouts: Array=[]
var finished: Array[String]=[]

func _initialize()->void:run.call_deferred()

func check(condition:bool,description:String)->void:
	checks+=1
	if not condition:failures.append(description);printerr("FAIL: ",description)

func settle()->void:
	for ignored in 5:await process_frame

func press(code:int)->void:
	var event := InputEventKey.new()
	event.keycode=code
	event.physical_keycode=code
	event.pressed=true
	root.push_input(event,true)
	event=event.duplicate()
	event.pressed=false
	root.push_input(event,true)

func click(button:Button)->void:
	var event := InputEventMouseButton.new()
	event.position=button.get_global_rect().get_center()
	event.global_position=event.position
	event.button_index=MOUSE_BUTTON_LEFT
	event.pressed=true
	root.push_input(event,true)
	event=event.duplicate()
	event.pressed=false
	root.push_input(event,true)

func model(has_save:bool=false)->Dictionary:
	return {"title":"归途","subtitle":"生存与远征","continue_enabled":has_save,"continue_reason":"还没有保存的旅程。开始新的旅程后即可保存。","new_command":"new_confirm" if has_save else "new","footer":"远程模式 · 自由光标观察","version":str(ProjectSettings.get_setting("application/config/version",""))}

func run()->void:
	root.content_scale_mode=Window.CONTENT_SCALE_MODE_DISABLED
	root.content_scale_size=Vector2i.ZERO
	root.size=Vector2i(1280,720)
	hud=HUD.new()
	root.add_child(hud)
	hud.setup()
	hud.set_process(false)
	view=hud.title_view
	hud.action.connect(func(command:String,payload:Variant):events.append([command,payload]))
	await test_no_save()
	await test_saved_actions()
	await test_layouts()
	await test_transition_and_preview()
	await test_confirmations()
	check(finished==["empty","saved","layouts","transition","confirm"],"all title sections complete")
	var report={"checks":checks,"failures":failures,"headless":true,"scope":"Actual HUD and real viewport keyboard/mouse dispatch; fixed save-availability view models, no game state or player save operations. Layout bounds are not native screenshot acceptance.","layouts":layouts,"hashes":{"hud":FileAccess.get_sha256("res://scripts/hud.gd"),"title":FileAccess.get_sha256("res://scripts/title_view.gd")}}
	var file=FileAccess.open("res://../evidence/title-ui-test.json",FileAccess.WRITE)
	if file:file.store_string(JSON.stringify(report,"\t"));file.close()
	else:check(false,"title report opens")
	print("TITLE_UI_TEST: %d checks, %d failures" % [checks,failures.size()])
	hud.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

func test_no_save()->void:
	var vm=model()
	var before=JSON.stringify(vm)
	hud.show_title(vm)
	await settle()
	check(JSON.stringify(vm)==before,"view model remains unchanged")
	check(hud.modal.visible and hud.modal_kind=="title","title preserves modal-visible input contract")
	check(view.visible and not hud.modal_column.visible,"native title replaces old centered modal content")
	check(hud.modal.get_theme_stylebox("panel") is StyleBoxEmpty,"title has no opaque central modal plate")
	check(view.buttons.size()==5 and view.button_map==view.buttons,"public button map exposes every main menu action")
	check(view.title_label.text=="归途" and view.title_label.get_theme_font_size("font_size")>=72,"title uses large native typography")
	check(view.side_shade is GradientTexture2D and view.edge_shade is GradientTexture2D,"title shading uses continuous textures")
	check(is_equal_approx(view.side_shade.gradient.sample(0.30).a,0.95),"left menu region retains strong shading")
	check(is_equal_approx(view.side_shade.gradient.sample(0.68).a,0.0) and is_equal_approx(view.side_shade.gradient.sample(0.90).a,0.0),"side shade is transparent from 68 percent across the scene")
	check(view.side_shade.gradient.sample(0.50).a<0.5,"middle scene receives a lighter transition")
	check(is_zero_approx(view.edge_shade.gradient.sample(0.5).a),"top and bottom vignette leaves scene center untouched")
	var previous_alpha := 1.0
	var smooth_fade := true
	for index in 1001:
		var alpha: float=view.side_shade.gradient.sample(float(index)/1000).a
		if alpha>previous_alpha+0.00001 or previous_alpha-alpha>0.051:smooth_fade=false
		previous_alpha=alpha
	check(smooth_fade,"side gradient samples fade continuously without repeated dark seams")
	check(view.buttons["continue"].disabled and view.continue_reason.visible,"missing save disables continue with a visible reason")
	check(view.continue_reason.text==vm.continue_reason,"disabled reason comes from actual model")
	check(root.gui_get_focus_owner()==view.buttons["new"],"no-save initial keyboard focus is new journey")
	var release_only:=InputEventMouseButton.new()
	release_only.position=view.buttons["new"].get_global_rect().get_center()
	release_only.button_index=MOUSE_BUTTON_LEFT
	release_only.pressed=false
	root.push_input(release_only,true)
	check(events.is_empty(),"an incoming mouse release without a title press never starts a journey")
	view.buttons["continue"].pressed.emit()
	check(events.is_empty(),"disabled continue cannot dispatch even through signal callback")
	press(KEY_DOWN)
	check(root.gui_get_focus_owner()==view.buttons.settings,"down arrow skips disabled continue")
	press(KEY_ENTER)
	check(events==[["settings",null]],"Enter invokes settings once")
	press(KEY_HOME)
	check(root.gui_get_focus_owner()==view.buttons["new"],"Home returns to first enabled menu choice")
	press(KEY_SPACE)
	check(events.back()==["new",null] and events.size()==2,"Space starts a new journey using scene action signal")
	check(view.buttons["new"].get_theme_stylebox("focus").border_width_left>=3,"keyboard focus remains visible")
	finished.append("empty")

func test_saved_actions()->void:
	hud.show_title(model(true))
	await settle()
	check(root.gui_get_focus_owner()==view.buttons["continue"],"saved journey initially focuses continue")
	check(view.buttons["continue"].get_index()==0 and view.buttons["new"].get_index()==1,"continue is the first visible menu item when progress exists")
	check(view.buttons["new"].text=="重新开始…","saved progress distinguishes restart from continue")
	check(not view.buttons["continue"].disabled and not view.continue_reason.visible,"valid save removes unavailable state")
	press(KEY_ENTER)
	check(events.back()==["load",null],"continue forwards load without directly reading a save")
	var commands={"new":"new_confirm","settings":"settings","help":"help","quit":"quit"}
	for key in commands:
		var count=events.size()
		click(view.buttons[key])
		check(events.size()==count+1 and events.back()==[commands[key],null],"real pointer dispatches "+key+" exactly once")
	press(KEY_END)
	check(root.gui_get_focus_owner()==view.buttons.quit,"End focuses quit")
	press(KEY_DOWN)
	check(root.gui_get_focus_owner()==view.buttons["continue"],"arrow selection wraps to the first visible saved-journey choice")
	finished.append("saved")

func test_layouts()->void:
	for dimensions in [Vector2i(1280,720),Vector2i(1280,800),Vector2i(1440,900)]:
		root.size=dimensions
		await settle()
		hud.show_title(model())
		await settle()
		var screen=Rect2(Vector2.ZERO,Vector2(dimensions))
		check(hud.modal.get_global_rect().is_equal_approx(screen),"title modal fills viewport "+str(dimensions))
		check(view.get_global_rect().is_equal_approx(screen),"title view receives complete viewport "+str(dimensions))
		check(view.menu.get_global_rect().end.x<float(dimensions.x)*0.40,"menu leaves right side for real native scene")
		check(view.identity.get_global_rect().end.y<view.menu.get_global_rect().position.y,"title typography does not overlap menu")
		for key in view.buttons:
			check(screen.encloses(view.buttons[key].get_global_rect()),"menu button stays in viewport: "+key)
			check(view.buttons[key].size.y>=44,"menu button has usable height: "+key)
		check(screen.encloses(view.footer_label.get_global_rect()),"footer fits viewport")
		check(view.continue_reason.get_global_rect().end.y<=view.buttons.settings.get_global_rect().position.y,"continue reason does not collide with secondary menu")
		layouts.append({"viewport":str(dimensions),"identity":str(view.identity.get_global_rect()),"menu":str(view.menu.get_global_rect()),"footer":str(view.footer_label.get_global_rect())})
	finished.append("layouts")

func test_transition_and_preview()->void:
	root.size=Vector2i(1280,720)
	await settle()
	hud.show_title(model())
	await settle()
	check(not hud.preview_status.visible,"ordinary title does not invent a preview warning")
	hud.set_preview_seconds(37)
	await settle()
	check(hud.preview_status.visible and hud.preview_status.text.contains("37"),"preview title retains real countdown information")
	check(hud.preview_status.position.x>root.size.x*0.5 and hud.preview_status.position.y<60,"title preview warning moves to clear upper-right scene area")
	check(hud.preview_status.z_index>hud.modal.z_index,"countdown stays above transparent full-screen modal")
	check(Rect2(Vector2.ZERO,Vector2(root.size)).encloses(hud.preview_status.get_global_rect()),"countdown remains on-screen")
	hud.toast("读取失败：存档数据无效。")
	check(view.notice_label.visible and view.notice_label.text.contains("读取失败"),"title action failure remains readable within its own composition")
	hud.show_panel("settings","画面与操作","设置说明",[{"label":"返回主菜单","command":"title"}])
	await settle()
	check(hud.modal.visible and not view.visible and hud.modal_column.visible,"settings restores normal modal content without leaving menu contract")
	check(hud.modal.size==Vector2(840,660),"normal settings panel recovers its previous bounds")
	check(hud.preview_status.is_visible_in_tree() and hud.preview_status.text.contains("37") and hud.preview_status.get_theme_font_size("font_size")>=18,"settings preserves readable actual countdown")
	check(root.get_visible_rect().encloses(hud.preview_status.get_global_rect()),"settings countdown remains fully on-screen")
	check(not hud.preview_status.get_global_rect().intersects(hud.modal_title.get_global_rect()) and not hud.preview_status.get_global_rect().intersects(hud.modal_close.get_global_rect()),"settings countdown does not cover modal heading or close action")
	hud.show_title(model(true))
	await settle()
	check(view.visible and root.gui_get_focus_owner()==view.buttons["continue"],"returning from settings restores title and focus")
	hud.close_panel()
	check(not hud.modal.visible and not view.visible,"new journey hides full-screen title and restores world HUD")
	finished.append("transition")

func test_confirmations()->void:
	for dimensions in [Vector2i(1280,720),Vector2i(1440,900),Vector2i(800,720)]:
		root.size=dimensions
		await settle()
		hud.show_panel("confirm","重新开始旅程？","这会从头开始。原进度会在下一次保存时被替换。\n想接着之前的进度玩，请选择取消，再点「继续旅程」。",[{"label":"确认重新开始","command":"new"},{"label":"取消，保留当前旅程","command":"title"}])
		await settle()
		check(hud.modal.size.x<=600 and hud.modal.size.y<=260,"short confirmation never reuses a full-page panel: "+str(dimensions))
		check(Rect2(Vector2.ZERO,Vector2(dimensions)).encloses(hud.modal.get_global_rect()),"confirmation stays in viewport")
		var choices=hud.modal_rows.find_children("*","Button",true,false)
		check(choices.size()==2,"confirmation offers exactly the two requested actions")
		if choices.size()!=2:
			continue
		var cancel:Button=choices[0]
		var restart:Button=choices[1]
		check(cancel.text.begins_with("取消") and cancel.has_focus(),"cancel is first and owns default keyboard focus")
		check(cancel.get_global_rect().position.x<restart.get_global_rect().position.x,"cancel and restart have distinct horizontal positions")
		for choice in choices:
			check(choice.size.y>=44 and hud.modal.get_global_rect().encloses(choice.get_global_rect()),"confirmation action is accessible without scrolling")
		check(hud.modal_text.get_global_rect().end.y<=cancel.get_global_rect().position.y,"warning text does not overlap actions")
		var count:=events.size()
		press(KEY_ENTER)
		check(events.size()==count+1 and events.back()==["title",null],"default Enter cancels instead of overwriting progress")
		click(restart)
		check(events.back()==["new",null],"explicit restart still dispatches intentional new journey")
	finished.append("confirm")
