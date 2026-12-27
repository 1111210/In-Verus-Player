extends RefCounted

## 测试谱面启动协议：解析编辑器传入的测试清单并生成握手文本。
## 这里只校验启动信封，不读取谱面、音频或播放器设置，也不依赖场景与界面。

const PROTOCOL_VERSION := 1
const TEST_FLAG := "--chart-test"
const READY_LINE := "INFALSUS_CHART_TEST_READY 1"
const ERROR_PREFIX := "INFALSUS_CHART_TEST_ERROR"
const SETTINGS := preload("res://Scripts/settings_store.gd")


## 解析用户参数。没有测试开关时返回未请求；只要出现测试开关，就返回完整校验结果。
## 成功结果为 requested=true、ok=true、config；失败携带稳定错误码与单行原因。
static func parse_launch_args(args: PackedStringArray) -> Dictionary:
	var requested := false
	var manifest_path := ""
	for arg in args:
		if arg == TEST_FLAG or arg.begins_with(TEST_FLAG + "="):
			if requested:
				return _failure("INVALID_LAUNCH_ARGUMENTS",
					"测试启动参数只能提供一次")
			requested = true
			if arg == TEST_FLAG:
				return _failure("INVALID_LAUNCH_ARGUMENTS",
					"测试启动参数缺少会话清单路径")
			manifest_path = arg.substr(TEST_FLAG.length() + 1)
			if manifest_path.is_empty():
				return _failure("INVALID_LAUNCH_ARGUMENTS",
					"测试启动参数缺少会话清单路径")
	if not requested:
		return {"requested": false, "ok": true}
	if not _is_native_absolute_path(manifest_path):
		return _failure("INVALID_LAUNCH_ARGUMENTS",
			"会话清单路径必须是本机绝对路径")
	return load_manifest(manifest_path)


## 读取并校验指定协议版本的会话清单；所有失败都发生在加载谱面之前。
static func load_manifest(manifest_path: String) -> Dictionary:
	var file := FileAccess.open(manifest_path, FileAccess.READ)
	if file == null:
		return _failure("MANIFEST_UNREADABLE",
			"无法读取测试清单：%s" % error_string(FileAccess.get_open_error()))
	var text := file.get_as_text()
	file.close()
	var parser := JSON.new()
	if parser.parse(text) != OK:
		return _failure("INVALID_MANIFEST",
			"测试清单不是合法 JSON（第 %d 行：%s）" % [
				parser.get_error_line(), parser.get_error_message()])
	var raw: Variant = parser.data
	if typeof(raw) != TYPE_DICTIONARY:
		return _failure("INVALID_MANIFEST", "测试清单根节点必须是对象")
	return _validate_manifest(raw, manifest_path)


## 把错误格式化为协议错误行；原因压成单行，避免破坏按行读取的握手。
static func format_error_line(error_code: String, detail: String) -> String:
	var reason := detail.replace("\r", " ").replace("\n", " ").strip_edges()
	return "%s %d %s %s" % [ERROR_PREFIX, PROTOCOL_VERSION, error_code, reason]


static func _validate_manifest(raw: Dictionary, manifest_path: String) -> Dictionary:
	if not raw.has("protocol"):
		return _failure("INVALID_MANIFEST", "测试清单缺少 protocol")
	var protocol_value: Variant = raw["protocol"]
	if not _is_finite_number(protocol_value):
		return _failure("INVALID_MANIFEST", "测试清单的 protocol 必须是数值")
	var protocol_number := float(protocol_value)
	if floorf(protocol_number) != protocol_number:
		return _failure("INVALID_MANIFEST", "测试清单的 protocol 必须是整数")
	if protocol_number != float(PROTOCOL_VERSION):
		return _failure("UNSUPPORTED_PROTOCOL",
			"不支持的测试协议版本（当前支持 %d）" % PROTOCOL_VERSION)
	var chart_value: Variant = raw.get("chart")
	if typeof(chart_value) != TYPE_STRING:
		return _failure("INVALID_MANIFEST", "测试清单的 chart 必须是字符串")
	var chart_path: String = str(chart_value)
	if chart_path.is_empty() or not _is_native_absolute_path(chart_path):
		return _failure("INVALID_MANIFEST", "测试清单的 chart 必须是本机绝对路径")
	if not _is_finite_number(raw.get("start_sec")):
		return _failure("INVALID_MANIFEST", "测试清单的 start_sec 必须是有限数值")
	var start_sec := float(raw["start_sec"])
	if start_sec < 0.0:
		return _failure("INVALID_MANIFEST", "测试清单的 start_sec 不能为负数")
	if not _is_finite_number(raw.get("rate")):
		return _failure("INVALID_MANIFEST", "测试清单的 rate 必须是有限数值")
	var rate := float(raw["rate"])
	if rate < SETTINGS.PRACTICE_RATE_MIN or rate > SETTINGS.PRACTICE_RATE_MAX:
		return _failure("INVALID_MANIFEST",
			"测试清单的 rate 必须在 %.1f 到 %.1f 之间" % [
				SETTINGS.PRACTICE_RATE_MIN, SETTINGS.PRACTICE_RATE_MAX])
	return {
		"requested": true,
		"ok": true,
		"config": {
			"manifest_path": manifest_path,
			"chart_path": chart_path,
			"start_sec": start_sec,
			"rate": rate,
		},
	}


static func _is_finite_number(value: Variant) -> bool:
	if typeof(value) != TYPE_INT and typeof(value) != TYPE_FLOAT:
		return false
	return is_finite(float(value))


static func _is_native_absolute_path(path: String) -> bool:
	if not path.is_absolute_path():
		return false
	return not path.begins_with("res://") and not path.begins_with("user://")


static func _failure(error_code: String, detail: String) -> Dictionary:
	return {
		"requested": true,
		"ok": false,
		"error_code": error_code,
		"message": detail,
	}
