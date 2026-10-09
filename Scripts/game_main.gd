# game.gd
extends Node3D

@onready var music_player = $MusicPlayer
@onready var score_display = $ScoreDisplay
@onready var sky_cursor = $SkyCursor
@onready var ui: GameUI = $UI

# 游戏内的当前时间（秒）
var song_position_sec: float = 0.0
# 歌曲是否正在播放
var is_playing: bool = false
# 分数
var scores = 0
# 计分用的"半倍权重"整数累加：Exact+/Exact = 2、Near = 1、Break = 0（单位 = 半个 1 倍分）。
# 分数只在需要时由 score_value() 用一次除法算出，逐次累加的浮点误差（大数吃小数）
# 因此完全不存在 —— 任意物量下的结果都与手算逐位一致。
const SCORE_UNITS := {"Exact+": 2, "Exact": 2, "Near": 1, "Break": 0}
var score_units: int = 0
# 一个判定点的"一倍得分" = TOTAL_SCORE / 本谱面总判定数量（每局开始前算好）
var base_score: float = 0.0
var judge_point_count: int = 0
# 判定窗口
const JUDGE_WINDOW_EXACT_PLUS = 0.025
const JUDGE_WINDOW_EXACT = 0.050
const JUDGE_WINDOW_NEAR = 0.125
const JUDGE_WINDOW_BREAK = 0.300 # 用于处理过早按键
# 地面轨道对应的x轴坐标
const TRACKS_X = [-2.85, -1.6, -0.525, 0.525, 1.6, 2.85]
# 地面轨道对应的y轴坐标
const TRACKS_Y = [0.4, 0.025, 0.025, 0.025, 0.025, 0.4]
# 地面轨道对应的z轴旋转
const TRACKS_ROTATION = [-30, 0, 0, 0, 0, 30]
# 地面轨道对应的x轴缩放
const TRACKS_SCALE = [1.5, 1, 1, 1, 1, 1.5]
# Note下落的距离（z轴）
const NOTE_SPAWN_Z = -50.0
# Note流速，单位：游戏单位/秒
const NOTE_SPEED = 40.0
# 轨道远端（NOTE_SPAWN_Z）对应的滚动毫秒 —— 与编辑器演示视图的 ViewSettings.scroll_ms 同义。
# 取 NOTE_SPAWN_Z / NOTE_SPEED = 1.25 秒，保证接入变速计算后默认手感与原来一致。
const DEFAULT_SCROLL_SPAN_MS = 1250.0
# 预加载JudgementDisplay场景
const JUDGEMENT_DISPLAY_SCENE = preload("res://Scenes/judgement_display.tscn")
# 预加载Note场景
const NOTE_SCENE = preload("res://Scenes/note.tscn")
# 预加载 ArcNote 场景
const ARC_NOTE_SCENE = preload("res://Scenes/arc_note.tscn")
# 预加载 SlideNote 场景
const SLIDE_NOTE_SCENE = preload("res://Scenes/slide_note.tscn")
# 预加载 HoldNote 场景（地面长按）
const HOLD_NOTE_SCENE = preload("res://Scenes/hold_note.tscn")
# 预加载 ForbiddenNote 场景（禁区）
const FORBIDDEN_NOTE_SCENE = preload("res://Scenes/forbidden_note.tscn")
# 长按判定区间长度（拍）：每半拍一个判定区间
const HOLD_INTERVAL_BEATS = 0.5
# 进入游戏后先跑这么久的预备时间（谱面首个物件之前）
const LEAD_IN_SECONDS = 3.0
# 编辑器里自带的两个示例谱面
const BUILTIN_CHARTS := [
	"res://Charts/demo/demo.json",
	"res://Charts/test/chart.json",
]
# 鼠标可达范围（世界 x）：SkyCursor 的移动范围与谱面横坐标换算都以它为准
# 编辑器谱面里的 0..1 合法区就映射到这个区间。
const SKY_MIN_X := -3.5
const SKY_MAX_X := 3.5
# 空域 / 禁区 / 滑键所在的平面高度（与 spawn_slide / spawn_arc 里的 0.675 一致）
const SKY_PLANE_Y := 0.675
# 地面分片自身的厚度余量：轨道平面高度 + 它 = 物件的最高几何面。
# 可见性与近端裁剪都按"最高几何面"算，宁可多画一点，也不裁掉画面里的像素。
const NOTE_PLANE_PAD := 0.03
# 近端裁剪的安全余量（世界 z）：z 越大越靠近镜头，所以这里**加**一个正数
# = 阈值再往镜头方向让一点 = 少裁一点、更安全（边界估计有误差也不会裁到画面里）。
const NEAR_CLIP_SAFETY := 0.02
# 远处物件的隔帧计算：判定必须每帧跑，但"位置 + 可见性"可以隔几帧算一次。
# 大谱面里绝大多数物件都远在轨道之外，这一项能省掉一大半每帧遍历开销；
# 已经可见的物件仍然每帧都算（不闪、不迟）。
const VIEW_UPDATE_STRIDE := 3
# 一倍得分基准：满分 1e8 按**本谱面的总判定数量**均分
const TOTAL_SCORE := 100000000.0

# ---------------------------------------------------------------- 绘制顺序
## 物件图层：与编辑器 In Verus 的 model/notes.py::layer_rank 一一对应，
## 自下而上 = 多轨长按 < 单轨长按 < 多轨单键 < 单轨单键 < 空域 < 禁区 < 滑键。
## （编辑器里空域与禁区同层，这里按需求把禁区放在空域**之上**，滑键仍是最上层。）
const LAYER_MULTI_HOLD := 0
const LAYER_SINGLE_HOLD := 1
const LAYER_MULTI_TAP := 2
const LAYER_SINGLE_TAP := 3
const LAYER_REGION := 4
const LAYER_FORBIDDEN := 5
const LAYER_SLIDE := 6
## 每个图层占用的优先级区间宽度（要大于"同层内跨轨道数"的取值数）
const LAYER_PRIORITY_STRIDE := 8
## 同层内的排序与编辑器一致：多轨物件**跨的轨道越多越先画**（越靠下层），
## 这样窄物件不会被宽物件压住。
const LANE_SPAN_MAX := 6


## 图元材质的 transparent render_priority：数值越大越靠上层。
## lane_span = 物件跨的轨道数（1~6；空域/禁区/滑键这类不占轨道的填 0）。
func layer_priority(layer: int, lane_span: int = 0) -> int:
	var span_term := LANE_SPAN_MAX
	if lane_span > 0:
		span_term = LANE_SPAN_MAX - clampi(lane_span, 1, LANE_SPAN_MAX)
	return layer * LAYER_PRIORITY_STRIDE + span_term

# --- 运行状态 ---
enum Mode { MENU, PLAYING, RESULT }
var mode: int = Mode.MENU
# 音频延迟（毫秒）：系统从"执行播放"到"听到声音"的延迟，判定时钟整体提前这么多
var audio_delay_ms: float = 0.0
# 基本流速倍率：1.0 = 默认速度；数值越大，物件从轨道尽头到判定线的时间越短
var speed_multiplier: float = 1.0
# 当前这一局使用的谱面（ChartLoader 的输出；空 = 用内置数组）
var chart_info: Dictionary = {}
var use_builtin_chart: bool = true
var _pending_chart: Dictionary = {}
var _builtin_chart: Dictionary = {}
var _last_note_time: float = 0.0
var chart_note_count: int = 0
# 结算统计
var counts := {"Exact+": 0, "Exact": 0, "Near": 0, "Break": 0}
# 自动播放：忽略输入、不捕捉鼠标，所有物件在判定线 / 判定区间结束处自动 Exact+
var autoplay: bool = false
var _first_note_time: float = 0.0
var _silent_clock: bool = false
# 音频时钟的两帧状态：用来发现"播放位置不动了"（设备/缓冲卡住）
var _audio_clock: float = -1.0
var _audio_stall: float = 0.0


# 临时存放谱面数据
# ============================================================================
# =            Asu no Yozora Shoukaihan - Chart by AI                      =
# ============================================================================

# ----------------------------------------------------------------------------
# [GROUND] chart_data: Tap Notes
# Format 单轨: [时刻, 轨道] / [时刻, 轨道, 速度组]
# Format 多轨: [时刻, 起始轨, 结束轨, 速度组]（含两端，可跨侧轨+中间四轨）
# ----------------------------------------------------------------------------
var chart_data = [
	# 00:01 - 00:11 (Intro) - Following the main beats, simple and sparse.
	[1.229, 0], [1.878, 4], [2.527, 5], [3.175, 2], [3.824, 3], [4.473, 3], [5.121, 5], [5.770, 2], [6.419, 5], [7.067, 5], [7.716, 4], [8.202, 2], [8.527, 1], [9.013, 3], [9.500, 2], [10.310, 4], [10.797, 4], [11.121, 3], [11.446, 1],

	# 00:11 - 00:27 (Verse 1) - Rhythm becomes more consistent.
	[11.770, 1], [12.256, 3], [12.581, 4], [12.905, 4], [13.391, 5], [13.716, 5], [14.202, 5], [14.689, 4], [15.013, 4], [15.500, 3], [16.148, 0], [16.473, 0], [16.797, 0], [17.283, 3], [17.608, 4], [18.094, 5], [18.419, 5], [19.067, 5], [19.716, 5], [20.364, 4], [20.851, 2], [21.337, 2], [21.662, 3], [21.824, 3],

	# 00:27 - 00:35 (Pre-Chorus) - Building tension, faster taps.
	[27.337, 0], [27.986, 2], [28.635, 3], [28.959, 4], [29.283, 5], [29.932, 5], [30.256, 5], [31.229, 5], [31.554, 4], [32.527, 5], [33.175, 5], [33.824, 5], [34.148, 4], [34.473, 3],

	# 00:35 - 00:53 (Chorus 1) - Strong beats to anchor the player during complex sky patterns.
	[35.121, 1], [35.770, 3], [36.256, 5], [36.743, 5], [37.067, 5], [37.716, 5], [38.202, 4], [38.851, 2], [39.337, 3], [39.662, 4], [40.148, 5], [40.635, 5], [40.959, 5], [41.446, 5], [41.932, 4], [42.256, 3], [42.581, 2], [42.905, 0], [43.391, 4], [43.716, 5], [44.040, 5], [44.527, 4], [44.851, 3], [45.337, 4], [46.148, 5], [46.635, 5], [47.121, 4], [47.446, 3], [47.932, 2], [48.094, 2], [48.581, 4], [49.229, 5], [49.716, 5], [50.202, 5], [50.527, 5], [51.013, 4], [51.337, 3], [51.824, 3], [52.310, 0], [52.635, 0], [52.959, 0],

	# 00:53 - 01:23 (Verse 2 & Buildup) - Return to simpler patterns.
	[53.283, 1], [53.770, 4], [54.419, 5], [54.743, 5], [55.229, 5], [56.527, 2], [56.851, 1], [57.175, 2], [57.824, 4], [58.473, 4], [59.770, 4], [60.094, 3], [60.743, 5], [61.716, 5], [62.040, 4], [62.364, 3], [63.013, 2], [63.662, 4], [63.986, 5], [64.310, 5], [64.959, 5], [65.283, 5], [65.608, 4], [66.094, 3], [66.905, 0], [67.229, 1], [67.554, 2], [68.202, 4], [68.851, 5], [69.175, 5], [69.500, 5], [70.148, 4], [70.473, 3], [70.797, 3], [71.283, 1], [72.094, 2], [72.419, 4], [72.743, 5], [73.391, 5], [74.040, 4], [74.364, 3], [74.689, 4], [75.337, 5], [75.986, 4]
]


# ----------------------------------------------------------------------------
# [SKY] arc_chart_data: Arc Notes
# Format: [ StartTime, EndTime, [ [Time, Left, Right, "linear"], ... ] ]
# ----------------------------------------------------------------------------
var arc_chart_data = [
	# 00:11 - 00:27 (Verse 1) - Gentle, wide arc following the vocals.
	[11.5, 27.0, [
		[11.5, -2.0, 2.0, "linear"],
		[14.0, 0.0, 3.5, "linear"],
		[17.0, -3.5, -0.5, "linear"],
		[20.0, 1.0, 3.0, "linear"],
		[22.0, -3.0, -1.0, "linear"],
		[25.0, -1.0, 1.0, "linear"],
		[27.0, -3.5, 3.5, "linear"]
	]],

	# 00:27 - 00:53 (Chorus 1) - Intense, fast-moving, and sharply changing width.
	[27.3, 53.0, [
		[27.3, -3.5, 3.5, "linear"],
		[28.9, -1.0, 1.0, "linear"],
		[29.9, -3.0, 3.0, "linear"],
		[30.2, -3.0, -1.0, "linear"],
		[31.2, 1.0, 3.0, "linear"],
		[32.5, -3.5, 3.5, "linear"],
		[33.1, -1.5, 1.5, "linear"],
		[34.4, -3.5, -1.5, "linear"],
		[35.1, -3.5, 3.5, "linear"], # Width snap for chorus drop
		[35.11, -1.0, 1.0, "linear"],
		[36.2, 1.5, 3.5, "linear"],
		[37.7, -3.5, -1.5, "linear"],
		[39.3, -1.0, 1.0, "linear"],
		[40.1, -3.5, -2.0, "linear"],
		[40.9, 2.0, 3.5, "linear"],
		[42.5, -2.0, 2.0, "linear"],
		[44.0, -3.5, -2.5, "linear"],
		[44.01, 2.0, 3.4, "linear"],
		[45.3, -3.5, -2.5, "linear"],
		[47.4, 0.0, 2.0, "linear"],
		[49.2, -2.0, 0.0, "linear"],
		[50.5, -3.5, 3.5, "linear"],
		[51.8, -1.0, 1.0, "linear"],
		[53.0, -0.5, 0.5, "linear"]
	]],

	# 00:53 - 01:18 (Verse 2 & Buildup) - Slower movement with some tricky narrow sections.
	[53.2, 76.0, [
		[53.2, -3.0, 3.0, "linear"],
		[55.7, -1.5, 0.0, "linear"],
		[58.4, 0.0, 1.5, "linear"],
		[60.9, -3.5, -1.0, "linear"],
		[63.6, 1.0, 3.5, "linear"],
		[66.0, -1.0, 1.0, "linear"],
		[68.2, -3.5, 0.5, "linear"],
		[68.21, 0.5, 3.5, "linear"], # Width snap
		[70.7, -2.5, 2.5, "linear"],
		[72.7, -0.5, 0.5, "linear"],
		[74.6, -3.5, 3.5, "linear"],
		[76.0, -0.5, 0.5, "linear"] # Contract to center point for ending
	]]
]


# ----------------------------------------------------------------------------
# [SKY] slide_chart_data: Slide Notes
# Format: [Time, X, Width, Direction(-1 Left, 1 Right)]
# ----------------------------------------------------------------------------
var slide_chart_data = [
	# 00:11 - 00:27 (Verse 1) - Slides to introduce the mechanic.
	[11.2, -1.5, 1.5, 1], # Lead-in slide
	[17.4, -2.0, 2.0, 1],
	[17.7, 0.0, 2.0, -1],
	[26.7, -3.0, 2.0, 1], # Lead-out slide
	[26.85, 0.0, 2.0, 1],
	[27.0, 3.0, 2.0, 1],

	# 00:27 - 00:53 (Chorus 1) - High density, crossing slides.
	[29.5, 0.0, 3.0, -1], [29.7, 0.0, 3.0, 1],
	[30.5, -2.0, 1.5, 1],
	[31.5, 2.0, 1.5, -1],
	[33.5, 0.0, 3.0, 1], [33.65, 0.0, 3.0, -1], [33.8, 0.0, 3.0, 1],
	[34.7, -2.5, 1.5, 1],
	[35.4, 0.0, 2.0, -1], [35.6, 0.0, 2.0, 1],
	[38.0, -2.5, 2.0, 1], [38.2, -2.5, 2.0, -1],
	[39.5, 0.0, 1.0, -1], [39.6, 0.0, 1.0, 1],
	[41.1, 2.75, 1.5, -1],
	[48.8, -1.0, 1.5, 1], [49.0, -1.0, 1.5, -1],
	[51.0, 2.0, 3.0, -1], [51.2, -2.0, 3.0, 1],

	# 00:53 - 01:18 (Verse 2 & Buildup) - Rhythmic slides, some requiring quick reactions.
	[54.0, 0.0, 4.0, 1],
	[54.2, 0.0, 4.0, -1],
	[59.0, -0.75, 1.0, 1],
	[59.2, 0.75, 1.0, -1],
	[67.8, -1.5, 5.0, 1], # A wide slide during a position change
	[68.5, 2.0, 3.0, -1],
	[71.0, 0.0, 5.0, -1],
	[71.2, 0.0, 5.0, 1],
	[73.0, 0.0, 1.0, 1], [73.2, 0.0, 1.0, -1], [73.4, 0.0, 1.0, 1], [73.6, 0.0, 1.0, -1], # Final flurry
]

# ----------------------------------------------------------------------------
# [GROUND] hold_chart_data: 地面长按
# Format 单轨: [起始时刻, 轨道, 持续秒数] / [起始时刻, 轨道, 持续秒数, 速度组]
# Format 多轨: [起始时刻, 起始轨, 结束轨, 持续秒数, 速度组]（含两端）
#   * 判定：每半拍一个判定区间，规则见 Scripts/hold_judge.gd；
#   * 多轨长按的判定与单轨相同，只是**范围内任意一条轨道按住即可**，
#     并且允许中途换轨 —— 只有范围内全部松开才算一次松手；
#   * 持续秒数建议取半拍的整数倍（否则最后一个区间只有不足半拍）；
#   * 长按占用这些轨道期间，同轨不要再放单键（判定会互相干扰）。
# ----------------------------------------------------------------------------
var hold_chart_data = [
	# 示例（可按需删改）：
	# [2.527, 2, 1.3, 0],   # 2.527 秒起，第 2 轨按住 1.3 秒
	# [9.500, 0, 2.6, 0],
]

# ----------------------------------------------------------------------------
# [SKY] forbidden_chart_data: 禁区（空域的取反）
# Format 与空域完全一致: [起始时刻, 结束时刻, [[时间, 左边界, 右边界, 插值], ...], 速度组?]
#   * 判定与空域同规则，但"保持" = 鼠标**在区域外**：
#     停在区域内的那些判定区间按延后规则处理，最终记 Break；
#   * 贴图是空域的红色版本（区域外暗红、区域内亮红），重叠时按半透明正常叠加。
# ----------------------------------------------------------------------------
var forbidden_chart_data = [
	# 示例（可按需删改）：
	# [28.0, 34.0, [
	# 	[28.0, -2.0, -0.5, "linear"],
	# 	[31.0, 0.5, 2.0, "linear"],
	# 	[34.0, -1.0, 1.0, "linear"]
	# ], 0],
]

# ----------------------------------------------------------------------------
# [SPEED] speed_groups_chart_data: 速度组列表（与编辑器演示视图同一套语义）
# 每组: {"id": 组号, "name": 名称, "segments": [[生效时刻(秒), 流速倍率], ...]}
#   * 1.0 = 默认速度（位置与时间轴网格对齐）；>1 更快；<1 更慢；0 = 停住；
#     负数 = 反向运动；
#   * 位置按 D(t) = ∫_t^{t_judge} v(u) du 计算，所以**已经在场上的物件也会
#     立刻按新流速重排**，不是只有之后生成的物件才受影响；
#   * 不同组的物件可以**同时**出现在屏幕上，各自按自己的流速运动。
# 物件用判定数据里的可选"组号"字段选择速度组（缺省 = 0 默认组）：
#   单键 [时刻, 轨道, 组号?]，空域 [起, 止, 关键点, 组号?]，滑键 [时刻, x, 宽, 方向, 组号?]
# ----------------------------------------------------------------------------
var speed_groups_chart_data = [
	{"id": 0, "name": "默认组", "segments": [[0.0, 1.0]]},
	# 需要第二个速度组时这样加（然后把物件的组号写成 1）：
	# {"id": 1, "name": "2倍速", "segments": [[0.0, 2.0]]},
	# {"id": 2, "name": "变速", "segments": [[0.0, 1.0], [30.0, 2.0], [40.0, 1.0]]},
]

# ----------------------------------------------------------------------------
# [TIMING] timing_chart_data: BPM / 小节列表（画小节线用）
# 格式: [生效时刻(秒), BPM, 每小节拍数]；每小节拍数填 0 = 该段关闭小节线。
# 与编辑器一致：**每逢 BPM 变更一定新开一小节**（变更点本身就是小节线）。
# 默认值取自本谱面的时间网格（约 0.1622 秒一格，按 32 分音符记 = 185 BPM）。
# ----------------------------------------------------------------------------
var timing_chart_data = [
	[0.0, 185.0, 4],
]

# 速度组：由 speed_groups_chart_data 构建
var speed_groups: Dictionary = {}
var default_speed_group: SpeedGroup = null
# 轨道按键时间线（长按判定用）：StateTimeline × 6
var track_keys: Array = []
# BPM / 小节
var timing: TimingMap = null
# 小节线节点（运行时创建）
var bar_lines: BarLines = null
# 轨道远端对应的滚动毫秒（可视跨度）
var scroll_span_ms: float = DEFAULT_SCROLL_SPAN_MS
var _z_near_cache: Dictionary = {}

func _ready():
	# 游戏开始时调用
	track_keys = []
	for i in range(6):
		track_keys.append(StateTimeline.new())
	_builtin_chart = {
		"timing": timing_chart_data,
		"speed_groups": speed_groups_chart_data,
		"taps": chart_data,
		"holds": hold_chart_data,
		"regions": arc_chart_data,
		"forbiddens": forbidden_chart_data,
		"slides": slide_chart_data,
	}
	_build_speed_groups()
	# 鼠标可达范围以这里为准（SkyCursor 自身不再写死）
	sky_cursor.min_x = SKY_MIN_X
	sky_cursor.max_x = SKY_MAX_X
	_build_notes()
	_build_bar_lines()
	# 开始界面：先不播放音乐，等玩家选好谱面并按开始
	ui.process_mode = Node.PROCESS_MODE_ALWAYS
	ui.chart_selected.connect(_on_chart_selected)
	ui.start_pressed.connect(_on_start_pressed)
	ui.example_pressed.connect(_on_example_pressed)
	ui.retry_pressed.connect(_on_retry_pressed)
	ui.menu_pressed.connect(_on_menu_pressed)
	ui.show_menu()
	ui.set_hint("选择谱面 JSON（与编辑器导出格式一致），或用内置示例谱面开始。\n进入游戏后有约 3 秒预备时间；Esc 可切换鼠标锁定。")
	music_player.stop()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	mode = Mode.MENU
	get_tree().paused = true          # 菜单阶段冻结 3D 世界（UI 走 PROCESS_MODE_ALWAYS）

# ---------------------------------------------------------------- 开始 / 结算
## 选择谱面：只做解析与展示，真正开始要按"开始游戏"
func _on_chart_selected(path: String) -> void:
	var loader := ChartLoader.new()
	loader.set_sky_range(SKY_MIN_X, SKY_MAX_X)
	var loaded := loader.load_file(path)
	if loaded.is_empty():
		_pending_chart = {}
		ui.set_chart_info("加载失败：%s" % loader.last_error, false)
		return
	_pending_chart = loaded
	var meta: Dictionary = loaded.get("metadata", {})
	var audio_path := str(loaded.get("audio_path", ""))
	ui.set_chart_info("%s — %s  ［%s %s］\n%d 个物件，%s" % [
		str(meta.get("title", "未命名曲目")),
		str(meta.get("artist", "未知歌手")),
		str(meta.get("difficulty_name", "")),
		str(meta.get("difficulty_level", "")),
		int(loaded.get("note_count", 0)),
		("音频：" + audio_path.get_file()) if not audio_path.is_empty() else "⚠ 未找到音频文件",
	], true)
	if not loader.last_error.is_empty():
		ui.set_hint("提示：" + loader.last_error)


func _on_start_pressed(delay_ms: float, speed: float) -> void:
	audio_delay_ms = clampf(delay_ms, -5000.0, 5000.0)
	speed_multiplier = maxf(0.05, speed)
	if _pending_chart.is_empty():
		ui.set_hint("还没有选择谱面：请先点「选择谱面…」，或直接点下面的示例谱面。")
		return
	chart_info = _pending_chart
	use_builtin_chart = false
	_start_run()


## 直接玩编辑器自带的示例谱面
func _on_example_pressed(delay_ms: float, speed: float, index: int) -> void:
	if index < 0 or index >= BUILTIN_CHARTS.size():
		return
	var loader := ChartLoader.new()
	loader.set_sky_range(SKY_MIN_X, SKY_MAX_X)
	var loaded := loader.load_file(BUILTIN_CHARTS[index])
	if loaded.is_empty():
		ui.set_hint("示例谱面加载失败：%s（%s）" % [loader.last_error, BUILTIN_CHARTS[index]])
		return
	audio_delay_ms = clampf(delay_ms, -5000.0, 5000.0)
	speed_multiplier = maxf(0.05, speed)
	chart_info = loaded
	_pending_chart = loaded
	use_builtin_chart = false
	_start_run()


func _on_retry_pressed() -> void:
	_start_run()


func _on_menu_pressed() -> void:
	mode = Mode.MENU
	is_playing = false
	music_player.stop()
	ui.show_menu()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	get_tree().paused = true


## 开始一局：应用设置 -> 重建物件 -> 从"首个物件前 3 秒"开始播放
func _start_run() -> void:
	get_tree().paused = false
	autoplay = ui.autoplay_enabled()
	_clear_objects()
	if use_builtin_chart or chart_info.is_empty():
		_restore_builtin_chart()
	else:
		_apply_chart(chart_info)
	scroll_span_ms = DEFAULT_SCROLL_SPAN_MS / maxf(0.05, speed_multiplier)
	_build_speed_groups()
	# 时间边界要先算：物件的活跃窗口（schedule_window）依赖 _first_note_time /
	# _last_note_time；同时把判定钟先退到预备起点，否则物件的 _ready 会拿上一局
	# 残留的歌曲时间来判断"窗口是不是已经过去了"，把它们全部判成过期而永不渲染。
	_compute_time_bounds()
	song_position_sec = _first_note_time - LEAD_IN_SECONDS
	_build_notes()
	if bar_lines != null:
		bar_lines.timing = timing
		bar_lines.span_ms = scroll_span_ms
	scores = 0
	score_units = 0
	counts = {"Exact+": 0, "Exact": 0, "Near": 0, "Break": 0}
	score_display.scores = 0
	chart_note_count = _count_objects()
	# 一倍得分 = 1e8 / 总判定数量（_build_notes 时已经数好）
	base_score = TOTAL_SCORE / float(judge_point_count)

	# 音频：谱面自带优先；没有就沿用场景里那首；都没有则用静默时钟
	if use_builtin_chart:
		# 回退用的内置谱面：沿用场景里那首音频
		_silent_clock = music_player.stream == null
	else:
		# 外部谱面：按谱面记录的音频加载；没有音频就清空 -> 静默时钟
		var stream := _load_audio(str(chart_info.get("audio_path", "")))
		music_player.stream = stream
		_silent_clock = stream == null
	var lead_in: float = _first_note_time - LEAD_IN_SECONDS
	if _silent_clock:
		song_position_sec = lead_in
	else:
		_audio_clock = -1.0
		_audio_stall = 0.0
		music_player.play()
		music_player.seek(maxf(0.0, lead_in + audio_delay_ms / 1000.0))
		song_position_sec = music_player.get_playback_position() - audio_delay_ms / 1000.0
	is_playing = true
	mode = Mode.PLAYING
	ui.show_playing()
	# 自动播放不捕捉鼠标（也忽略一切输入）
	if sky_cursor != null:
		sky_cursor.set_process_input(not autoplay)
		sky_cursor.set_process_unhandled_input(not autoplay)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE if autoplay else Input.MOUSE_MODE_CAPTURED)


func is_autoplay() -> bool:
	return autoplay


func _finish_run() -> void:
	is_playing = false
	music_player.stop()
	mode = Mode.RESULT
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	# 对账自检：实际产生的判定数量必须等于打分用的总判定点，
	# 否则说明有判定点被漏掉（分母没变、分数就会偏低）。
	var judged_total := 0
	for key in counts:
		judged_total += int(counts[key])
	if judged_total != judge_point_count:
		print("[结算] 判定数量对不上：实际产生 %d 个，打分用的总判定点 %d 个（差 %d）" % [
			judged_total, judge_point_count, judged_total - judge_point_count])
	ui.show_result(int(round(scores)), counts, chart_note_count, autoplay,
		judge_point_count, base_score)
	get_tree().paused = true


## 用外部谱面覆盖内部数组
func _apply_chart(data: Dictionary) -> void:
	speed_groups_chart_data = data.get("speed_groups", speed_groups_chart_data)
	timing_chart_data = data.get("timing", timing_chart_data)
	chart_data = data.get("taps", [])
	hold_chart_data = data.get("holds", [])
	arc_chart_data = data.get("regions", [])
	forbidden_chart_data = data.get("forbiddens", [])
	slide_chart_data = data.get("slides", [])


func _restore_builtin_chart() -> void:
	timing_chart_data = _builtin_chart["timing"]
	speed_groups_chart_data = _builtin_chart["speed_groups"]
	chart_data = _builtin_chart["taps"]
	hold_chart_data = _builtin_chart["holds"]
	arc_chart_data = _builtin_chart["regions"]
	forbidden_chart_data = _builtin_chart["forbiddens"]
	slide_chart_data = _builtin_chart["slides"]


## 清掉上一局的物件与飘字（旧的小节线节点会被复用，只更新它的表）
func _clear_objects() -> void:
	for node in get_children():
		if node is Note or node is HoldNote or node is ArcNote or node is SlideNote:
			node.queue_free()
		elif node is Label3D and node.has_method("show_judgement"):
			node.queue_free()
	# 活跃窗口调度表里都是上一局的物件，一起清掉
	_activation_queue.clear()
	_activation_index = 0
	_activation_sorted = true


func _count_objects() -> int:
	return chart_data.size() + hold_chart_data.size() + arc_chart_data.size() \
		+ forbidden_chart_data.size() + slide_chart_data.size()


## 首个物件的判定时刻 / 最后一个物件的结束时刻（用于预备时间与结束判定）
func _compute_time_bounds() -> void:
	var first := INF
	var last := 0.0
	for entry in chart_data:
		first = minf(first, float(entry[0]))
		last = maxf(last, float(entry[0]))
	for entry in hold_chart_data:
		first = minf(first, float(entry[0]))
		last = maxf(last, float(entry[0]) + float(entry[2]))
	for key in [arc_chart_data, forbidden_chart_data]:
		for entry in key:
			first = minf(first, float(entry[0]))
			last = maxf(last, float(entry[1]))
	for entry in slide_chart_data:
		first = minf(first, float(entry[0]))
		last = maxf(last, float(entry[0]))
	_first_note_time = 0.0 if first == INF else first
	_last_note_time = maxf(last, _first_note_time)


## 歌曲开始时刻（首个物件之前 LEAD_IN_SECONDS 秒）
func song_start_time() -> float:
	return _first_note_time - LEAD_IN_SECONDS


## 歌曲结束时刻（最后一个物件结束 1.5 秒后进结算，之后的计算都没有意义）
func chart_end_time() -> float:
	return _last_note_time + 1.5


## 预先算好的活跃窗口调度：[[时刻, 物件], ...]，到点唤醒（见 VisibleWindow）
var _activation_queue: Array = []
var _activation_index: int = 0
var _activation_sorted: bool = true


## 各物件在 _ready 里调用：预计算"什么时候需要参与游戏循环"，
## 还没到时间的先 set_process(false)（位置/可见性/判定全都停掉），到点再由
## _run_activation_queue 唤醒。返回 [起, 止]，物件自己用它判断什么时候可以彻底停掉。
func schedule_activation(obj, head_sec: float, tail_sec: float, plane_y: float) -> Vector2:
	var window: Vector2 = VisibleWindow.compute(self, obj.speed_group,
		head_sec, tail_sec, plane_y)
	if song_position_sec < window.x:
		# 还没到窗口：连"显示"也一起关掉（节点默认 visible = true，
		# 不关的话它会被当成可见物体送去渲染，白白多出一堆绘制调用）
		obj.visible = false
		obj.set_process(false)
		_activation_queue.append([window.x, obj])
		_activation_sorted = false
	elif song_position_sec > window.y:
		obj.visible = false
		obj.set_process(false)
	return window


func _run_activation_queue() -> void:
	if _activation_queue.is_empty():
		return
	if not _activation_sorted:
		# 只排还没处理的那一段：前面已经唤醒过的条目不能再排回队首
		if _activation_index > 0:
			_activation_queue = _activation_queue.slice(_activation_index)
			_activation_index = 0
		_activation_queue.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
		_activation_sorted = true
	while _activation_index < _activation_queue.size() \
			and float(_activation_queue[_activation_index][0]) <= song_position_sec:
		var obj = _activation_queue[_activation_index][1]
		_activation_index += 1
		if is_instance_valid(obj):
			obj.set_process(true)
	if _activation_index >= _activation_queue.size():
		_activation_queue.clear()
		_activation_index = 0
		_activation_sorted = true


## 运行时加载外部音频：mp3 直接喂字节流，ogg/wav 用各自的 load_from_file
func _load_audio(path: String) -> AudioStream:
	if path.is_empty():
		return null
	if path.begins_with("res://") or path.begins_with("user://"):
		# 项目内音频走资源加载（Godot 已导入 ogg/mp3/wav）
		return ResourceLoader.load(path) as AudioStream
	if not FileAccess.file_exists(path):
		return null
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return null
	match path.get_extension().to_lower():
		"mp3":
			var stream := AudioStreamMP3.new()
			stream.data = bytes
			return stream
		"ogg":
			return AudioStreamOggVorbis.load_from_file(path)
		"wav":
			return AudioStreamWAV.load_from_file(path)
	return null

func _process(delta):
	if mode != Mode.PLAYING or not is_playing:
		return
	
	# 判定时钟 = 音频播放位置 − 音频延迟：
	# 系统延迟越大，玩家听到的时间越晚，时钟就相应提前，判定才对得上听感。
	# 音频播完（或播放位置回退，比如流结束后归零）就改成按 delta 继续推进 ——
	# 否则谱面比音频长时时钟会卡住，永远跑不到谱面结尾、进不了结算。
	var follow_audio := not _silent_clock
	if follow_audio:
		var playback: float = music_player.get_playback_position() - audio_delay_ms / 1000.0
		# 只在"音频确实在走、且没往回跳"时跟随它；否则视为音频已结束
		if music_player.playing and playback + 0.05 >= song_position_sec:
			if playback > _audio_clock + 1e-4:
				_audio_clock = playback
				_audio_stall = 0.0
			else:
				_audio_stall += delta
			# 音频长时间不动（设备/缓冲卡住）也改用自己的时钟，免得整局停住
			if _audio_stall > 0.5:
				follow_audio = false
			else:
				song_position_sec = playback
		else:
			follow_audio = false
	if not follow_audio:
		song_position_sec += delta
	# 谱面跑完（物件都过完）就进结算
	if song_position_sec > _last_note_time + 1.5:
		_finish_run()
		return
	# 预计算的活跃窗口：到点的物件才唤醒（窗口之外它们完全不参与逐帧循环）
	_run_activation_queue()
	
	# --- 物件生成逻辑 ---
	# 物件在 _build_notes() 里一次建好，之后每帧按"是否落在可见范围"决定显示
	# （与编辑器演示视图同一套可见性判据，反向流速下物件会从镜头一侧进入，
	#  所以不能用"提前 N 秒生成"这种与位置无关的规则）。
	for history in track_keys:
		history.prune(song_position_sec)

	# 空域判定由 ArcNote 自己按"每半拍一个区间"的规则处理（与长按同一套机制，
	# 只是把"按键按下"换成"鼠标停在区域内"），这里不再做连续加分。
	# --- 滑键判定：本帧光标的横向移动就是一次"滑动" ---
	_dispatch_swipe()




# ---------------------------------------------------------------- 速度与位置
func _build_speed_groups():
	speed_groups = {}
	for entry in speed_groups_chart_data:
		var gid: int = int(entry.get("id", 0))
		speed_groups[gid] = SpeedGroup.new(entry.get("segments", [[0.0, 1.0]]))
	if not speed_groups.has(0):
		speed_groups[0] = SpeedGroup.identity()
	default_speed_group = speed_groups[0]
	timing = TimingMap.new(timing_chart_data)


## 取速度组（缺省 = 默认组）
func group_of(gid) -> SpeedGroup:
	if gid == null:
		return default_speed_group
	var key := int(gid)
	if speed_groups.has(key):
		return speed_groups[key]
	return default_speed_group


## 小节线：与编辑器演示视图一致，按默认（1 倍）速度映射绘制在 6K 平面上
func _build_bar_lines():
	bar_lines = BarLines.new()
	bar_lines.timing = timing
	bar_lines.span_ms = scroll_span_ms
	bar_lines.spawn_z = NOTE_SPAWN_Z
	bar_lines.lane_left = TRACKS_X[0] - 0.75
	bar_lines.lane_right = TRACKS_X[TRACKS_X.size() - 1] + 0.75
	add_child(bar_lines)

## 当前时刻到 judge_time，该速度组滚过的毫秒数（与编辑器的 scroll_ms 同义）。
func scroll_ms(from_sec: float, to_sec: float, group: SpeedGroup = null) -> float:
	var g: SpeedGroup = group if group != null else default_speed_group
	if g == null or g.is_identity():
		return (to_sec - from_sec) * 1000.0   # 恒 1 倍速：距离就是时间差
	return g.scroll_ms(from_sec, to_sec)

## 滚动距离（毫秒）-> 世界 z：0 = 判定线，scroll_span_ms = 轨道远端。
func z_from_scroll_ms(distance_ms: float) -> float:
	return NOTE_SPAWN_Z * distance_ms / scroll_span_ms

## 判定时刻为 judge_time 的物件，此刻应处的 z。
func z_for_time(judge_time: float, group: SpeedGroup = null) -> float:
	return z_from_scroll_ms(scroll_ms(song_position_sec, judge_time, group))


## 持续型物件（长按 / 空域 / 禁区）此刻的 z 范围：把 [from_sec, to_sec] 这一段里
## 所有**折点**都算上（两端 + 中间的流速段起点），而不是只看两端。
## 反向流速下中段的转折点可能比两端都更靠近或更远离判定线 —— 例如"先快速正向、
## 再快速反向"时，转折点可能是整条物件里唯一落在画面内的部分；只看两端会把这种
## 物件误判成不可见（长按会整条消失）。z(t) 在折点之间是线性的，所以极值一定出现
## 在折点上。
func z_range_of_samples(from_sec: float, to_sec: float, group: SpeedGroup = null) -> Vector2:
	var lo := INF
	var hi := -INF
	var samples := PackedFloat64Array()
	samples.append(from_sec)
	if group != null:
		for cut in group.segment_starts_between(from_sec, to_sec):
			samples.append(cut)
	samples.append(to_sec)
	for t in samples:
		var z: float = z_for_time(t, group)
		lo = minf(lo, z)
		hi = maxf(hi, z)
	return Vector2(lo, hi)


# ---------------------------------------------------------------- 物件
## 物件一次建好、常驻场景，每帧只按"是否落在可见范围"决定显示 ——
## 这正是编辑器演示视图的做法（visible_notes 每帧重算可见性）。
## 反向流速下物件会从镜头一侧进入、甚至先后进出多次，用"提前 N 秒生成"
## 这种与位置无关的规则无法覆盖（会把十几秒后的物件提前拖到镜头前）。
func _build_notes():
	# 顺便数出本谱面的总判定数量（判定点）——分数基准 = 1e8 / 这个数。
	# 直接按谱面数据算，不去数场景里的节点：清场用的是 queue_free（帧末才生效），
	# 数节点会把上一局残留的物件也数进去。
	judge_point_count = 0
	for entry in chart_data:
		# 单轨: [时刻, 轨道] / [时刻, 轨道, 速度组]
		# 多轨: [时刻, 起始轨, 结束轨, 速度组]
		judge_point_count += 1                    # 单键 / 多轨按键都只有 1 个判定点
		if entry.size() >= 4:
			spawn_note(entry[0], int(entry[1]), int(entry[2]), group_of(entry[3]))
		else:
			spawn_note(entry[0], int(entry[1]), int(entry[1]), group_of(entry[2] if entry.size() > 2 else 0))
	for entry in hold_chart_data:
		# 单轨: [起始, 轨道, 时长] / [起始, 轨道, 时长, 速度组]
		# 多轨: [起始, 起始轨, 结束轨, 时长, 速度组]
		var hold_head := float(entry[0])
		var hold_tail := hold_head + (float(entry[3]) if entry.size() >= 5 else float(entry[2]))
		# 长按 = 开头点击 1 个 + 每个判定区间 1 个
		judge_point_count += 1 + judgement_intervals(hold_head, hold_tail).size()
		if entry.size() >= 5:
			spawn_hold(entry[0], int(entry[1]), int(entry[2]), entry[3], group_of(entry[4]))
		else:
			spawn_hold(entry[0], int(entry[1]), int(entry[1]), entry[2],
				group_of(entry[3] if entry.size() > 3 else 0))
	for entry in arc_chart_data:
		judge_point_count += judgement_intervals(float(entry[0]), float(entry[1])).size()
		spawn_arc(entry, group_of(entry[3] if entry.size() > 3 else 0))
	for entry in forbidden_chart_data:
		judge_point_count += judgement_intervals(float(entry[0]), float(entry[1])).size()
		spawn_forbidden(entry, group_of(entry[3] if entry.size() > 3 else 0))
	for entry in slide_chart_data:
		judge_point_count += 1                    # 滑键也是 1 个判定点
		spawn_slide(entry, group_of(entry[4] if entry.size() > 4 else 0))
	judge_point_count = maxi(1, judge_point_count)

## 某个平面（y = plane_y）在画面上"还能看到"的最近 z：投影正好落到画面下边界的 z。
## 比它更靠近摄像机的部分一定在画面之外，可以裁掉。按 (平面高度, 窗口尺寸) 缓存。
func visible_z_near(plane_y: float = 0.0) -> float:
	var viewport := get_viewport()
	if viewport == null:
		return 8.0
	var size := viewport.get_visible_rect().size
	var key := Vector3(plane_y, size.x, size.y)
	if _z_near_cache.has(key):
		return float(_z_near_cache[key])
	var camera: Camera3D = $Camera3D
	var low := 0.0
	var high := maxf(1.0, camera.global_position.z - 0.2)
	for i in range(32):
		var mid := (low + high) * 0.5
		if camera.unproject_position(Vector3(0.0, plane_y, mid)).y <= size.y:
			low = mid
		else:
			high = mid
	_z_near_cache[key] = low
	return low


## 地面轨道范围（含两端）里最高的几何平面高度 —— 侧轨（y = 0.4）比中间四轨高，
## 所以可见性与近端裁剪都要按各物件**自己**的最高面算，才既不会裁掉画面里的像素，
## 也不会把已经出了画面的那一截留着画。
func ground_plane_y(lane_start: int, lane_end: int) -> float:
	return maxf(TRACKS_Y[lane_start], TRACKS_Y[lane_end]) + NOTE_PLANE_PAD

## 近端裁剪阈值：某个平面上"已经出了画面下边界"的 z，加上一点安全余量。
## 比它更靠近镜头的片元一定在画面之外（甚至跑到镜头后面）：物件整段跳过不画，
## 分片的片元由 clip_behind_line 着色器直接丢弃 —— 即"超出摄像头近端范围的裁剪"。
func near_clip_z(plane_y: float = 0.0) -> float:
	return visible_z_near(plane_y) + NEAR_CLIP_SAFETY

## 物件这一段（世界 z 范围 [z_min, z_max]）此刻是否落在可视范围内：
## 远端不超过轨道远端（NOTE_SPAWN_Z），近端不越过该平面在画面下边界的可视下界。
## 判定已经结束的物件由各自脚本负责消失，不在这里判断。
## plane_y = 物件所在的最高几何面（地面用 ground_plane_y，空域/滑键用 SKY_PLANE_Y）。
func in_view(z_min: float, z_max: float, plane_y: float = 0.0) -> bool:
	return z_max >= NOTE_SPAWN_Z and z_min <= near_clip_z(plane_y)

## 单键 / 多轨按键：[起, 止] 轨道（含两端）。多轨时几何烘焙进网格、节点不带轨道变换。
func spawn_note(time, lane_start: int, lane_end: int = -1, group: SpeedGroup = null):
	if lane_end < 0:
		lane_end = lane_start
	var note_instance = NOTE_SCENE.instantiate()
	
	# 设置note的属性
	note_instance.target_time = time
	note_instance.lane_start = lane_start
	note_instance.lane_end = lane_end
	note_instance.track = lane_start
	note_instance.speed_group = group if group != null else default_speed_group
	
	# 初始 z（之后每帧由 Note 自己按速度组刷新）；轨道摆放交给物件自己处理
	note_instance.position = Vector3(0.0, 0.0, z_for_time(time, note_instance.speed_group))
	
	# 把它添加到场景树中
	add_child(note_instance)
	note_instance.setup_lane()          # 需要在场景树里才能取到 GameMain 的轨道几何


## 地面长按（单轨或多轨）：[起始时刻, 起始轨, 结束轨, 持续秒数, 速度组]
func spawn_hold(start_time, lane_start: int, lane_end: int, duration, group: SpeedGroup = null):
	var hold_instance = HOLD_NOTE_SCENE.instantiate()
	hold_instance.lane_start = lane_start
	hold_instance.lane_end = lane_end
	hold_instance.track = lane_start
	hold_instance.head_time = float(start_time)
	hold_instance.tail_time = float(start_time) + float(duration)
	hold_instance.speed_group = group if group != null else default_speed_group
	# 长按的 z 由复制出来的分片自己携带（每帧按速度组实时推算，见 HoldNote._update_pieces），
	# 节点本身待在原点 —— 这里**不能**再写一个 z，否则分片会整体偏移。
	hold_instance.position = Vector3.ZERO
	add_child(hold_instance)
	hold_instance.setup_lane()

func spawn_arc(arc_data, group: SpeedGroup = null):
	var arc_instance = ARC_NOTE_SCENE.instantiate()
	
	# 传递必要的信息（位置与网格改由 ArcNote 按速度组实时推算）
	arc_instance.speed_group = group if group != null else default_speed_group
	arc_instance.start_time = arc_data[0]
	arc_instance.end_time = arc_data[1]
	arc_instance.key_points = arc_data[2]
	arc_instance.position = Vector3(0, 0.675, z_for_time(arc_data[0], arc_instance.speed_group))
	
	# 先把它添加到场景树中
	add_child(arc_instance)


## 禁区：数据格式与空域一致，判定取反（鼠标必须待在区域外）
func spawn_forbidden(forbidden_data, group: SpeedGroup = null):
	var instance = FORBIDDEN_NOTE_SCENE.instantiate()
	instance.speed_group = group if group != null else default_speed_group
	instance.start_time = forbidden_data[0]
	instance.end_time = forbidden_data[1]
	instance.key_points = forbidden_data[2]
	instance.position = Vector3(0, 0.675, z_for_time(forbidden_data[0], instance.speed_group))
	add_child(instance)

func spawn_slide(slide_data, group: SpeedGroup = null):
	var slide_instance = SLIDE_NOTE_SCENE.instantiate()
	# 1. 传递基础信息
	slide_instance.target_time = slide_data[0]
	slide_instance.direction = slide_data[3] # 只用于楔形朝向的视觉翻转，不参与判定
	slide_instance.speed_group = group if group != null else default_speed_group
	# 2. 设置 Note 的宽度和方向
	# slide_data[2] 是谱面中定义的宽度
	# slide_data[3] 是方向 (-1 或 1)
	slide_instance.scale.x = slide_data[2] * slide_data[3]
	# 3. 设置 Note 的位置
	slide_instance.position.x = slide_data[1]
	slide_instance.position.y = 0.675 
	slide_instance.position.z = z_for_time(slide_data[0], slide_instance.speed_group)
	add_child(slide_instance)


func add_score(judgement: String, position: Vector3):
	if counts.has(judgement):
		counts[judgement] = int(counts[judgement]) + 1
	# 计分：只累加整数权重（Exact+/Exact = 2、Near = 1、Break = 0，单位 = 半个 1 倍分），
	# 分数由 score_value() 一次算出，避免逐次浮点累加的误差。
	score_units += int(SCORE_UNITS.get(judgement, 0))
	scores = score_value()
	score_display.scores = int(round(scores))
	# --- 生成判定文本特效 ---
	show_judgement_popup(judgement, position)



func _input(event):
	if autoplay:
		return                       # 自动播放忽略一切输入
	# 检查所有轨道的输入
	for i in range(0, 6):
		var action := "ground_track_" + str(i) + "_press"
		if event.is_action_pressed(action):
			# 长按判定需要完整的按下/松开时间线（按键重复事件默认被排除）
			track_keys[i].record(song_position_sec, true)
			judge_press(i)
		elif event.is_action_released(action):
			track_keys[i].record(song_position_sec, false)


## 某条轨道的按键时间线（长按判定查询用）
func track_history(track: int) -> StateTimeline:
	return track_keys[track]


## 第 lane 轨的摆放（单键/长按原本把这三个量直接写到节点上；多轨时改为烘焙进网格）。
## 侧轨是"先把本地 x 拉 1.5 倍、再绕 z 转 ∓30°"—— 缩放必须在**本地**做（先缩放后旋转），
## 这样分片才与倾斜的侧轨平行。若反过来按世界 x 缩放，分片会被剪切：内端会浮在轨道上方，
## 侧轨与中间轨的接缝处出现台阶，多轨按键看起来接不上。
func lane_basis(lane: int) -> Basis:
	var rotation := Basis(Vector3(0.0, 0.0, 1.0), deg_to_rad(float(TRACKS_ROTATION[lane])))
	return rotation * Basis.from_scale(Vector3(TRACKS_SCALE[lane], 1.0, 1.0))


func lane_transform(lane: int, z: float = 0.0) -> Transform3D:
	return Transform3D(lane_basis(lane), Vector3(TRACKS_X[lane], TRACKS_Y[lane], z))


## 轨道范围内用于飘字/判定的中心横坐标
func lane_center_x(lane_start: int, lane_end: int) -> float:
	return (TRACKS_X[lane_start] + TRACKS_X[lane_end]) * 0.5


## 给每个物件发一个错开的相位（0 .. VIEW_UPDATE_STRIDE-1）：
## 远处的物件隔帧算位置/可见性时，不会所有物件都挤在同一帧算。
var _view_phase_counter: int = 0

func view_phase() -> int:
	_view_phase_counter = (_view_phase_counter + 1) % VIEW_UPDATE_STRIDE
	return _view_phase_counter


## 本帧要不要重算这个物件的位置/可见性：
## 可见中 -> 每帧都算；不可见 -> 每 VIEW_UPDATE_STRIDE 帧算一次。
## （判定逻辑不受影响，仍然每帧都跑。）
func view_due(is_visible: bool, phase: int) -> bool:
	if is_visible:
		return true
	return (Engine.get_process_frames() + phase) % VIEW_UPDATE_STRIDE == 0


## 第 lane 轨的本地 x 乘多少 = 世界 x 偏移（侧轨是"先旋转 ∓30°、再把世界 x 拉 1.5 倍"，
## 所以只有 cos 分量留在 x 上）。
func lane_x_scale(lane: int) -> float:
	return TRACKS_SCALE[lane] * cos(deg_to_rad(float(TRACKS_ROTATION[lane])))


## 多轨按键里第 lane 轨分片应该覆盖的**世界 x**区间 [左, 右]：
##   * 两端：各自轨道的**外边界**（本地 ±0.5，与轨道边线对齐）；
##   * 内部：相邻两条轨道中心的**中点**。
## 轨道平面宽 1，中间四轨间距 1.05 / 1.075，侧轨与中间轨之间还有更大空隙 ——
## 按键分片如果只按"轨道宽度"摆，就会在每条轨道之间露出背景，
## 看上去像被轨道边界切成好几块。按中点切开才能让相邻分片首尾相接。
func lane_span_world(lane_start: int, lane_end: int, lane: int) -> Vector2:
	var center := float(TRACKS_X[lane])
	var half := 0.5 * lane_x_scale(lane)
	var left := center - half
	var right := center + half
	if lane > lane_start:
		left = (float(TRACKS_X[lane - 1]) + center) * 0.5
	if lane < lane_end:
		right = (center + float(TRACKS_X[lane + 1])) * 0.5
	return Vector2(left, right)


## 世界 x 区间 -> 第 lane 轨的**本地 x**区间（本地 ±0.5 = 该轨的左右外边界）
func lane_local_span(lane: int, world_left: float, world_right: float) -> Vector2:
	var k := lane_x_scale(lane)
	var center := float(TRACKS_X[lane])
	return Vector2((world_left - center) / k, (world_right - center) / k)


## 把模板分片摆到本地 x 区间 [a, b]：模板自带的偏移 o 与网格宽度 W 一起按比例缩放，
## 于是分片几何正好覆盖 [a, b]（边界色条是子节点，跟着一起缩放/平移，仍在最外侧）。
## 单轨按键不走这里 —— 它保持模板原宽度（比轨道略窄）。
func lane_piece_transform(template: MeshInstance3D, a: float, b: float) -> Transform3D:
	var mesh := template.mesh as BoxMesh
	var width: float = mesh.size.x if mesh != null else 1.0
	var offset_x := template.transform.origin.x
	var s: float = (b - a) / maxf(0.0001, width)
	var shift: float = a - s * (offset_x - width * 0.5)
	return Transform3D(Basis.from_scale(Vector3(s, 1.0, 1.0)), Vector3(shift, 0.0, 0.0)) * template.transform


## 本帧光标的横向移动 = 一次滑动；派发给所有"滑动区间与滑键区域相交"的滑键。
## 任意幅度都算（没有最小距离），一次滑动可以同时命中多个滑键。
var _last_cursor_x: float = 0.0
var _cursor_ready: bool = false

func _dispatch_swipe() -> void:
	var cursor_x: float = sky_cursor.position.x
	if not _cursor_ready:
		_cursor_ready = true
		_last_cursor_x = cursor_x
		return
	if absf(cursor_x - _last_cursor_x) <= 1e-9:
		return                                   # 本帧没有横向移动
	var from_x := _last_cursor_x
	_last_cursor_x = cursor_x
	var low: float = minf(from_x, cursor_x)
	var high: float = maxf(from_x, cursor_x)
	# 用下标遍历，避免每帧 get_children() 复制一份完整子节点数组（大谱面下这本身就够贵）
	for i in get_child_count():
		var node := get_child(i)
		if node is SlideNote and not node.is_judged() and node.region_intersects(low, high):
			node.on_swipe(from_x, cursor_x, song_position_sec)


## 把 [head, tail] 切成每半拍一个判定区间（按 BPM 换算成秒）。
## 地面长按与空域共用；末尾不足半拍的那一段同样算一个区间。
func judgement_intervals(head_sec: float, tail_sec: float) -> Array:
	var out: Array = []
	if tail_sec <= head_sec:
		return out
	if timing == null:
		out.append([head_sec, tail_sec])
		return out
	var head_beat := timing.seconds_to_beat(head_sec)
	var tail_beat := timing.seconds_to_beat(tail_sec)
	var beat := head_beat
	var guard := 0
	while beat < tail_beat - 1e-9:
		var next_beat: float = minf(beat + HOLD_INTERVAL_BEATS, tail_beat)
		out.append([timing.beat_to_seconds(beat), timing.beat_to_seconds(next_beat)])
		beat = next_beat
		guard += 1
		if guard > 100000:
			break
	return out


## 一个判定点的"一倍得分" = 1e8 / 本谱面总判定数量（见 _count_judgement_points）
func base_note_score() -> float:
	return base_score


## 当前分数：由整数权重与各档数量一次算出（含 Exact+ 的 1 分/点附加分）
##   分数 = 1e8 × (2·Exact+ + 2·Exact + 1·Near) / (2·判定点) + Exact+ 个数
func score_value() -> float:
	var denominator := 2.0 * float(maxi(1, judge_point_count))
	return TOTAL_SCORE * float(score_units) / denominator + float(int(counts.get("Exact+", 0)))


## 区间判定结算（长按 / 空域共用）：每个判定点与单键同权
## （Exact+ = 1 倍 + 1 分附加分、Exact = 1 倍、Near = 0.5 倍、Break = 0），并立即弹出飘字
func add_interval_score(verdict: String, position: Vector3 = Vector3.ZERO) -> void:
	if counts.has(verdict):
		counts[verdict] = int(counts[verdict]) + 1
	score_units += int(SCORE_UNITS.get(verdict, 0))
	scores = score_value()
	score_display.scores = int(round(scores))
	show_judgement_popup(verdict, position)


## 判定飘字（单键 / 滑键 / 长按共用）
func show_judgement_popup(judgement: String, position: Vector3) -> void:
	var judgement_instance = JUDGEMENT_DISPLAY_SCENE.instantiate()
	judgement_instance.position = position
	# 自动播放：飘字统一显示 autoplay（分数照常累计）
	if autoplay:
		add_child(judgement_instance)
		judgement_instance.show_judgement("autoplay", Color.WHITE)
		return
	var display_color := Color.WHITE
	match judgement:
		"Exact+":
			display_color = Color.CYAN
		"Exact":
			display_color = Color.DARK_BLUE
		"Near":
			display_color = Color.LEMON_CHIFFON
	add_child(judgement_instance)
	judgement_instance.show_judgement(judgement, display_color)
func judge_press(track_num):
	var press_time = song_position_sec
	var best_note_to_hit = null
	var best_note_diff = JUDGE_WINDOW_BREAK # 设置一个最大可接受的误差
	# 遍历当前场景中所有的Note子节点
	for i in get_child_count():
		var node := get_child(i)
		if node is Node3D and node.has_method("get_is_note"): # 创建一个get_is_note来识别Note
			# 同一帧内已经被判过的物件要立刻排除：
			# queue_free() 要到帧末才真正移除，两个按键在同一帧按下时
			# 第二个按键否则会再次命中同一个物件，另一个物件就漏掉了。
			if node.judged:
				continue
			# 检查轨道是否匹配
			if node.covers_lane(track_num):
				var diff = abs(node.target_time - press_time)
				if diff < best_note_diff:
					best_note_diff = diff
					best_note_to_hit = node
	
	# 如果找到了一个可以判定的Note
	if best_note_to_hit:
		var diff = best_note_to_hit.target_time - press_time
		var hit_position = Vector3(TRACKS_X[track_num], TRACKS_Y[track_num] + 0.3, -0.5)
		if abs(diff) <= JUDGE_WINDOW_EXACT_PLUS:
			print("Exact+! 误差:", diff * 1000, "ms")
			add_score("Exact+", hit_position)
		elif abs(diff) <= JUDGE_WINDOW_EXACT:
			print("Exact! 误差:", diff * 1000, "ms")
			add_score("Exact", hit_position)
		elif abs(diff) <= JUDGE_WINDOW_NEAR:
			print("Near! 误差:", diff * 1000, "ms")
			add_score("Near", hit_position)
		else:
			print("Break! (Too Early)")
			add_score("Break", hit_position)
		
		# 销毁被击中的Note
		# 标记为已判定并立刻隐藏：判定后即消失，同时让同帧的其它按键去找下一个物件
		best_note_to_hit.judged = true
		best_note_to_hit.visible = false
		best_note_to_hit.queue_free()
		# 更新分数
		score_display.scores = int(round(scores))


func _unhandled_input(event):
	if autoplay:
		return
	# "ui_cancel" 在 Godot 中默认绑定到了 Escape 键
	if event.is_action_pressed("ui_cancel"):
		# 检查当前鼠标是什么模式
		if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			# 如果是锁定模式，就把它改回可见模式
			Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		elif Input.get_mouse_mode() == Input.MOUSE_MODE_VISIBLE and mode == Mode.PLAYING:
			# 如果是可见模式，就再把它锁定回去
			# 这在测试时很方便，可以随时锁定/解锁鼠标
			Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
