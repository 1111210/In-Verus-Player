extends RefCounted

## 物件的运行期调度：激活队列、待销毁队列与活动物件注册表。
## 只记录物件节点与时刻，不做判定也不推进时钟；会话状态由 GameMain 维护。

var _activation_queue: Array = []
var _activation_index: int = 0
var _activation_sorted: bool = true

var _pending_destroy: Array = []
var _live: Array = []


## 登记一个已经加入场景的物件。
func register(note) -> void:
	_live.append(note)


## 当前活动物件，顺序与生成顺序一致。
func live() -> Array:
	return _live


## 还没到激活时刻的物件：先隐藏并停掉逐帧处理，到点由 run() 唤醒。
func enqueue_activation(activation: float, obj) -> void:
	obj.visible = false
	obj.set_process(false)
	_activation_queue.append([activation, obj])
	_activation_sorted = false


## 唤醒所有激活时刻不晚于 now 的物件。
func run(now: float) -> void:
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
			and float(_activation_queue[_activation_index][0]) <= now:
		var obj = _activation_queue[_activation_index][1]
		_activation_index += 1
		if is_instance_valid(obj):
			obj.set_process(true)
	if _activation_index >= _activation_queue.size():
		_activation_queue.clear()
		_activation_index = 0
		_activation_sorted = true


## 物件判定完毕时登记销毁：立刻隐藏，下一帧开头真正释放。
func mark_for_destroy(obj) -> void:
	if obj == null or not is_instance_valid(obj):
		return
	if _pending_destroy.has(obj):
		return
	obj.visible = false
	_pending_destroy.append(obj)


## 释放上一帧登记的物件，并把它们从活动表里移除。
func flush_destroyed() -> void:
	if _pending_destroy.is_empty():
		return
	var destroying: Dictionary = {}
	for obj in _pending_destroy:
		if is_instance_valid(obj):
			destroying[obj.get_instance_id()] = true
			obj.queue_free()
	_pending_destroy.clear()
	if destroying.is_empty():
		return
	for i in range(_live.size() - 1, -1, -1):
		var note = _live[i]
		if not is_instance_valid(note) or destroying.has(note.get_instance_id()):
			_live.remove_at(i)


## 是否还有没判完的物件。
func has_unjudged() -> bool:
	for note in _live:
		if not is_instance_valid(note):
			continue
		if not note.is_judged():
			return true
	return false


## 清空一局的全部物件与调度状态。
func clear() -> void:
	for note in _live:
		if is_instance_valid(note):
			note.queue_free()
	_live.clear()
	_activation_queue.clear()
	_activation_index = 0
	_activation_sorted = true
	_pending_destroy.clear()
