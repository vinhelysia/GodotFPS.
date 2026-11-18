class_name RecoilSpring
extends RefCounted
## Exact damped response with two positive decay rates (1/seconds), in any Vector3 units.

var current := Vector3.ZERO
var velocity := Vector3.ZERO


func add_impulse(impulse: Vector3) -> void:
	if impulse.is_finite():
		velocity += impulse


## Normalize the impulse so an isolated shot reaches the authored peak offset.
func kick(peak: Vector3, response: float, recovery: float) -> void:
	var response_rate := maxf(response, 0.001)
	var return_rate := maxf(recovery, 0.001)
	var difference := return_rate - response_rate
	var peak_time := 1.0 / response_rate
	if absf(difference) > 0.0001 * maxf(response_rate, return_rate):
		peak_time = log(return_rate / response_rate) / difference
	add_impulse(peak / _response_weight(peak_time, response_rate, return_rate))


func advance(delta: float, response: float, recovery: float) -> void:
	if not is_finite(delta) or delta <= 0.0:
		return
	var response_rate := maxf(response, 0.001)
	var return_rate := maxf(recovery, 0.001)
	var weight := _response_weight(delta, response_rate, return_rate)
	var restoring := velocity + current * response_rate
	var next_velocity := velocity * exp(-return_rate * delta) - (velocity + current * return_rate) * response_rate * weight
	current = current * exp(-response_rate * delta) + restoring * weight
	velocity = next_velocity
	if current.length_squared() < 1e-12 and velocity.length_squared() < 1e-12:
		reset()


func reset() -> void:
	current = Vector3.ZERO
	velocity = Vector3.ZERO


func _response_weight(delta: float, response_rate: float, return_rate: float) -> float:
	if absf(return_rate - response_rate) <= 0.0001 * maxf(response_rate, return_rate):
		return delta * exp(-response_rate * delta)
	return (exp(-response_rate * delta) - exp(-return_rate * delta)) / (return_rate - response_rate)
