@tool
class_name AiCopilotSSEStream
extends RefCounted

# Incremental Server-Sent-Events parser.
#
# Feed it raw response bytes as they arrive; it returns complete events. Bytes
# are only decoded up to the last newline, so multi-byte UTF-8 characters that
# straddle two network chunks are never corrupted.
#
# Each returned event is {"event": String, "raw": String, "data": Variant}
# where data is the parsed JSON (or null) and raw == "[DONE]" marks the end.

var _buf := PackedByteArray()
var _data := ""
var _event := ""

func feed(bytes: PackedByteArray) -> Array:
	_buf.append_array(bytes)
	var last_nl := _buf.rfind(10)
	if last_nl == -1:
		return []
	var text := _buf.slice(0, last_nl + 1).get_string_from_utf8()
	_buf = _buf.slice(last_nl + 1)
	var lines := text.split("\n")
	lines.resize(lines.size() - 1) # text ends with "\n": drop the empty tail
	var out: Array = []
	for raw_line in lines:
		_line(raw_line.trim_suffix("\r"), out)
	return out

# Flush anything left when the connection closes.
func finish() -> Array:
	var out: Array = []
	if _buf.size() > 0:
		var tail := _buf.get_string_from_utf8()
		_buf = PackedByteArray()
		for raw_line in tail.split("\n"):
			_line(raw_line.trim_suffix("\r"), out)
	if _data != "":
		_dispatch(out, true)
	return out

func _line(line: String, out: Array) -> void:
	if line == "":
		if _data != "":
			_dispatch(out, true)
		_event = ""
		return
	if line.begins_with(":"):
		return # comment / keep-alive
	if line.begins_with("event:"):
		_event = line.substr(6).strip_edges()
		return
	if line.begins_with("data:"):
		var v := line.substr(5)
		if v.begins_with(" "):
			v = v.substr(1)
		_data = v if _data == "" else _data + "\n" + v
		# Most providers put one complete JSON object per data line; dispatch
		# eagerly so a server that omits the blank separator still works.
		_dispatch(out, false)
		return
	# Some servers (and proxies) send bare JSON lines without the "data:" prefix.
	var stripped := line.strip_edges()
	if stripped.begins_with("{"):
		_data = stripped
		_dispatch(out, false)

func _dispatch(out: Array, force: bool) -> void:
	if _data == "[DONE]":
		out.append({"event": _event, "raw": "[DONE]", "data": null})
		_data = ""
		return
	var parsed = AiCopilotLLMTypes.parse_json(_data)
	if parsed == null and not force:
		return # incomplete multi-line data; wait for more
	out.append({"event": _event, "raw": _data, "data": parsed})
	_data = ""
