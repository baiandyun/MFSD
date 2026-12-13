extends CanvasLayer
## 场景切换的**黑场过渡**（淡出到黑 → 换场景 → 从黑淡入）。注册为 autoload 单例
## `SceneFader`。
##
## 为什么必须是 autoload：`change_scene_to_file()` 会把**当前场景整棵树**换掉，
## 挂在场景里的节点会跟着被 free —— 淡出刚做完，负责接着做淡入的那个协程就已经
## 死了。autoload 不在当前场景里，换场景动不到它，协程能一路跑到底。
##
## 遮挡层是一块铺满屏幕的黑 `ColorRect`：
##   * 平时 `visible = false` —— **不可见的 Control 收不到输入**，所以空闲时它
##     不挡玩家点击。这条很关键，忘了就等于整个游戏点不动。
##   * 过渡期间 `visible = true` + `mouse_filter = STOP` —— 顺手把过渡期间的点击
##     也吃掉，免得黑屏上乱点把剧情推过去。
##
## 用法（⚠️ **不要 await**）：
##     SceneFader.change_scene("res://scenes/story.tscn")
##
## `change_scene()` 是协程，但调用方**属于即将被换掉的场景** —— 一 await 就把自己
## 吊死在半路。直接调用即可：协程绑在本 autoload 上，没人 await 也会自己跑完。

@export var fade_out_time: float = 0.6
@export var fade_in_time: float = 0.6

## 淡入期间要「锁住操作」的节点所在的组。组里的节点只要实现了
## `set_control_locked(bool)` 就会被锁住 / 放开（见 `enter_scene()`）。
## 现在只有 3D 关的 `Player`（`water_walker.gd`）在这个组里。
const CONTROL_LOCK_GROUP := &"control_lock"

var _cover: ColorRect
var _busy := false


func _ready() -> void:
	layer = 100                                   # 压在一切之上（gal 的 Dialog 是 z_index 10）
	# ⚠️ 必须 ALWAYS：侧边栏（`pause_menu.gd`）会把整棵树 `paused`，
	# 而「退回主菜单」正是从那儿点的 —— 本 autoload 跟着暂停的话，黑场 tween 不会跑，
	# 玩家点完就卡在黑屏前一动不动。
	process_mode = Node.PROCESS_MODE_ALWAYS
	_cover = ColorRect.new()
	_cover.name = "Cover"
	_cover.color = Color(0.0, 0.0, 0.0, 0.0)
	_cover.mouse_filter = Control.MOUSE_FILTER_STOP
	_cover.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_cover.visible = false
	add_child(_cover)


## 过渡是否正在进行。过渡中再调 `change_scene()` 会被忽略。
func is_busy() -> bool:
	return _busy


## 淡到全黑。`duration < 0` 表示用默认的 `fade_out_time`。
func fade_out(duration: float = -1.0) -> void:
	await _fade_to(1.0, fade_out_time if duration < 0.0 else duration)


## 从全黑淡出（把画面露回来）。`duration < 0` 表示用默认的 `fade_in_time`。
func fade_in(duration: float = -1.0) -> void:
	await _fade_to(0.0, fade_in_time if duration < 0.0 else duration)


## 淡出 → 换场景 → 淡入。这就是「每次切场景都要的那套黑场过渡」。
func change_scene(path: String) -> void:
	if _busy:
		push_warning("SceneFader 正在过渡中，忽略对 %s 的切换请求" % path)
		return
	_busy = true

	await _fade_to(1.0, fade_out_time)

	var err: int = get_tree().change_scene_to_file(path)
	if err != OK:
		# 切场景失败会永远停在黑屏上，玩家会以为游戏死了 —— 把画面还回去。
		push_error("SceneFader: 切换场景失败 %s (err=%d)" % [path, err])
		await _fade_to(0.0, fade_in_time)
		_busy = false
		return

	# `change_scene_to_file()` 是**延迟**执行的：等两帧，一帧让新场景建出来，
	# 一帧让它真正画过。反正此刻全黑，多等一帧也看不出来。
	await get_tree().process_frame
	await get_tree().process_frame

	await _fade_to(0.0, fade_in_time)
	_busy = false


## 从**已经是全黑**的画面进入新场景：不再淡出（画面本来就是黑的），换场景后
## 直接淡入 `fade_in_sec` 秒。
##
## 和 `change_scene()` 的区别只有两处：
##   * 省掉开头那段淡出 —— 剧情里上一拍刚好停在黑屏上（`@title flash` 的结尾、
##     `@bg none` 之后之类），再淡一次黑等于白等 `fade_out_time` 秒；
##   * **淡入期间锁住操作**：`CONTROL_LOCK_GROUP` 组里实现了 `set_control_locked()`
##     的节点（3D 关的 Player）会被锁住，画面亮完之前按 WASD / 动鼠标不会先跑起来。
##
## `fade_in_sec < 0` 用默认的 `fade_in_time`。
##
## ⚠️ 和 `change_scene()` 一样：**调用方不要 await**（协程绑在本 autoload 上）。
func enter_scene(path: String, fade_in_sec: float = -1.0) -> void:
	if _busy:
		push_warning("SceneFader 正在过渡中，忽略对 %s 的切换请求" % path)
		return
	_busy = true
	# 画面本来就该是黑的；遮罩此刻立起来还能顺手吃掉黑屏上的点击。
	_cover.visible = true
	_cover.color = Color(0.0, 0.0, 0.0, 1.0)

	var err: int = get_tree().change_scene_to_file(path)
	if err != OK:
		push_error("SceneFader: 进入场景失败 %s (err=%d)" % [path, err])
		await _fade_to(0.0, fade_in_time)
		_busy = false
		return

	# `change_scene_to_file()` 是延迟执行的：**第一帧还没换过去**（此时去组里找
	# Player 会一个都找不到，锁了个空），第二帧新场景才真正在树里、画过。
	# 所以必须等满两帧再锁 —— 早一帧 = 淡入全程不锁（2026-11-24 实测踩到）。
	# 这两帧的代价是黑幕下最多 30ms 的自由，肉眼不可见。
	await get_tree().process_frame
	await get_tree().process_frame
	_set_control_locked(true)

	await _fade_to(0.0, fade_in_time if fade_in_sec < 0.0 else fade_in_sec)
	_set_control_locked(false)
	_busy = false


## 锁 / 放 `CONTROL_LOCK_GROUP` 组里的可控节点。
## 只认实现了 `set_control_locked()` 的节点 —— 场景里没这个组、或节点没这个方法，
## 都安静跳过（老场景副本不因为这个新机制而崩）。
func _set_control_locked(value: bool) -> void:
	for n: Node in get_tree().get_nodes_in_group(CONTROL_LOCK_GROUP):
		if n.has_method("set_control_locked"):
			n.set_control_locked(value)


## 把遮罩推到指定透明度。`alpha <= 0` 收尾时连 `visible` 一起关掉（让开输入）。
func _fade_to(alpha: float, duration: float) -> void:
	_cover.visible = true
	if duration <= 0.0:
		_cover.color.a = alpha
	else:
		var tw: Tween = create_tween()
		tw.tween_property(_cover, "color:a", alpha, duration)
		await tw.finished
	if alpha <= 0.0:
		_cover.visible = false
