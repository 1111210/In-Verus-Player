# judgement_display.gd
extends Label3D

## 判定飘字：显示文本与颜色，向上漂浮并淡出，结束后发信号通知调用方回收。
## 节点由 GameMain 通过对象池回收。

# 动画持续时间
const ANIM_DURATION = 0.7
# 上浮的高度
const FLOAT_HEIGHT = 0.5

signal finished(popup)

var _tween: Tween = null


# 这个函数由外部调用，用来启动整个效果
func show_judgement(judgement_text: String, judgement_color: Color):
	self.text = judgement_text
	self.modulate = judgement_color
	self.visible = true

	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	# 上浮动画：只修改 position 的 y 分量
	_tween.tween_property(self, "position:y", self.position.y + FLOAT_HEIGHT,
		ANIM_DURATION).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	# 淡出与上浮并行，在后半段开始
	_tween.parallel().tween_property(self, "modulate:a", 0.0,
		ANIM_DURATION * 0.5).set_delay(ANIM_DURATION * 0.5)
	_tween.finished.connect(_on_tween_finished)


func _on_tween_finished() -> void:
	visible = false
	finished.emit(self)
