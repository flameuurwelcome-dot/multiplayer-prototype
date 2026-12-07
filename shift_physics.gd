extends RefCounted

## The car physics of Shift ("Godot's Advanced 4-Wheeler Vehicle Simulator") by Kakoii Hito,
## https://github.com/kakoiihito/Shift, version 1.2.0 (December 2026), ported to this game.
## car.gd runs it; this file is the maths.
##
## What is Shift's, function for function and under the names it has there: the brush tyre
## (brush_tire.gd), the suspension with its ride-frequency springs, damping-ratio dampers
## and anti-roll bars (suspension.gd), the engine, clutch and differentials (motor.gd), the
## gearbox (transmission.gd), the brakes (brake.gd), the Ackermann steering (steering.gd),
## the anti-lock brakes and traction control (assists.gd; both are switched off in Values,
## as they are in Shift) and the air (aerodynamics.gd). Values holds what Shift keeps in
## its CarValues resource and the classes after it what it keeps in RuntimeData.
##
## What had to change to fit this game:
## - Shift's scripts read RayCast3D nodes and push a RigidBody3D that Godot steps 240 times
##   a second. This game's cars are stepped inside a 60 Hz tick (car.gd), so here every
##   function takes numbers and gives its force back instead of applying it.
## - One radius, inertia, grip and tyre stiffness for all four wheels became one for each
##   wheel: the Sports Car's rear wheels are bigger than its front ones, and the ground
##   under each tyre (surfaces.gd) and a burst tyre change that tyre's grip and drag.
## - brake_balance: Shift gives every braked wheel the same torque.
## - Motor.power: a damaged engine makes less torque.
## - Two mistakes were put right, each marked where it is: the anti-roll bar pushed the
##   wrong way round (it made the car lean more), and a damper could pull the car down
##   into the road and count that pull as weight on the tyre.
## - How a wheel's speed is stepped (STEADY_WHEELS, explained where it is), and a car
##   standing perfectly still can pull away (_slip_calc). The tyre's formulas are Shift's.
## - A limited-slip differential also works in reverse and on the overrun (marked there).
## - The inner front wheel is the one that turns more (steering.gd gives the bigger angle
##   to the wheel it calls the right one in a left turn).
## Shift has no automatic gearbox, idle speed or handbrake: those are car.gd's.
##
## Shift's licence:
##
## MIT License
##
## Copyright (c) 2026 Kakoii Hito
##
## Permission is hereby granted, free of charge, to any person obtaining a copy
## of this software and associated documentation files (the "Software"), to deal
## in the Software without restriction, including without limitation the rights
## to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
## copies of the Software, and to permit persons to whom the Software is
## furnished to do so, subject to the following conditions:
##
## The above copyright notice and this permission notice shall be included in all
## copies or substantial portions of the Software.
##
## THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
## IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
## FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
## AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
## LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
## OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
## SOFTWARE.

enum AbsType { FOUR_CHANNEL, ONE_CHANNEL, TWO_CHANNEL, THREE_CHANNEL }
enum TcType { TORQUE_VECTORING, WORST_SLIP }
enum DifferentialType { OPEN, TORSEN_LSD, CLUTCH_LSD, ELECTRONIC_LSD }


# One car's tuning (Shift's CarValues). Per-wheel lists are front left, front right, rear
# left, rear right. SI units; angles in degrees where Shift has them in degrees.
class Values extends RefCounted:
	var wheel_base := 2.265
	var track := 1.41
	# Suspension. The springs come from the ride frequency (Hz) and the share of the car's
	# weight each wheel carries; a damper ratio of 1 is critical damping.
	var ride_frequency: Array[float] = [1.0, 1.0, 1.0, 1.0]
	var max_compression: Array[float] = [0.11, 0.11, 0.11, 0.11]
	var weight_distribution: Array[float] = [0.25, 0.25, 0.25, 0.25]
	var damper_ratio: Array[float] = [0.69, 0.69, 0.75, 0.75]
	var rear_antiroll_bar := true
	var front_antiroll_bar := true
	var front_antiroll_bar_stiffness := 8500.0
	var rear_antiroll_bar_stiffness := 2500.0
	var velocity_exponent := 1.0
	# Steering.
	var max_tire_turn_angle := 38.0
	var steering_wheel_travel := 1000.0
	var steering_ratio := 15.0
	var tire_turn_speed := 3.5
	var ackermann_factor := 1.0
	# Brakes. max_brake_torque is shared out between the braked wheels.
	var max_brake_torque := 900.0
	var brake_balance: Array[float] = [1.0, 1.0, 1.0, 1.0] # (this game's) each wheel's share against an even split
	# Anti-lock brakes.
	var current_abs_mode := AbsType.THREE_CHANNEL
	var abs := false
	var abs_rate_apply := 0.0
	var abs_rate_release := 0.0
	var abs_slip_apply := -0.25
	var abs_slip_release := -0.10
	var abs_pedal_target := 0.2
	# Traction control.
	var current_tc_type := TcType.TORQUE_VECTORING
	var tc := false
	var tc_use_engine_cut := true
	var tc_use_brakes := true
	var tc_slip_release := 0.14
	var tc_slip_apply := 0.08
	var tc_rate_apply := 1.0
	var tc_rate_release := 6.0
	var tc_brake_rate_apply := 4.0
	var tc_brake_rate_release := 8.0
	var tc_brake_pedal_target := 0.15
	var tc_torque_factor := 0.4
	# Engine. torque_curve: x is rpm / max_rpm, y the share of max_torque at full throttle.
	var max_torque := 136.0
	var max_rpm := 7200.0
	var idle_rpm := 800.0
	var engine_inertia := 0.1
	var friction_c0 := 3.0
	var friction_c1 := 4.5
	var friction_c2 := 8.0
	var fl_torque_engine := false
	var fr_torque_engine := false
	var rl_torque_engine := true
	var rr_torque_engine := true
	var fr_torque_brake := true
	var fl_torque_brake := true
	var rr_torque_brake := true
	var rl_torque_brake := true
	var torque_curve: Curve
	# Differentials.
	var differential := DifferentialType.OPEN
	var minimum_clutch_lsd_force := 100.0
	var clutch_lsd_ramp_factor := 1.0
	var center_diff_split := 0.5 # share of the torque to the front axle when both are driven
	var TBR := 2.0
	var SLIP_THRESHOLD := 0.01
	# Gearbox. gear_ratio: reverse, neutral, then the forward gears.
	var gear_ratio: Array[float] = [-3.758, 0.0, 3.136, 1.888, 1.330, 1.000, 0.814]
	var drive_train_efficeny := 1.0
	var final_drive := 4.3
	var max_clutch_torque := 262.5
	var time_per_shift := 0.15
	# Wheels and tyres.
	var wheel_radius: Array[float] = [0.2885, 0.2885, 0.2885, 0.2885]
	var wheel_inertia: Array[float] = [0.8, 0.8, 0.8, 0.8]
	var rolling_resistance_coeff := 0.0105
	var brush_Csx: Array[float] = [65000.0, 65000.0, 65000.0, 65000.0] # N per unit of slip ratio
	var brush_Csy: Array[float] = [50000.0, 50000.0, 50000.0, 50000.0] # N per radian of slip angle
	var brush_mu: Array[float] = [1.25, 1.25, 1.25, 1.25]
	# Air. A negative downforce_lift_coefficient pushes the car down.
	var drag_coefficient := 0.33
	var downforce_lift_coefficient := -0.1
	var air_density := 1.225
	var drag_frontal_area := 1.9
	var downforce_lift_area := 1.9
	var aero_balance_front := 0.5


class Suspension extends RefCounted:
	var wheel_spring_force: Array[float] = [0.0, 0.0, 0.0, 0.0] # N along the spring; Shift keeps the vector
	var compression: Array[float] = [0.0, 0.0, 0.0, 0.0]


class Brake extends RefCounted:
	var wheel_brake_torque: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var active_wheels_brake := 0
	var brake_torque := 0.0
	var input_brake := 0.0


class Motor extends RefCounted:
	var wheel_engine_torque: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var engine_torque := 0.0
	var engine_rpm := 0.0
	var engine_angular_velocity := 0.0
	var clutch_torque_on_engine := 0.0
	var engine_driven_count := 0
	var power := 1.0 # (this game's) what is left of a damaged engine's torque


class Transmission extends RefCounted:
	var is_shifting := false
	var current_gear_ratio := 0.0
	var shift_timer := 0.0
	var current_gear := 1 # 0 reverse, 1 neutral, 2.. the forward gears


class Wheels extends RefCounted:
	var wheel_angular_velocity: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var longitude_force: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var lateral_force: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var slip_ratio: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var slip_angle: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var forward_speed := 0.0
	var side_velocity := 0.0
	var wheel_surface_speed := 0.0
	var rolling_speed: Array[float] = [0.0, 0.0, 0.0, 0.0] # (this game's) forward_speed, kept for each wheel
	var normal_load: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var friction_limit: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var slip_force_x: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var slip_force_y: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var s_combined: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var theta: Array[float] = [0.0, 0.0, 0.0, 0.0] # 1 and over: the whole contact patch slides
	var total_force: Array[float] = [0.0, 0.0, 0.0, 0.0]
	# (This game's.) The ground under each tyre: its grip as a share of dry asphalt's, and
	# its rolling resistance in place of Values.rolling_resistance_coeff.
	var ground_grip: Array[float] = [1.0, 1.0, 1.0, 1.0]
	var ground_roll: Array[float] = [0.0105, 0.0105, 0.0105, 0.0105]


class Steering extends RefCounted:
	var target_fl := 0.0
	var target_fr := 0.0
	var inner := 0.0
	var outer := 0.0
	var input_turn := 0.0
	var steering_amount := 0.0
	var max_angle := 0.0
	var fl := 0.0 # where the wheels point (Shift turns its ray nodes)
	var fr := 0.0


class Assists extends RefCounted:
	var abs_active: Array[bool] = [false, false, false, false]
	var abs_input_brake: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var tc_input_brake: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var tc_active: Array[bool] = [false, false, false, false]
	var tc_factor: Array[float] = [1.0, 1.0, 1.0, 1.0]


# ------------------------------------------------------------------ suspension.gd

# One wheel's spring, damper and anti-roll bar. `colliding`: the wheel's ray reaches the
# ground; `squeezed`: the ray's rest length less how far down the ground is (m);
# `relative_vel`: the body's speed along the spring's up direction where the wheel is (m/s).
# Leaves the force in data.wheel_spring_force[i], to be applied along the spring.
static func suspension_proccess(i: int, colliding: bool, squeezed: float, relative_vel: float, data: Suspension, mass: float, values: Values) -> void:
	if colliding:
		var sprung_mass := _sprung_mass_calc(mass, values, i)
		var k := _spring_rate_calc(mass, values, i)
		var spring_dampning := _spring_dampning_calc(relative_vel, values, k, sprung_mass, i)
		var arb_force := _anti_roll_bar_calc(data, values)
		data.compression[i] = _compression_calc(squeezed, values, i)
		_spring_force_calc(data, k, spring_dampning, arb_force, i)
	else:
		data.compression[i] = 0.0
		data.wheel_spring_force[i] = 0.0 # (Shift leaves the last force standing; nothing reads it in the air)


static func _anti_roll_bar_calc(data: Suspension, values: Values) -> Array[float]:
	var arb_force: Array[float] = [0.0, 0.0, 0.0, 0.0]
	# (Put right: Shift has -arb on the left wheel and +arb on the right, which takes force
	# from the side that is pressed in and so helps the car lean.)
	if values.front_antiroll_bar:
		var arb := values.front_antiroll_bar_stiffness * (data.compression[0] - data.compression[1])
		arb_force[0] = arb
		arb_force[1] = -arb
	if values.rear_antiroll_bar:
		var arb := values.rear_antiroll_bar_stiffness * (data.compression[2] - data.compression[3])
		arb_force[2] = arb
		arb_force[3] = -arb
	return arb_force


static func _sprung_mass_calc(mass: float, values: Values, i: int) -> float:
	return mass * values.weight_distribution[i]


static func _spring_rate_calc(mass: float, values: Values, i: int) -> float:
	var sprung_mass := mass * values.weight_distribution[i]
	var omega_n := TAU * values.ride_frequency[i]
	return sprung_mass * omega_n * omega_n


static func _spring_dampning_calc(relative_vel: float, values: Values, k: float, sprung_mass: float, i: int) -> float:
	var c_crit := 2.0 * sqrt(k * sprung_mass)
	var c := values.damper_ratio[i] * c_crit
	return c * pow(absf(relative_vel), values.velocity_exponent) * signf(relative_vel)


static func _spring_force_calc(data: Suspension, k: float, spring_dampning: float, arb_force: Array[float], i: int) -> void:
	var spring_force := k * data.compression[i]
	# (Put right: no less than nothing. Shift lets this go negative and then takes its size
	# as the load on the tyre.)
	data.wheel_spring_force[i] = maxf(spring_force - spring_dampning + arb_force[i], 0.0)


static func _compression_calc(squeezed: float, values: Values, i: int) -> float:
	return clampf(squeezed, 0.0, values.max_compression[i])


# ------------------------------------------------------------------ brush_tire.gd

# One tyre's force on the car. `forward` and `sideways` are the wheel's own directions
# (Shift: the ray's -Z and X), `velocity_at_wheel` the body's velocity where the tyre
# touches. The force is to be applied at the contact point.
static func get_wheel_forces(i: int, colliding: bool, velocity_at_wheel: Vector3, forward: Vector3, sideways: Vector3,
		wheel_data: Wheels, suspension_data: Suspension, values: Values) -> Vector3:
	_core_values_calc(i, velocity_at_wheel, forward, sideways, wheel_data, values, suspension_data)
	if not colliding:
		return Vector3.ZERO
	_slip_calc(wheel_data, i)
	_slip_force_calc(wheel_data, i, values)
	_total_force_calc(wheel_data, i, values)
	_force_split_calc(wheel_data, i)
	return _force_vector_calc(forward, sideways, wheel_data, i)


static func _core_values_calc(i: int, velocity_at_wheel: Vector3, forward: Vector3, sideways: Vector3,
		wheel_data: Wheels, values: Values, suspension_data: Suspension) -> void:
	wheel_data.side_velocity = velocity_at_wheel.dot(sideways)
	wheel_data.forward_speed = velocity_at_wheel.dot(forward)
	wheel_data.rolling_speed[i] = wheel_data.forward_speed
	wheel_data.wheel_surface_speed = wheel_data.wheel_angular_velocity[i] * values.wheel_radius[i]
	wheel_data.normal_load[i] = suspension_data.wheel_spring_force[i]


# (Shift: a car moving slower than 1 mm/s has no slip, so no tyre force at all. Its cars
# are never that still. Ours stand perfectly still, and one that did never pulled away
# however fast its wheels spun: here such a car's slip is measured against 1 mm/s.)
static func _slip_calc(wheel_data: Wheels, i: int) -> void:
	var rolling := maxf(absf(wheel_data.forward_speed), 0.001)
	wheel_data.slip_angle[i] = -(atan(wheel_data.side_velocity / rolling))
	wheel_data.slip_ratio[i] = (wheel_data.wheel_surface_speed - wheel_data.forward_speed) / rolling


# The linear part of the brush model: slip times the tyre's stiffness.
static func _slip_force_calc(wheel_data: Wheels, i: int, values: Values) -> void:
	var sx := values.brush_Csx[i] * wheel_data.slip_ratio[i]
	var sy := values.brush_Csy[i] * tan(wheel_data.slip_angle[i])
	wheel_data.slip_force_x[i] = sx
	wheel_data.slip_force_y[i] = sy
	wheel_data.s_combined[i] = sqrt(sx * sx + sy * sy)


# The size of the tyre's force: it grows with the slip until the whole contact patch
# slides (theta 1), and from there it is the friction limit.
static func _total_force_calc(wheel_data: Wheels, i: int, values: Values) -> void:
	wheel_data.friction_limit[i] = values.brush_mu[i] * wheel_data.ground_grip[i] * wheel_data.normal_load[i]
	var mu_Fz := wheel_data.friction_limit[i]
	if mu_Fz > 0.001:
		wheel_data.theta[i] = wheel_data.s_combined[i] / (3.0 * mu_Fz)
	else:
		wheel_data.theta[i] = 0.0
	var theta := wheel_data.theta[i]
	if theta <= 1.0:
		wheel_data.total_force[i] = mu_Fz * (3.0 * theta - 3.0 * theta * theta + theta * theta * theta)
	else:
		wheel_data.total_force[i] = mu_Fz


static func _force_split_calc(wheel_data: Wheels, i: int) -> void:
	var s_combined := wheel_data.s_combined[i]
	if s_combined > 0.0001:
		var F_total := wheel_data.total_force[i]
		wheel_data.longitude_force[i] = F_total * (wheel_data.slip_force_x[i] / s_combined)
		wheel_data.lateral_force[i] = F_total * (wheel_data.slip_force_y[i] / s_combined)
	else:
		wheel_data.longitude_force[i] = 0.0
		wheel_data.lateral_force[i] = 0.0


static func _force_vector_calc(forward: Vector3, sideways: Vector3, wheel_data: Wheels, i: int) -> Vector3:
	return wheel_data.longitude_force[i] * forward + wheel_data.lateral_force[i] * sideways


# How fast one wheel turns, after the engine, the brakes and the tyre have had their say.
static func get_wheel_angular_velocity(i: int, colliding: bool, delta: float, wheel_data: Wheels, engine_data: Motor,
		brake_data: Brake, suspension_data: Suspension, values: Values) -> void:
	var net_torque: float
	var spinning := wheel_data.wheel_angular_velocity[i]
	if not colliding:
		# In the air.
		var brake_torque := brake_data.wheel_brake_torque[i] * signf(spinning) if signf(spinning) != 0.0 else brake_data.wheel_brake_torque[i]
		var air_drag_coeff := 0.001 * absf(spinning)
		net_torque = engine_data.wheel_engine_torque[i] - brake_torque
		wheel_data.wheel_angular_velocity[i] = (spinning + (net_torque / values.wheel_inertia[i]) * delta) / (1.0 + (air_drag_coeff / values.wheel_inertia[i]) * delta)
	else:
		# On the ground.
		var normal_force := suspension_data.wheel_spring_force[i]
		var rolling_resistance := wheel_data.ground_roll[i] * normal_force * values.wheel_radius[i] * signf(spinning)
		if STEADY_WHEELS:
			net_torque = engine_data.wheel_engine_torque[i] - brake_data.wheel_brake_torque[i] - rolling_resistance
			wheel_data.wheel_angular_velocity[i] = _wheel_speed_solve(i, spinning + (net_torque / values.wheel_inertia[i]) * delta, delta, wheel_data, values)
		else:
			var ground_reaction_torque := wheel_data.longitude_force[i] * values.wheel_radius[i]
			net_torque = engine_data.wheel_engine_torque[i] - brake_data.wheel_brake_torque[i] - ground_reaction_torque - rolling_resistance
			wheel_data.wheel_angular_velocity[i] += (net_torque / values.wheel_inertia[i]) * delta
		# The brakes can stop the wheel but never turn it backwards.
		if brake_data.wheel_brake_torque[i] > 0.0 and wheel_data.wheel_angular_velocity[i] < 0.0:
			wheel_data.wheel_angular_velocity[i] = 0.0


# (This game's.) Shift works out the tyre's push from how fast the wheel turned at the start
# of the step and then lets that push turn the wheel for the whole step. A wheel is light
# and a tyre is stiff, so below about 90 km/h (Shift's own demo car, by its own numbers)
# that carries a rolling wheel past the road's speed and back again, step after step, with
# the tyre at the limit of its grip both ways: measured here, a car that only coasted at
# 20 km/h had all four tyres sliding. With STEADY_WHEELS the wheel's new speed and the
# push that goes with it are found together instead (the speed at which the two agree),
# using Shift's tyre formulas as they are. `free` is the speed the wheel would have without
# the road.
const STEADY_WHEELS := true

static func _wheel_speed_solve(i: int, free: float, delta: float, wheel_data: Wheels, values: Values) -> float:
	var radius := values.wheel_radius[i]
	var gain := delta * radius / values.wheel_inertia[i] # rad/s the wheel loses in this step per newton
	var most := gain * wheel_data.friction_limit[i]
	if most <= 0.000001:
		return free
	# The answer lies between the road taking all it can and giving all it can, and
	# speed + gain * force(speed) only ever rises with the speed.
	var low := free - most
	var high := free + most
	var miss_low := low + gain * _longitude_force_at(low * radius, wheel_data, i, values) - free
	var miss_high := high + gain * _longitude_force_at(high * radius, wheel_data, i, values) - free
	var side := 0
	for step in 12:
		if miss_high - miss_low < 0.000001:
			break
		var speed := (low * miss_high - high * miss_low) / (miss_high - miss_low)
		var miss := speed + gain * _longitude_force_at(speed * radius, wheel_data, i, values) - free
		if absf(miss) < 0.004:
			return speed
		if miss > 0.0:
			high = speed
			miss_high = miss
			if side == 1:
				miss_low *= 0.5
			side = 1
		else:
			low = speed
			miss_low = miss
			if side == -1:
				miss_high *= 0.5
			side = -1
	return (low + high) * 0.5


# The forward push of tyre `i` (N) if its tread moved at `surface_speed` (m/s), everything
# else as get_wheel_forces left it: the same sums as _slip_calc to _force_split_calc.
static func _longitude_force_at(surface_speed: float, wheel_data: Wheels, i: int, values: Values) -> float:
	var forward := wheel_data.rolling_speed[i]
	var sx := values.brush_Csx[i] * (surface_speed - forward) / maxf(absf(forward), 0.001)
	var sy := wheel_data.slip_force_y[i]
	var s_combined := sqrt(sx * sx + sy * sy)
	var mu_Fz := wheel_data.friction_limit[i]
	if s_combined <= 0.0001 or mu_Fz <= 0.001:
		return 0.0
	var theta := s_combined / (3.0 * mu_Fz)
	var total := mu_Fz * (3.0 * theta - 3.0 * theta * theta + theta * theta * theta) if theta <= 1.0 else mu_Fz
	return total * (sx / s_combined)


# ------------------------------------------------------------------ motor.gd

# The engine, the clutch and the differentials. `throttle_input` 0..1; `clutch_input` is
# the clutch pedal, 1 pressed to the floor.
static func motor_process(delta: float, engine_data: Motor, transmission_data: Transmission, wheel_data: Wheels, values: Values,
		throttle_input: float, clutch_input: float) -> void:
	_driven_count_calc(values, engine_data)
	_engine_torque_calc(engine_data, values, throttle_input)
	_clutch_torque_calc(transmission_data, wheel_data, engine_data, values, delta, clutch_input)
	_engine_rpm_calc(engine_data, values, delta, throttle_input)
	_wheel_torque_divison(transmission_data, engine_data, wheel_data, values)


static func _driven_wheels(values: Values) -> Array[bool]:
	return [values.fl_torque_engine, values.fr_torque_engine, values.rl_torque_engine, values.rr_torque_engine]


static func _driven_count_calc(values: Values, engine_data: Motor) -> void:
	var driven_wheels := _driven_wheels(values)
	var driven_count := 0
	for i in range(4):
		if driven_wheels[i]:
			driven_count += 1
	engine_data.engine_driven_count = driven_count


static func _angular_velocity_sum_calc(wheel_data: Wheels, values: Values) -> float:
	var driven_wheels := _driven_wheels(values)
	var angular_velocity_sum := 0.0
	for i in range(4):
		if driven_wheels[i]:
			angular_velocity_sum += wheel_data.wheel_angular_velocity[i]
	return angular_velocity_sum


static func _engine_torque_calc(engine_data: Motor, values: Values, throttle_input: float) -> void:
	var normalized_rpm := engine_data.engine_rpm / values.max_rpm
	engine_data.engine_torque = values.torque_curve.sample(normalized_rpm) * values.max_torque * throttle_input * engine_data.power


static func _engine_friction_calc(engine_data: Motor, values: Values) -> float:
	var normalized_rpm := engine_data.engine_rpm / values.max_rpm
	var base_friction := values.friction_c0
	var linear_friction := values.friction_c1 * normalized_rpm
	var quadratic_friction := values.friction_c2 * normalized_rpm * normalized_rpm
	return base_friction + linear_friction + quadratic_friction


# The torque through the clutch: what would bring the engine and the driven wheels to one
# speed within this step, and no more than the clutch can hold. Positive slows the engine.
static func _clutch_torque_calc(transmission_data: Transmission, wheel_data: Wheels, engine_data: Motor, values: Values,
		delta: float, clutch_input: float) -> void:
	if transmission_data.is_shifting or transmission_data.current_gear == 1:
		engine_data.clutch_torque_on_engine = 0.0
		return
	var drivetrain_ratio := transmission_data.current_gear_ratio * values.final_drive
	if absf(drivetrain_ratio) < 0.0001:
		engine_data.clutch_torque_on_engine = 0.0
		return
	if engine_data.engine_driven_count <= 0:
		engine_data.clutch_torque_on_engine = 0.0
		return
	var current_clutch := 1.0 - clutch_input
	var max_transferable_torque := values.max_clutch_torque * current_clutch
	var angular_velocity_sum := _angular_velocity_sum_calc(wheel_data, values)
	var clutch_ang_vel := (angular_velocity_sum / engine_data.engine_driven_count) * drivetrain_ratio
	# (Shift: wheel_inertia / ratio squared, times the number of driven wheels.)
	var driven_wheels := _driven_wheels(values)
	var reflected_inertia := 0.0
	for i in range(4):
		if driven_wheels[i]:
			reflected_inertia += values.wheel_inertia[i] / (drivetrain_ratio * drivetrain_ratio)
	var combined_inertia := values.engine_inertia + reflected_inertia
	var total_angular_momentum := (engine_data.engine_angular_velocity * values.engine_inertia) + (clutch_ang_vel * reflected_inertia)
	var full_lock_ang_vel := total_angular_momentum / combined_inertia
	var required_torque := (values.engine_inertia * (engine_data.engine_angular_velocity - full_lock_ang_vel)) / delta
	engine_data.clutch_torque_on_engine = clampf(required_torque, -1.0 * max_transferable_torque, max_transferable_torque)


static func _engine_rpm_calc(engine_data: Motor, values: Values, delta: float, throttle_input: float) -> void:
	var engine_friction := _engine_friction_calc(engine_data, values)
	var net_engine_torque := engine_data.engine_torque - ((1.0 - throttle_input) * engine_friction) - engine_data.clutch_torque_on_engine
	if engine_data.engine_angular_velocity >= values.max_rpm * TAU / 60.0:
		net_engine_torque = -engine_data.clutch_torque_on_engine - 1.0 # the rev limiter
	if engine_data.engine_angular_velocity < 0.0:
		engine_data.engine_angular_velocity = 0.0
	var engine_angular_accel := net_engine_torque / values.engine_inertia
	engine_data.engine_angular_velocity += engine_angular_accel * delta
	engine_data.engine_rpm = engine_data.engine_angular_velocity * 60.0 / TAU


# The torque at the wheels, shared out: between the axles by center_diff_split, and across
# each driven axle by its differential.
static func _wheel_torque_divison(transmission_data: Transmission, engine_data: Motor, wheel_data: Wheels, values: Values) -> void:
	var driven_wheels := _driven_wheels(values)
	var drivetrain_ratio := transmission_data.current_gear_ratio * values.final_drive
	var torque_at_wheels := engine_data.clutch_torque_on_engine * drivetrain_ratio * values.drive_train_efficeny
	var front_driven := values.fl_torque_engine and values.fr_torque_engine
	var rear_driven := values.rl_torque_engine and values.rr_torque_engine
	var do_front := false
	var do_rear := false
	if front_driven and rear_driven:
		do_front = true
		do_rear = true
	elif front_driven:
		do_front = true
	elif rear_driven:
		do_rear = true
	else:
		var per_wheel_torque := torque_at_wheels / engine_data.engine_driven_count if engine_data.engine_driven_count > 0 else 0.0
		for i in range(4):
			engine_data.wheel_engine_torque[i] = per_wheel_torque if driven_wheels[i] else 0.0
	var both_driven := do_front and do_rear
	for axle_index in range(2):
		var active := do_front if axle_index == 0 else do_rear
		if not active:
			# (Shift leaves an undriven axle's torque as it was, which is nothing.)
			continue
		var idx_a := 0 if axle_index == 0 else 2
		var idx_b := 1 if axle_index == 0 else 3
		var axle_torque: float
		if both_driven:
			axle_torque = torque_at_wheels * values.center_diff_split if axle_index == 0 else torque_at_wheels * (1.0 - values.center_diff_split)
		else:
			axle_torque = torque_at_wheels
		var slip_a := wheel_data.slip_ratio[idx_a]
		var slip_b := wheel_data.slip_ratio[idx_b]
		var T_lock: float
		var T_high := axle_torque / 2.0
		var T_low := axle_torque / 2.0
		if values.differential == DifferentialType.TORSEN_LSD:
			if minf(slip_a, slip_b) <= 0.0:
				T_high = axle_torque / 2.0
				T_low = axle_torque / 2.0
			else:
				T_high = axle_torque * (values.TBR / (values.TBR + 1.0))
				T_low = axle_torque * (1.0 / (values.TBR + 1.0))
		elif values.differential == DifferentialType.CLUTCH_LSD:
			var sign_val := 1.0 if axle_torque >= 0.0 else -1.0
			var abs_axle := absf(axle_torque)
			T_lock = values.minimum_clutch_lsd_force + (abs_axle * values.clutch_lsd_ramp_factor)
			T_lock = minf(T_lock, abs_axle / 2.0)
			T_high = sign_val * ((abs_axle / 2.0) + T_lock)
			T_low = sign_val * maxf((abs_axle / 2.0) - T_lock, 0.0)
		# (ELECTRONIC_LSD is not written in Shift either: it shares evenly, like OPEN.)
		# The wheel that slips more gets the smaller share. (Shift compares the slips as
		# they are, which is right while the engine pushes the car forwards. In reverse and
		# when the engine holds the car back, slip the way the torque turns the wheel is
		# below zero, and the wheel that slipped more got the larger share: reversing, one
		# wheel spun and the other did nothing.)
		var diff := (slip_a - slip_b) * (1.0 if axle_torque >= 0.0 else -1.0)
		if diff > values.SLIP_THRESHOLD:
			engine_data.wheel_engine_torque[idx_a] = T_low
			engine_data.wheel_engine_torque[idx_b] = T_high
		elif -diff > values.SLIP_THRESHOLD:
			engine_data.wheel_engine_torque[idx_a] = T_high
			engine_data.wheel_engine_torque[idx_b] = T_low
		else:
			engine_data.wheel_engine_torque[idx_a] = axle_torque / 2.0
			engine_data.wheel_engine_torque[idx_b] = axle_torque / 2.0


# ------------------------------------------------------------------ transmission.gd

# A manual gearbox: a gear goes in only with the clutch pedal down, and takes time_per_shift.
static func transmission_process(delta: float, data: Transmission, values: Values, shift_up_input: bool, shift_down_input: bool, clutch_iput: float) -> void:
	gear_change(data, values, shift_up_input, shift_down_input, clutch_iput)
	gear_ratio_change(data, delta, values)


static func gear_change(data: Transmission, values: Values, shift_up_input: bool, shift_down_input: bool, clutch_iput: float) -> void:
	var target_clutch := clutch_iput
	if not data.is_shifting and target_clutch > 0.95:
		if shift_up_input and data.current_gear < values.gear_ratio.size() - 1:
			data.current_gear += 1
			data.is_shifting = true
			data.shift_timer = values.time_per_shift
		elif shift_down_input and data.current_gear > 0:
			data.current_gear -= 1
			data.is_shifting = true
			data.shift_timer = values.time_per_shift


static func gear_ratio_change(data: Transmission, delta: float, values: Values) -> void:
	if data.is_shifting:
		data.current_gear_ratio = 0.0
		data.shift_timer -= delta
		if data.shift_timer <= 0.0:
			data.current_gear_ratio = values.gear_ratio[data.current_gear]
			data.is_shifting = false


# ------------------------------------------------------------------ brake.gd

static func brake_process(_delta: float, BrakeData: Brake, AssistsData: Assists, values: Values, brake_input: float) -> void:
	BrakeData.input_brake = brake_input
	_active_brake_wheels_calc(BrakeData, values)
	_brake_torque_calc(BrakeData, AssistsData, values)


static func _brake_wheels(values: Values) -> Array[bool]:
	return [values.fl_torque_brake, values.fr_torque_brake, values.rl_torque_brake, values.rr_torque_brake]


static func _active_brake_wheels_calc(BrakeData: Brake, values: Values) -> void:
	var brake_wheels := _brake_wheels(values)
	BrakeData.active_wheels_brake = 0
	for i in range(4):
		if brake_wheels[i]:
			BrakeData.active_wheels_brake += 1


static func _brake_torque_calc(BrakeData: Brake, AssistsData: Assists, values: Values) -> void:
	var brake_wheels := _brake_wheels(values)
	if BrakeData.input_brake <= 0.0 or BrakeData.active_wheels_brake == 0:
		for i in range(4):
			BrakeData.wheel_brake_torque[i] = 0.0
		return
	for i in range(4):
		if AssistsData.abs_active[i] != true:
			BrakeData.brake_torque = (BrakeData.input_brake * values.max_brake_torque) / BrakeData.active_wheels_brake
		elif AssistsData.abs_active[i] == true:
			BrakeData.brake_torque = (maxf(AssistsData.abs_input_brake[i], AssistsData.tc_input_brake[i]) * values.max_brake_torque) / BrakeData.active_wheels_brake
	for i in range(4):
		if brake_wheels[i]:
			BrakeData.wheel_brake_torque[i] = BrakeData.brake_torque * values.brake_balance[i]
		else:
			BrakeData.wheel_brake_torque[i] = 0.0


# ------------------------------------------------------------------ steering.gd

# `steering` is +1 for full left, -1 for full right.
static func steering_proccess(delta: float, steering_data: Steering, values: Values, steering: float) -> void:
	_steering_input_calc(values, steering_data, steering)
	_inner_outer_turn_calc(values, steering_data)
	_ackermann_target_calc(values, steering_data)
	_apply_wheel_steering(delta, values, steering_data)


static func _steering_input_calc(values: Values, steering_data: Steering, steering: float) -> void:
	steering_data.input_turn = steering
	steering_data.max_angle = deg_to_rad(values.max_tire_turn_angle)
	steering_data.steering_amount = clampf(
		(steering_data.input_turn * deg_to_rad(values.steering_wheel_travel)) / values.steering_ratio,
		-steering_data.max_angle,
		steering_data.max_angle
	)


# The Ackermann angles: the inner front wheel follows a tighter circle than the outer one.
static func _inner_outer_turn_calc(values: Values, steering_data: Steering) -> void:
	if absf(steering_data.steering_amount) < 0.0001:
		steering_data.inner = 0.0
		steering_data.outer = 0.0
		return
	var L := values.wheel_base
	var W := values.track
	var R := L / tan(absf(steering_data.steering_amount))
	steering_data.inner = atan(L / (R - W * 0.5))
	steering_data.outer = atan(L / (R + W * 0.5))


static func _ackermann_target_calc(values: Values, steering_data: Steering) -> void:
	# (Turning left, the left wheel is the inner one. Shift has them the other way round.)
	if steering_data.steering_amount > 0.0:
		steering_data.target_fl = lerpf(steering_data.steering_amount, steering_data.inner, values.ackermann_factor)
		steering_data.target_fr = lerpf(steering_data.steering_amount, steering_data.outer, values.ackermann_factor)
	else:
		steering_data.target_fr = lerpf(steering_data.steering_amount, -steering_data.inner, values.ackermann_factor)
		steering_data.target_fl = lerpf(steering_data.steering_amount, -steering_data.outer, values.ackermann_factor)


static func _apply_wheel_steering(delta: float, values: Values, steering_data: Steering) -> void:
	steering_data.fl = move_toward(steering_data.fl, steering_data.target_fl, values.tire_turn_speed * delta)
	steering_data.fr = move_toward(steering_data.fr, steering_data.target_fr, values.tire_turn_speed * delta)


# ------------------------------------------------------------------ assists.gd

static func abs_proccess(delta: float, assists_data: Assists, brake_data: Brake, wheel_data: Wheels, values: Values) -> void:
	var channel_type: Array = []
	if values.current_abs_mode == AbsType.ONE_CHANNEL:
		channel_type = [[0, 1], [2, 3]]
	if values.current_abs_mode == AbsType.TWO_CHANNEL:
		channel_type = [[0, 1, 2, 3]]
	if values.current_abs_mode == AbsType.THREE_CHANNEL:
		channel_type = [[0], [1], [2, 3]]
	if values.current_abs_mode == AbsType.FOUR_CHANNEL:
		channel_type = [[0], [1], [2], [3]]
	if not values.abs:
		for i in range(4):
			assists_data.abs_active[i] = false
			assists_data.abs_input_brake[i] = brake_data.input_brake
		return # (Shift carries on into the loop below with the switch off)
	for channel: Array in channel_type:
		var slip := -INF
		for w: int in channel:
			slip = maxf(slip, wheel_data.slip_ratio[w])
		var active := assists_data.abs_active[channel[0]]
		if active:
			if slip < values.abs_slip_apply: # channel has recovered
				active = false
		elif slip > values.abs_slip_release: # channel slipping too much
			active = true
		var target := brake_data.input_brake
		if active:
			target *= values.abs_pedal_target
		for w: int in channel:
			assists_data.abs_active[w] = active
			var current := assists_data.abs_input_brake[w]
			var rate := values.abs_rate_release if target < current else values.abs_rate_apply
			assists_data.abs_input_brake[w] = move_toward(current, target, rate * delta)


static func tc_proccess(delta: float, assists_data: Assists, brake_data: Brake, EngineData: Motor, wheel_data: Wheels, values: Values) -> void:
	if not values.tc:
		for i in range(4):
			assists_data.tc_active[i] = false
			assists_data.tc_factor[i] = 1.0
			assists_data.tc_input_brake[i] = 0.0
		return
	if values.current_tc_type == TcType.TORQUE_VECTORING:
		for i in range(4):
			var slip := wheel_data.slip_ratio[i]
			_tc_engine_step(i, slip, delta, assists_data, values)
			_tc_brake_step(i, delta, assists_data, brake_data, EngineData, values)
			EngineData.wheel_engine_torque[i] *= assists_data.tc_factor[i]
	if values.current_tc_type == TcType.WORST_SLIP:
		var worst := -1.0
		for i in range(4):
			if absf(EngineData.wheel_engine_torque[i]) > 0.0:
				worst = maxf(worst, wheel_data.slip_ratio[i])
		_tc_engine_step(0, worst, delta, assists_data, values)
		for i in range(4):
			assists_data.tc_active[i] = assists_data.tc_active[0]
			assists_data.tc_factor[i] = assists_data.tc_factor[0]
			EngineData.wheel_engine_torque[i] *= assists_data.tc_factor[i]


static func _tc_engine_step(i: int, slip: float, delta: float, assists_data: Assists, values: Values) -> void:
	if assists_data.tc_active[i]:
		if slip < values.tc_slip_apply: # recovered
			assists_data.tc_active[i] = false
	elif slip > values.tc_slip_release: # spinning too much
		assists_data.tc_active[i] = true
	if values.tc_use_engine_cut == true:
		var target := values.tc_torque_factor if assists_data.tc_active[i] else 1.0
		var current := assists_data.tc_factor[i]
		var rate := values.tc_rate_release if target < current else values.tc_rate_apply
		assists_data.tc_factor[i] = move_toward(current, target, rate * delta)
	else:
		assists_data.tc_factor[i] = 1.0


static func _tc_brake_step(i: int, delta: float, assists_data: Assists, brake_data: Brake, EngineData: Motor, values: Values) -> void:
	var driven := absf(EngineData.wheel_engine_torque[i]) > 0.0
	var target := 0.0
	if values.tc_use_brakes and assists_data.tc_active[i] and driven and brake_data.input_brake < 0.05:
		target = values.tc_brake_pedal_target
	var current := assists_data.tc_input_brake[i]
	var rate := values.tc_brake_rate_apply if target > current else values.tc_brake_rate_release
	assists_data.tc_input_brake[i] = move_toward(current, target, rate * delta)


# ------------------------------------------------------------------ aerodynamics.gd

# Drag, against the way the car moves (N).
static func drag(values: Values, linear_velocity: Vector3) -> Vector3:
	return -(0.5 * values.air_density * linear_velocity * linear_velocity.length() * values.drag_coefficient * values.drag_frontal_area)


# Lift along the car's up direction (N; negative is downforce), and how far along the car
# it acts: between the axles (the wheels furthest forward and back, at front_z and rear_z).
static func lift_and_downforce(values: Values, linear_velocity: Vector3, front_z: float, rear_z: float) -> Vector2:
	var force := 0.5 * values.air_density * linear_velocity.length_squared() * values.downforce_lift_coefficient * values.downforce_lift_area
	return Vector2(force, lerpf(rear_z, front_z, values.aero_balance_front))
