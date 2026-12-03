extends SceneTree
## Headless test of the local Betaflight App server: a stand-in for app.betaflight.com
## (a tiny server in this test) is fetched through BetaflightAppProxy, the copy is kept,
## and the copy is served once the stand-in is gone (offline).
##
##   godot --headless --path game -s res://tests/app_proxy_test.gd
## Exits 0 on PASS, 1 on FAIL.

const UPSTREAM_PORT := 5791
const PAGE := "<html>betaflight app stand-in</html>"
const ASSET := "console.log('asset')"

var upstream := TCPServer.new()
var upstream_peers: Array[StreamPeerTCP] = []
var upstream_hits := 0
var proxy: BetaflightAppProxy
var client: Thread
var result := []
var stage := 0


func _initialize() -> void:
	OS.set_environment("FPV_APP_UPSTREAM", "http://127.0.0.1:%d" % UPSTREAM_PORT)
	if upstream.listen(UPSTREAM_PORT, "127.0.0.1") != OK:
		_finish("cannot listen for the stand-in")
		return
	proxy = BetaflightAppProxy.new()
	proxy.port = 5792
	for f in ["/", "/assets/index-abc.js"]:
		DirAccess.remove_absolute(proxy._cache_file("/index.html" if f == "/" else f) + ".bin")
	if not proxy.start():
		_finish("proxy did not start")
		return
	_fetch_all()


func _fetch_all() -> void:
	result.clear()
	client = Thread.new()
	client.start(func():
		for path in ["/?connect=ws%3A%2F%2F127.0.0.1%3A5770", "/assets/index-abc.js", "/missing.js"]:
			result.append(_http_get(path)))


## A request to the proxy, like the web view's: [code, content type, body].
func _http_get(path: String) -> Array:
	var http := HTTPClient.new()
	http.connect_to_host("127.0.0.1", 5792)
	while http.get_status() in [HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING]:
		http.poll()
		OS.delay_msec(2)
	http.request(HTTPClient.METHOD_GET, path, [])
	while http.get_status() == HTTPClient.STATUS_REQUESTING:
		http.poll()
		OS.delay_msec(2)
	var body := PackedByteArray()
	while http.get_status() == HTTPClient.STATUS_BODY:
		http.poll()
		body.append_array(http.read_response_body_chunk())
	var h := http.get_response_headers_as_dictionary()
	return [http.get_response_code(), str(h.get("Content-Type", "")), body.get_string_from_utf8()]


func _process(_d: float) -> bool:
	_serve_upstream()
	if Time.get_ticks_msec() > 60000:
		return _finish("timed out at stage %d" % stage)
	if client == null or client.is_alive():
		return false
	client.wait_to_finish()
	client = null
	if stage == 0:
		if result[0] != [200, "text/html", PAGE]:
			return _finish("page through the proxy: %s" % [result[0]])
		if result[1] != [200, "text/javascript", ASSET]:
			return _finish("asset through the proxy: %s" % [result[1]])
		if result[2][0] != 404:
			return _finish("missing file should be 404: %s" % [result[2]])
		# Offline: the stand-in goes away; the copies must be served.
		upstream.stop()
		stage = 1
		_fetch_all()
		return false
	if result[0] != [200, "text/html", PAGE] or result[1] != [200, "text/javascript", ASSET]:
		return _finish("offline copies: %s" % [result])
	if result[2][0] != 502:
		return _finish("missing file offline should be 502: %s" % [result[2]])
	return _finish("")


## The stand-in for app.betaflight.com.
func _serve_upstream() -> void:
	if not upstream.is_listening():
		return
	while upstream.is_connection_available():
		upstream_peers.append(upstream.take_connection())
	for p: StreamPeerTCP in upstream_peers.duplicate():
		p.poll()
		var n: int = p.get_available_bytes()
		if n <= 0:
			continue
		var req: String = p.get_utf8_string(n)
		var path := req.get_slice(" ", 1).get_slice("?", 0)
		var code := 200
		var type := "text/html"
		var body := PAGE
		if path == "/assets/index-abc.js":
			type = "text/javascript"
			body = ASSET
		elif path != "/":
			code = 404
			type = "text/plain"
			body = "no"
		upstream_hits += 1
		var b := body.to_utf8_buffer()
		p.put_data(("HTTP/1.1 %d X\r\nContent-Type: %s\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % [code, type, b.size()]).to_utf8_buffer())
		p.put_data(b)
		p.disconnect_from_host()
		upstream_peers.erase(p)


func _finish(err: String) -> bool:
	if proxy != null:
		proxy.stop()
	if err == "":
		print("app_proxy_test PASS")
		quit(0)
	else:
		printerr("app_proxy_test FAIL: ", err)
		quit(1)
	return true
