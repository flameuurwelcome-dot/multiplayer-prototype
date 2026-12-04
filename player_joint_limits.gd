extends RefCounted


static func hinge_reach(upper: float, lower: float, flexion: float) -> float:
	return sqrt(upper * upper + lower * lower + 2.0 * upper * lower * cos(flexion))


static func clamp_angles(desired: Basis, frame: Basis, axes: Basis, low: Vector3, high: Vector3) -> Vector3:
	var relative := frame.transposed() * desired.orthonormalized() * axes
	return relative.get_euler().clamp(low, high)


static func limit_rotation(desired: Basis, neutral: Basis, axes: Basis, low: Vector3, high: Vector3) -> Basis:
	var frame := neutral.orthonormalized() * axes
	var angles := clamp_angles(desired, frame, axes, low, high)
	return frame * Basis.from_euler(angles) * axes.transposed() * Basis.from_scale(desired.get_scale())
