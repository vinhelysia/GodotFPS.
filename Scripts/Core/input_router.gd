extends Node

## Observers may update held input state without consuming the event.
signal input_observed(event: InputEvent)

var _stack: Array[Dictionary] = []


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func push(handler: Callable, unhandled_handler: Callable = Callable()) -> void:
	remove(handler)
	_stack.append({"input": handler, "unhandled": unhandled_handler})


func remove(handler: Callable) -> void:
	for index in range(_stack.size() - 1, -1, -1):
		if _stack[index]["input"] == handler:
			_stack.remove_at(index)
			return


func _input(event: InputEvent) -> void:
	input_observed.emit(event)
	_route(event, "input")


func _unhandled_input(event: InputEvent) -> void:
	_route(event, "unhandled")


func _route(event: InputEvent, phase: String) -> void:
	for index in range(_stack.size() - 1, -1, -1):
		var handler: Callable = _stack[index]["input"]
		var recipient := handler.get_object() as Node
		if not is_instance_valid(recipient) or not recipient.is_inside_tree():
			_stack.remove_at(index)
			continue
		if not recipient.can_process() or recipient.get_viewport() != get_viewport():
			continue
		var callback: Callable = _stack[index][phase]
		if callback.is_valid():
			callback.call(event)
		return
