extends "res://scripts/main.gd"
## Test-only main subtype: inherit ALL production process/physics/input/simulation.
## Only the inspection body's visibility parameter differs; never call it twice.
var review_full_body := false
var review_visual_updates := 0

func _update_player_visual(delta:float,animate:bool=true)->void:
	if not is_instance_valid(player_visual):return
	player_visual.visible=started
	if not started:return
	var pose:Transform3D=player.get_global_transform_interpolated()
	pose.basis=Basis(Vector3.UP,yaw)
	var can_animate:bool=animate and not hud.modal.visible and not build_mode and window_focused
	player_visual.update_actor(delta,pose,car_visual.get_global_transform_interpolated(),driving,player.velocity,steer,can_animate,build_mode or review_full_body)
	review_visual_updates+=1
