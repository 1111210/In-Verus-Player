extends Node

## 手动渲染循环的独立开发入口。正常游戏不加载本场景，也不会把调度器挂进运行树。

const GAME_SCENE: PackedScene = preload("res://Scenes/game_main.tscn")
const SCHEDULER_SCRIPT := preload("res://tools/render_scheduler.gd")


func _ready() -> void:
	var config: Dictionary = SCHEDULER_SCRIPT.parse_args(OS.get_cmdline_user_args())
	add_child(SCHEDULER_SCRIPT.new(config))
	add_child(GAME_SCENE.instantiate())
