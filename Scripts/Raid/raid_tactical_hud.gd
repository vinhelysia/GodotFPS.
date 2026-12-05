extends CanvasLayer
class_name RaidTacticalHud
## Tarkov [O]-toggleable top-right Raid Clock, Eligible Exfiltrations, Paid V-Ex status,
## MIA Raid Timer Expiration, and In-Raid Objectives overlay.

signal raid_time_expired

@export_range(60.0, 3600.0, 60.0) var raid_duration_seconds: float = 2100.0
@export var exfil_director: Node
@export var power_switch: CogitoSwitch
@export var vex_extract_zone: Area3D
@export var airdrop_director: Node
@export var heli_extract_director: Node
@export var time_director: Node
@export var intel_terminals: Array[Node] = []

var time_remaining: float = 2100.0
var mia_triggered: bool = false
var pinned_open: bool = false
var _peek_timer: float = 7.0
var _panel: PanelContainer
var _clock_label: Label
var _body_label: RichTextLabel
var _completed_intel: Dictionary = {}


func _ready() -> void:
	layer = 3
	time_remaining = raid_duration_seconds
	_build_ui()

	if power_switch != null and not power_switch.switched.is_connected(_on_power_changed):
		power_switch.switched.connect(_on_power_changed)

	if vex_extract_zone != null and vex_extract_zone.has_signal("fare_paid_changed"):
		if not vex_extract_zone.is_connected("fare_paid_changed", _on_vex_paid_changed):
			vex_extract_zone.connect("fare_paid_changed", _on_vex_paid_changed)

	for term in intel_terminals:
		if term != null and term.has_signal("intel_downloaded"):
			if not term.is_connected("intel_downloaded", _on_intel_downloaded):
				term.connect("intel_downloaded", _on_intel_downloaded)

	if airdrop_director != null and airdrop_director.has_signal("airdrop_state_changed"):
		if not airdrop_director.is_connected("airdrop_state_changed", _on_airdrop_changed):
			airdrop_director.connect("airdrop_state_changed", _on_airdrop_changed)

	if heli_extract_director != null and heli_extract_director.has_signal("heli_state_changed"):
		if not heli_extract_director.is_connected("heli_state_changed", _on_heli_changed):
			heli_extract_director.connect("heli_state_changed", _on_heli_changed)

	if time_director != null and time_director.has_signal("preset_changed"):
		if not time_director.is_connected("preset_changed", _on_time_preset_changed):
			time_director.connect("preset_changed", _on_time_preset_changed)

	_refresh_text()


func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.name = "TacticalPanel"
	_panel.anchor_left = 1.0
	_panel.anchor_right = 1.0
	_panel.anchor_top = 0.0
	_panel.anchor_bottom = 0.0
	_panel.offset_left = -408.0
	_panel.offset_right = -18.0
	_panel.offset_top = 18.0
	_panel.offset_bottom = 0.0
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.08, 0.10, 0.85)
	sb.border_width_left = 3
	sb.border_width_top = 1
	sb.border_width_right = 1
	sb.border_width_bottom = 1
	sb.border_color = Color(0.88, 0.62, 0.18, 0.92)
	sb.corner_radius_top_left = 4
	sb.corner_radius_bottom_left = 4
	sb.content_margin_left = 14.0
	sb.content_margin_right = 14.0
	sb.content_margin_top = 10.0
	sb.content_margin_bottom = 10.0
	_panel.add_theme_stylebox_override("panel", sb)
	add_child(_panel)

	var vbox := VBoxContainer.new()
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 6)
	_panel.add_child(vbox)

	_clock_label = Label.new()
	_clock_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_clock_label.add_theme_font_size_override("font_size", 18)
	_clock_label.add_theme_color_override("font_color", Color(0.98, 0.86, 0.45, 1.0))
	vbox.add_child(_clock_label)

	_body_label = RichTextLabel.new()
	_body_label.bbcode_enabled = true
	_body_label.fit_content = true
	_body_label.scroll_active = false
	_body_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body_label.add_theme_font_size_override("normal_font_size", 14)
	vbox.add_child(_body_label)


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var ke := event as InputEventKey
		if ke.pressed and not ke.echo and ke.keycode == KEY_O:
			toggle_overlay()
			get_viewport().set_input_as_handled()


func toggle_overlay() -> void:
	if _panel.visible and _peek_timer <= 0.0:
		pinned_open = false
		_panel.visible = false
	else:
		pinned_open = not pinned_open
		_peek_timer = 0.0
		_panel.visible = pinned_open
	_refresh_text()


func peek_overlay(seconds: float = 6.0) -> void:
	_peek_timer = maxf(_peek_timer, seconds)
	_panel.visible = true
	_refresh_text()


func _on_power_changed(_is_on: bool) -> void:
	peek_overlay(6.5)


func _on_vex_paid_changed(_is_paid: bool) -> void:
	peek_overlay(6.5)


func _on_intel_downloaded(term_id: StringName) -> void:
	_completed_intel[term_id] = true
	peek_overlay(6.5)


func _on_airdrop_changed(_status: String) -> void:
	peek_overlay(6.5)


func _on_heli_changed(_status: String) -> void:
	peek_overlay(6.5)


func _on_time_preset_changed(_idx: int, _name: String) -> void:
	peek_overlay(5.0)


func force_expire_mia() -> void:
	time_remaining = 0.0
	_trigger_mia_if_needed()


func _trigger_mia_if_needed() -> void:
	if mia_triggered or time_remaining > 0.0:
		return
	mia_triggered = true
	peek_overlay(12.0)
	raid_time_expired.emit()
	var raid_root := get_parent()
	if raid_root != null and raid_root.has_method("finish_raid") and bool(raid_root.get("active_raid")):
		raid_root.finish_raid(false)


func _process(delta: float) -> void:
	if not mia_triggered:
		time_remaining = maxf(0.0, time_remaining - delta)
		if time_remaining <= 300.0 and time_remaining + delta > 300.0:
			peek_overlay(8.0)
		if time_remaining <= 0.0:
			_trigger_mia_if_needed()

	if not pinned_open and _peek_timer > 0.0:
		_peek_timer = maxf(0.0, _peek_timer - delta)
		if _peek_timer == 0.0:
			_panel.visible = false
	if _panel.visible:
		_refresh_text()


func get_summary_text() -> String:
	return _body_label.get_parsed_text() if _body_label != null else ""


func _refresh_text() -> void:
	if _clock_label == null or _body_label == null:
		return
	var mins := int(time_remaining) / 60
	var secs := int(time_remaining) % 60
	if mia_triggered:
		_clock_label.text = "RAID TIME  00:00  —  MISSING IN ACTION"
		_clock_label.add_theme_color_override("font_color", Color(1.0, 0.28, 0.22, 1.0))
	elif time_remaining <= 300.0:
		_clock_label.text = "RAID TIME  %02d:%02d  [URGENT]   [O] Status" % [mins, secs]
		_clock_label.add_theme_color_override("font_color", Color(1.0, 0.36, 0.24, 1.0))
	else:
		_clock_label.text = "RAID TIME  %02d:%02d     [O] Status" % [mins, secs]
		_clock_label.add_theme_color_override("font_color", Color(0.98, 0.86, 0.45, 1.0))

	var entry_name := "SW Checkpoint"
	var exfils: PackedStringArray = []
	if exfil_director != null:
		var idx: int = int(exfil_director.get("active_entry_index"))
		var names: PackedStringArray = exfil_director.get("entry_names")
		if idx >= 0 and idx < names.size():
			entry_name = names[idx]
		exfils = exfil_director.get("active_extract_names")

	var powered := power_switch != null and power_switch.is_on
	var vex_paid := vex_extract_zone != null and bool(vex_extract_zone.get("fare_paid"))
	var vex_cost: int = int(vex_extract_zone.get("required_credits")) if vex_extract_zone != null else 50

	var lines: PackedStringArray = []
	lines.append("[color=#b8c6d4]Infiltration:[/color] [b]%s[/b]" % entry_name)
	lines.append("[color=#9fb2c4]Eligible Exfiltrations:[/color]")
	for ex in exfils:
		if ex.contains("Substation"):
			if powered:
				lines.append("  [color=#3ef08a]• E-4 Substation Bunker [POWERED — OPEN][/color]")
			else:
				lines.append("  [color=#ff6852]• E-4 Substation Bunker [LOCKED — B05 Power][/color]")
		elif ex.contains("V-Ex"):
			if vex_paid:
				lines.append("  [color=#3ef08a]• E-5 North Convoy V-Ex [FARE PAID — READY][/color]")
			else:
				lines.append("  [color=#f5c542]• E-5 North Convoy V-Ex [%d Credits][/color]" % vex_cost)
		elif ex.contains("UH-60A"):
			var h_lbl := "STANDBY — Call Radio"
			if heli_extract_director != null and heli_extract_director.has_method("get_status_label"):
				h_lbl = heli_extract_director.get_status_label()
			var h_col := "#3ef08a" if h_lbl.begins_with("BOARDING") else ("#ff9442" if (h_lbl.begins_with("INBOUND") or h_lbl.begins_with("LANDING")) else "#7fc8ff")
			lines.append("  [color=%s]• E-6 East Helipad UH-60A [%s][/color]" % [h_col, h_lbl])
		else:
			lines.append("  [color=#6ef2a8]• %s [OPEN][/color]" % ex)

	var total_intel := maxi(1, intel_terminals.size())
	var got_intel := _completed_intel.size()
	var grid_str := "[color=#3ef08a]ONLINE (QRF Alerted)[/color]" if powered else "[color=#f5b942]OFFLINE[/color]"
	lines.append("[color=#9fb2c4]Field Contract:[/color] Intel [b]%d/%d[/b]  |  Grid %s" % [got_intel, total_intel, grid_str])
	if airdrop_director != null and airdrop_director.has_method("get_status_label"):
		var ad_lbl: String = airdrop_director.get_status_label()
		var ad_col := "#3ef08a" if ad_lbl.begins_with("LANDED") else ("#ff9442" if ad_lbl.begins_with("INBOUND") else "#b8c6d4")
		lines.append("[color=#9fb2c4]Supply Drop:[/color] [color=%s]%s[/color]" % [ad_col, ad_lbl])
	if time_director != null and time_director.has_method("get_preset_name"):
		lines.append("[color=#8ea2b6][T] Time: %s[/color]" % time_director.get_preset_name())
	_body_label.text = "\n".join(lines)
