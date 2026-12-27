extends RefCounted

## 用户设置的读写与校验。
## 设置文件放在 user:// 下，按语义键保存到 settings 分区；记录音频延迟、
## 基本流速、鼠标灵敏度与上次选择的谱面路径。倍速练习和自动播放只在本次运行中生效，
## 不读取也不写入设置文件；这里不接触控件、谱面解析与游戏时钟。
## 读取失败时返回默认值，写入失败通过 last_error 说明原因。

const DEFAULT_PATH := "user://settings.cfg"
const SECTION := "settings"
const DEFAULT_CHART_DELAY_MS := 0.0
const CHART_DELAY_MIN_MS := -5000.0
const CHART_DELAY_MAX_MS := 5000.0
const DEFAULT_SPEED_MULTIPLIER := 1.0
const SPEED_MIN := 0.1
const SPEED_MAX := 8.0
const DEFAULT_PRACTICE_RATE := 1.0
const PRACTICE_RATE_MIN := 0.1
const PRACTICE_RATE_MAX := 3.0
const DEFAULT_MOUSE_SENSITIVITY := 1.0
const DEFAULT_LAST_CHART_PATH := ""

const KEYS := [
	"chart_delay_ms",
	"speed_multiplier",
	"mouse_sensitivity",
	"last_chart_path",
]

var path: String
var last_error: String = ""


func _init(storage_path: String = DEFAULT_PATH) -> void:
	path = storage_path


## 全部设置项的默认值。
static func default_values() -> Dictionary:
	return {
		"chart_delay_ms": DEFAULT_CHART_DELAY_MS,
		"speed_multiplier": DEFAULT_SPEED_MULTIPLIER,
		"mouse_sensitivity": DEFAULT_MOUSE_SENSITIVITY,
		"last_chart_path": DEFAULT_LAST_CHART_PATH,
	}


## 把任意来源的设置整理成完整字典：有限数值按合法范围截断，非法类型与
## 非有限值回退默认值；鼠标灵敏度必须为有限正数，上次谱面路径只接受字符串，
## 文件是否存在与能否解析不在这里判断。未记录字段不会出现在结果中。
static func normalize(values: Dictionary) -> Dictionary:
	var result := default_values()
	result["chart_delay_ms"] = _bounded_number(
		values.get("chart_delay_ms"), DEFAULT_CHART_DELAY_MS,
		CHART_DELAY_MIN_MS, CHART_DELAY_MAX_MS)
	result["speed_multiplier"] = _bounded_number(
		values.get("speed_multiplier"), DEFAULT_SPEED_MULTIPLIER,
		SPEED_MIN, SPEED_MAX)
	result["mouse_sensitivity"] = _positive_number(
		values.get("mouse_sensitivity"), DEFAULT_MOUSE_SENSITIVITY)
	var chart_path_value: Variant = values.get("last_chart_path")
	if typeof(chart_path_value) == TYPE_STRING:
		result["last_chart_path"] = chart_path_value
	return result


## 读取设置；文件不存在时直接返回默认值且不报错。损坏或缺失的单项分别回退，
## 旧版本遗留的倍速练习与自动播放字段直接忽略。这里不改写原文件，
## 玩家修改设置后才用完整字典覆盖保存。
func load_values() -> Dictionary:
	last_error = ""
	if not FileAccess.file_exists(path):
		return default_values()
	var config := ConfigFile.new()
	var err := config.load(path)
	if err != OK:
		last_error = "读取设置失败，已使用默认值（%s）。" % error_string(err)
		return default_values()
	var raw := {}
	var has_invalid_value := false
	for key in KEYS:
		if not config.has_section_key(SECTION, key):
			continue
		var value: Variant = config.get_value(SECTION, key)
		if _is_valid_value(key, value):
			raw[key] = value
		else:
			has_invalid_value = true
	if has_invalid_value:
		last_error = "设置文件中有无效项，相应项已使用默认值。"
	return normalize(raw)


## 把设置归一化后写入设置文件。成功时返回 true；失败时保留 last_error。
func save_values(values: Dictionary) -> bool:
	last_error = ""
	var normalized := normalize(values)
	var config := ConfigFile.new()
	for key in KEYS:
		config.set_value(SECTION, key, normalized[key])
	var err := config.save(path)
	if err != OK:
		last_error = "保存设置失败（%s）。" % error_string(err)
		return false
	return true


static func _is_number(value: Variant) -> bool:
	return typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT


static func _is_valid_value(key: String, value: Variant) -> bool:
	if key == "last_chart_path":
		return typeof(value) == TYPE_STRING
	if not _is_number(value) or not is_finite(float(value)):
		return false
	if key == "mouse_sensitivity":
		return float(value) > 0.0
	return true


static func _bounded_number(value: Variant, fallback: float,
		min_value: float, max_value: float) -> float:
	if not _is_number(value):
		return fallback
	var number := float(value)
	if not is_finite(number):
		return fallback
	return clampf(number, min_value, max_value)


static func _positive_number(value: Variant, fallback: float) -> float:
	if not _is_number(value):
		return fallback
	var number := float(value)
	if not is_finite(number) or number <= 0.0:
		return fallback
	return number
