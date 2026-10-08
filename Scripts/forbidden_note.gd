# forbidden_note.gd
class_name ForbiddenNote
extends ArcNote

## 禁区：判定规则与空域**完全一致**（每半拍一个判定区间、延后判定、200ms 宽限、
## 结束立即收尾），只是把"保持"状态取反 ——
##   * 空域：鼠标**在区域外** = 离开（危险）
##   * 禁区：鼠标**在区域内** = 离开（危险），停在区域外才是保持
## 因此玩家必须"躲开"这条飘带，一直待在里面会按区间判 Break。
##
## 贴图/配色是空域的红色版本：
##   * 区域外（安全）-> 暗红半透明；
##   * 区域内（危险）-> 亮红、更不透明；
## 并且放在**禁区图层**（比空域高一层，但仍在滑键之下）：和同位置的空域重叠时
## 两种半透明颜色
## 正常叠加（blend_mix），不会互相闪烁或盖死。


func _ready():
	color_safe = Color(0.8, 0.13, 0.13, 0.7)      # 安全（待在区域外）
	color_danger = Color(0.8, 0.13, 0.13, 0.7)     # 危险（停在区域内）
	note_layer = get_parent().LAYER_FORBIDDEN      # 压在空域之上（两者可以同位置重叠）
	super._ready()


func _held_state(inside: bool) -> bool:
	return not inside                                # 与空域相反


func _danger_state(inside: bool) -> bool:
	return inside
