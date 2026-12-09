extends RefCounted

const ACTIVE_TWEEN := &"_menu_expand"
const START_SCALE := Vector2(0.88, 0.82)


static func expand(panel: Control, origin := Vector2(0.5, 0.5)) -> Tween:
	if panel.has_meta(ACTIVE_TWEEN):
		var previous: Tween = panel.get_meta(ACTIVE_TWEEN)
		previous.kill()

	var tween := panel.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	panel.set_meta(ACTIVE_TWEEN, tween)
	var draw_frame := func(progress: float) -> void:
		# Containers can lay out a newly shown panel after its opening call.
		panel.pivot_offset = panel.size * origin
		panel.scale = START_SCALE.lerp(Vector2.ONE, progress)
		panel.modulate.a = lerpf(0.65, 1.0, progress)

	if DisplayServer.accessibility_should_reduce_animation() == 1:
		draw_frame.call(1.0)
		tween.tween_interval(0.0)
	else:
		draw_frame.call(0.0)
		tween.tween_method(draw_frame, 0.0, 1.0, 0.2)
	return tween
