@tool
extends EditorPlugin

var _build_button: Button

func _enter_tree() -> void:
	_build_button = Button.new()
	_build_button.text = "Build Rust"
	_build_button.tooltip_text = "Run `cargo build` on rust/Cargo.toml and hot-reload GDExtension"
	_build_button.pressed.connect(_on_build_pressed)
	add_control_to_container(EditorPlugin.CONTAINER_TOOLBAR, _build_button)

func _exit_tree() -> void:
	if is_instance_valid(_build_button):
		remove_control_from_container(EditorPlugin.CONTAINER_TOOLBAR, _build_button)
		_build_button.queue_free()

func _build() -> bool:
	return run_cargo_build(false)

func _on_build_pressed() -> void:
	run_cargo_build( false)

func run_cargo_build(release: bool = false) -> bool:
	var manifest_path := ProjectSettings.globalize_path("res://rust/Cargo.toml")
	var args := PackedStringArray(["build", "--manifest-path", manifest_path])
	if release:
		args.append("--release")
	print("[Rust Tools] Running: cargo ", " ".join(args))
	var output := []
	var exit_code := OS.execute("cargo", args, output, true)
	for line in output:
		if not String(line).strip_edges().is_empty():
			print(line)
	if exit_code != 0:
		push_error("[Rust Tools] cargo build failed with exit code %d" % exit_code)
		return false
	print("[Rust Tools] cargo build succeeded.")
	return true

