extends Node

var _checks := 0
var _failures: Array[String] = []
var _signal_results: Array[int] = []


func _ready() -> void:
	var probe := $MixedLanguageProbe
	var callable_loaded := probe.has_method(&"Multiply")
	var signal_loaded := probe.has_signal(&"Completed")
	_check(callable_loaded, "C# node exposes a callable method")
	_check(probe.get(&"Factor") == 7, "Scene applies the Inspector export override")
	if signal_loaded:
		probe.connect(&"Completed", _on_completed)
	if callable_loaded:
		_check(probe.call(&"Multiply", 6) == 42, "GDScript can call the C# method")
	else:
		_check(false, "GDScript can call the C# method")
	_check(_signal_results == [42], "GDScript receives the C# signal and its payload once")

	print("Mixed language check: " + JSON.stringify({
		"checks": _checks,
		"failures": _failures,
		"passed": _failures.is_empty(),
	}))
	if DisplayServer.get_name() == "headless":
		get_tree().quit(0 if _failures.is_empty() else 1)


func _on_completed(result: int) -> void:
	_signal_results.append(result)


func _check(passed: bool, description: String) -> void:
	_checks += 1
	if not passed:
		_failures.append(description)
