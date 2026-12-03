class_name BetaflightAppProxy
extends RefCounted
## Serves the Betaflight App to the in-game web view from http://127.0.0.1:5771.
##
## The App lives at https://app.betaflight.com. The web view on macOS is Safari's engine,
## which blocks a secure (https) page from opening a plain ws:// connection, even to this
## computer, so the App could not reach the sim's bridge (ws://127.0.0.1:5770). Served from
## http://127.0.0.1 instead, the page may open it. This little server fetches each file from
## app.betaflight.com and passes it on unchanged, keeping a copy (user://betaflight-app) so
## the App also opens without internet once it has been loaded.
##
## FPV_APP_UPSTREAM=http://host:port points it at another server (tests).

const PORT := 5771
const CACHE_DIR := "user://betaflight-app"
const TIMEOUT_MS := 15000

var port := PORT
var _host := "app.betaflight.com"
var _port := 443
var _tls := true
var _server: TCPServer
var _accept: Thread
var _workers: Array[Thread] = []
var _mutex := Mutex.new()
var _stop := false


func _init() -> void:
	var up := OS.get_environment("FPV_APP_UPSTREAM")
	if up != "":
		_tls = up.begins_with("https://")
		var hp := up.trim_prefix("https://").trim_prefix("http://").trim_suffix("/")
		_host = hp.get_slice(":", 0)
		_port = int(hp.get_slice(":", 1)) if hp.contains(":") else (443 if _tls else 80)


func running() -> bool:
	return _server != null


## Starts listening on 127.0.0.1. Returns false when the port is taken.
func start() -> bool:
	if _server != null:
		return true
	var s := TCPServer.new()
	if s.listen(port, "127.0.0.1") != OK:
		push_warning("Betaflight App server: port %d is taken" % port)
		return false
	_server = s
	_stop = false
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)
	_accept = Thread.new()
	_accept.start(_accept_loop)
	return true


func stop() -> void:
	if _server == null:
		return
	_stop = true
	_accept.wait_to_finish()
	_mutex.lock()
	var left := _workers.duplicate()
	_workers.clear()
	_mutex.unlock()
	for t in left:
		t.wait_to_finish()
	_server.stop()
	_server = null


func _accept_loop() -> void:
	while not _stop:
		if _server.is_connection_available():
			var peer := _server.take_connection()
			var t := Thread.new()
			_mutex.lock()
			_workers.append(t)
			_mutex.unlock()
			t.start(_serve.bind(peer))
		else:
			OS.delay_msec(5)
		# Join the finished workers.
		_mutex.lock()
		for t in _workers.duplicate():
			if not t.is_alive():
				t.wait_to_finish()
				_workers.erase(t)
		_mutex.unlock()


# ---------------------------------------------------------------- one request

func _serve(peer: StreamPeerTCP) -> void:
	var req := _read_request(peer)
	if req.is_empty():
		peer.disconnect_from_host()
		return
	var method: String = req.method
	if not method in ["GET", "HEAD"]:
		_respond(peer, 405, "text/plain", "only GET".to_utf8_buffer(), false)
		return
	var res := get_file(req.path)
	_respond(peer, res.code, res.type, res.body, method == "HEAD")


## {method, path} of an HTTP request, or {} when none came.
func _read_request(peer: StreamPeerTCP) -> Dictionary:
	var data := PackedByteArray()
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 5000 and not _stop:
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			return {}
		var n := peer.get_available_bytes()
		if n > 0:
			var got: Array = peer.get_partial_data(n)
			data.append_array(got[1])
			var text := data.get_string_from_utf8()
			if text.contains("\r\n\r\n"):
				var first := text.get_slice("\r\n", 0).split(" ")
				if first.size() < 2:
					return {}
				return {"method": first[0], "path": first[1]}
			if data.size() > 65536:
				return {}
		else:
			OS.delay_msec(2)
	return {}


func _respond(peer: StreamPeerTCP, code: int, type: String, body: PackedByteArray, head_only: bool) -> void:
	var reason: String = {200: "OK", 404: "Not Found", 405: "Method Not Allowed", 502: "Bad Gateway"}.get(code, "Status")
	var head := "HTTP/1.1 %d %s\r\nContent-Type: %s\r\nContent-Length: %d\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n" % [
		code, reason, type, body.size()]
	peer.put_data(head.to_utf8_buffer())
	if not head_only and body.size() > 0:
		peer.put_data(body)
	peer.disconnect_from_host()


## One file of the App: {code, type, body}. The page itself and the service worker files
## come from the internet first (they change with each App release); the rest, whose names
## change with each release, from the copy first.
func get_file(path: String) -> Dictionary:
	var key := path.get_slice("?", 0).get_slice("#", 0)
	if key == "" or key.ends_with("/"):
		key += "index.html"
	var fresh_first := key.ends_with(".html") or key.ends_with(".json") or key.ends_with(".webmanifest") \
		or key.get_file().begins_with("sw") or key.get_file().begins_with("workbox") or key.get_file().begins_with("registerSW")
	var cached := _cache_read(key)
	if not fresh_first and not cached.is_empty():
		return cached
	var res := _fetch(path)
	if res.code == 200:
		_cache_write(key, res)
		return res
	if not cached.is_empty():
		return cached  # offline, or the site has a hiccup
	return res


func _fetch(path: String) -> Dictionary:
	var fail := {"code": 502, "type": "text/plain", "body": ("Could not load the Betaflight App from %s" % _host).to_utf8_buffer()}
	for redirect in 4:
		var http := HTTPClient.new()
		var err := http.connect_to_host(_host, _port, TLSOptions.client() if _tls else null)
		if err != OK:
			return fail
		var t0 := Time.get_ticks_msec()
		while http.get_status() in [HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING]:
			http.poll()
			if Time.get_ticks_msec() - t0 > TIMEOUT_MS or _stop:
				return fail
			OS.delay_msec(5)
		if http.get_status() != HTTPClient.STATUS_CONNECTED:
			return fail
		if http.request(HTTPClient.METHOD_GET, path, ["User-Agent: fpv-sim", "Accept: */*"]) != OK:
			return fail
		while http.get_status() == HTTPClient.STATUS_REQUESTING:
			http.poll()
			if Time.get_ticks_msec() - t0 > TIMEOUT_MS or _stop:
				return fail
			OS.delay_msec(2)
		if not http.has_response():
			return fail
		var code := http.get_response_code()
		var headers := {}
		var raw := http.get_response_headers_as_dictionary()
		for k in raw:
			headers[str(k).to_lower()] = str(raw[k])
		var body := PackedByteArray()
		while http.get_status() == HTTPClient.STATUS_BODY:
			http.poll()
			var chunk := http.read_response_body_chunk()
			if chunk.size() == 0:
				OS.delay_msec(1)
			else:
				body.append_array(chunk)
			if Time.get_ticks_msec() - t0 > TIMEOUT_MS or _stop:
				return fail
		http.close()
		if code in [301, 302, 303, 307, 308] and headers.has("location"):
			var loc: String = headers["location"]
			var prefix := ("https://" if _tls else "http://") + _host
			if loc.begins_with(prefix):
				loc = loc.substr(prefix.length())
				loc = loc.substr(loc.find("/")) if not loc.begins_with("/") else loc
			if loc.begins_with("/"):
				path = loc
				continue
			return fail
		return {"code": code, "type": headers.get("content-type", "application/octet-stream"), "body": body}
	return fail


func _cache_file(key: String) -> String:
	return CACHE_DIR.path_join(key.md5_text())


func _cache_read(key: String) -> Dictionary:
	var f := _cache_file(key)
	if not FileAccess.file_exists(f + ".bin"):
		return {}
	return {"code": 200, "type": FileAccess.get_file_as_string(f + ".type"),
		"body": FileAccess.get_file_as_bytes(f + ".bin")}


func _cache_write(key: String, res: Dictionary) -> void:
	var f := _cache_file(key)
	var b := FileAccess.open(f + ".bin.part", FileAccess.WRITE)
	if b == null:
		return
	b.store_buffer(res.body)
	b.close()
	var t := FileAccess.open(f + ".type", FileAccess.WRITE)
	if t != null:
		t.store_string(res.type)
		t.close()
	DirAccess.rename_absolute(f + ".bin.part", f + ".bin")
