class_name BetaflightAppPanel
extends Control
## The Betaflight App inside the sim (F2): a bar with a close button over a native web
## view showing the Betaflight App, which connects to the simulated flight controller by
## itself (?connect=ws://127.0.0.1:5770, through the sim's WebSocket bridge).
##
## Browsers don't let a public https page (app.betaflight.com) open a plain ws:// connection
## to this computer, so the App is served from http://127.0.0.1:5771 by BetaflightAppProxy,
## which passes app.betaflight.com's files through (and keeps a copy for offline use).
##
## The web view comes from the Godot WRY add-on (game/addons/godot_wry, class WebView).
## Without it the App opens in the system browser, from the same local address.

signal closed

const APP_URL := "http://127.0.0.1:%d/" % BetaflightAppProxy.PORT
const CONNECT := "ws://127.0.0.1:5770"
const BAR_HEIGHT := 40

## Put into the App's page: F2 closes the App, as it does when the game has the keyboard.
const KEY_SCRIPT := "if (!window.__fpvKeys) { window.__fpvKeys = true; window.addEventListener('keydown', function (e) { if (e.key === 'F2') { e.preventDefault(); e.stopPropagation(); window.ipc.postMessage('close'); } }, true); }"

var web: Control  # WRY's WebView, when the add-on is installed
var proxy := BetaflightAppProxy.new()
var _bar: PanelContainer
var _info: Label


static func url() -> String:
	return APP_URL + "?connect=" + CONNECT.uri_encode()


static func embedded_available() -> bool:
	return ClassDB.class_exists("WebView")


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	proxy.start()  # also for a browser opened by hand while the game runs
	_bar = PanelContainer.new()
	_bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_bar.custom_minimum_size.y = BAR_HEIGHT
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.07, 0.08, 0.1)
	bg.set_content_margin_all(6)
	_bar.add_theme_stylebox_override("panel", bg)
	add_child(_bar)
	var row := HBoxContainer.new()
	_bar.add_child(row)
	_info = Label.new()
	_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_info.text = "Betaflight App - connected to the simulated flight controller. Your radio shows in the Receiver and Modes tabs; Betaflight does not arm while this is open."
	row.add_child(_info)
	for b in [["Reconnect", reconnect], ["Close (F2)", close]]:
		var btn := Button.new()
		btn.text = b[0]
		btn.focus_mode = Control.FOCUS_NONE
		btn.pressed.connect(b[1])
		row.add_child(btn)


func _exit_tree() -> void:
	proxy.stop()


## Shows the App. Returns false when it went to the system browser instead.
func open() -> bool:
	proxy.start()
	if not embedded_available():
		OS.shell_open(url())
		return false
	visible = true
	if web == null:
		web = ClassDB.instantiate("WebView")
		web.set("full_window_size", false)
		web.set("url", url())
		web.set("data_directory", OS.get_user_data_dir().path_join("webview"))
		web.set("devtools", false)
		web.set("background_color", Color(0.1, 0.1, 0.1))
		web.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		web.offset_top = BAR_HEIGHT
		add_child(web)
		# The web view takes the keyboard while it has focus, so the game never sees F2.
		# A small script in the page sends F2 back to the game instead.
		if web.has_signal("ipc_message"):
			web.connect("ipc_message", _on_page_message)
		if web.has_signal("page_load_finished"):
			web.connect("page_load_finished", func(_u: String) -> void: web.call("eval", KEY_SCRIPT))
	else:
		web.call("focus")  # hiding the panel hid the web view with it (visibility_changed)
	return true


## Loads the App again with its connect link (after Betaflight rebooted, for example).
func reconnect() -> void:
	if web != null:
		web.call("load_url", url())


func _on_page_message(message: String) -> void:
	if message == "close" and visible:
		close.call_deferred()  # may come in while the web view handles the key


func close() -> void:
	if web != null:
		web.call("focus_parent")  # keys back to the game
	visible = false
	closed.emit()
