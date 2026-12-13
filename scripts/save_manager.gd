extends Node
## 存档中枢。注册为 autoload 单例 `SaveManager`（见 `project.godot` 的 `[autoload]`）。
##
## 【为什么要有这一层】「存档在哪、有几个槽、文件名怎么拼」现在**只有这一个地方**说。
## 以前 `main_menu.gd` 和 `pause_menu.gd` 各写了一份 `SAVE_PATH = "user://save.tres"` ——
## 两个地方各写一份的代价不是重复几行字，而是**改一边忘一边**：主菜单认为有档、
## 侧边栏认为没有，玩家就会看到一个亮着的「继续游戏」和一个灰着的「加载游戏」。
##
## 【存的是什么】一个槽 = 两个文件，都落在 `user://saves/`：
##   `save_01.json` —— 正文那边的状态快照（`story_director.to_save()`），**人能看懂**
##   `save_01.png`  —— 缩略图（480×270），从当前背景图缩出来
## 用 JSON 不用 `Resource`（.tres）是因为：存档是**玩家数据**，不是工程资源 ——
## 它不该进版本库、不该被编辑器导入、坏了要能用记事本看一眼。
## ⚠️ `user://` 不在资源系统里，**不会生成 `.import` 兄弟文件**，删了就是删了。
##
## 【为什么缩略图用背景图，不是截屏】截屏要「先把 UI 藏起来 → 等一帧 → 抓图」，
## 而存档是在暂停菜单里点的，藏/放之间只要错一帧就会把侧边栏拍进存档卡。
## 背景图是**那一刻的画面本身**，没有 UI、没有时序问题，而且 galgame 的存档卡
## 本来就该是「这一幕」，不是「连着对话框的截图」。
##
## 【谁能存】只有正文场景有权存 —— 它 `_ready()` 时把 `to_save` / 缩略图两个回调
## 交给这里（`set_source()`），离开场景时收回（`clear_source()`）。
## 这样面板（`save_panel.gd`）自己就能完成「保存」，**不用知道宿主是谁**：
## 在游戏里由暂停菜单托管、在标题画面由主菜单托管，面板一行都不用改。
##
## 【读档是「先记下、再换场景」】`request_load()` 只写一个 `_pending_slot`，
## 真正的恢复发生在新 `story.tscn` 的 `_ready()` 里（`story_director` 自己去取）。
## 因为读档要重建整个舞台，而**旧场景的节点在换场景那一刻就被 free 了**。

## 存档目录变了（存 / 删之后发）。面板和主菜单靠它刷新按钮状态。
signal changed

## 存档根目录。⚠️ 别写成 `res://` —— 那样在导出的游戏里是只读的。
const SAVE_DIR := "user://saves"

## 槽位数。RPG Maker 那种「一排格子」，这边先给 6 个（一章的长度用不了更多）。
## ⚠️ 改这个数**不用改别的**：面板的格子是照它现造的（`save_panel._build_rows()`）。
const SLOT_COUNT := 6

## 存档格式版本。以后给存档加字段时 +1，`read()` 会警告但还是照读。
const FORMAT := 1

## 缩略图尺寸（16:9，和设计分辨率同比例）。
const THUMB_W := 480
const THUMB_H := 270

## 回顾历史最多存多少条。全存的话一章跑完 JSON 会到几十 KB —— 面板只画最近几条，
## 存太多没意义，还会让存档文件大到没法用记事本看。
const HISTORY_CAP := 200

## 本次运行的游玩时长（秒）。主菜单点「新游戏」时归零，读档时**不**改 ——
## 它记的是「这一个存档从开新游戏到现在」，和存档里那份是同一个语义。
var _playtime := 0.0

## 待读的槽位。`0` = 没有。由 `request_load()` 写、`consume_pending_load()` 取。
var _pending_slot := 0

## 谁能提供「当前正文状态」。见 `set_source()`。
var _source_node: Node = null
var _snapshot_cb: Callable = Callable()
var _thumbnail_cb: Callable = Callable()


func _ready() -> void:
	# 目录不存在时 `FileAccess.open(..., WRITE)` 会直接失败，而且**不报错**——
	# 表现是「点了保存，什么都没发生」。所以在这儿先建好。
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)


func _process(delta: float) -> void:
	_playtime += delta


# ===========================================================================
#  路径 / 存在性
# ===========================================================================

## 槽位号合法吗。**所有对外接口都先过这一关** —— 越界的话拼出来的路径会
## 落到别人的文件上（`save_00.json` / `save_07.json`），删档时尤其危险。
static func valid_slot(slot: int) -> bool:
	return slot >= 1 and slot <= SLOT_COUNT


static func slot_path(slot: int) -> String:
	return "%s/save_%02d.json" % [SAVE_DIR, slot]


static func thumb_path(slot: int) -> String:
	return "%s/save_%02d.png" % [SAVE_DIR, slot]


func has_save(slot: int) -> bool:
	return valid_slot(slot) and FileAccess.file_exists(slot_path(slot))


## 有没有**任何一个**存档。主菜单的「继续游戏」和侧边栏的「加载游戏」都问它。
func any_save() -> bool:
	for i in range(1, SLOT_COUNT + 1):
		if has_save(i):
			return true
	return false


## 最近存档的槽位号；一个都没有返回 `0`。
func latest_slot() -> int:
	var best := 0
	var best_at := -1.0
	for i in range(1, SLOT_COUNT + 1):
		var d: Dictionary = read(i)
		if d.is_empty():
			continue
		# ⚠️ 用 float 比，别 `int()`：`saved_at` 是带小数的 unix 秒，
		# 同一秒内存两档的话取整之后相等，就会退化成「槽位号小的赢」。
		var t: float = float(d.get("saved_at", 0.0))
		if t > best_at:
			best_at = t
			best = i
	return best


# ===========================================================================
#  读 / 写 / 删
# ===========================================================================

## 读一个槽位的完整存档。空槽、文件坏了、格式不对都返回 `{}`（**不崩**）。
func read(slot: int) -> Dictionary:
	if not has_save(slot):
		return {}
	var f: FileAccess = FileAccess.open(slot_path(slot), FileAccess.READ)
	if f == null:
		push_warning("存档：打不开 %s（错误 %d）" % [slot_path(slot), FileAccess.get_open_error()])
		return {}
	var text: String = f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		push_warning("存档 %d 解析失败，当作空槽" % slot)
		return {}
	var d: Dictionary = parsed
	if int(d.get("format", 0)) != FORMAT:
		push_warning("存档 %d 是格式 v%s，当前是 v%d —— 照读，缺的键走默认"
				% [slot, str(d.get("format", "?")), FORMAT])
	return d


## 写一个槽位。`thumb` 可以是 null（那就只写 JSON）。
## **返回是否真的落盘了** —— 调用方（面板）靠它决定要不要关窗，
## 失败时还关窗的话玩家会以为存上了。
func write(slot: int, data: Dictionary, thumb: Image = null) -> bool:
	if not valid_slot(slot):
		push_error("存档：槽位 %d 越界（1~%d）" % [slot, SLOT_COUNT])
		return false
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)

	var d: Dictionary = data.duplicate(true)
	# 这三样**由这里写死**，不接受调用方传 —— 它们描述的是「存的那一刻」，
	# 让上层填的话迟早会出现「存档卡上的时间和文件对不上」。
	d["format"] = FORMAT
	d["saved_at"] = Time.get_unix_time_from_system()
	d["playtime"] = _playtime

	var f: FileAccess = FileAccess.open(slot_path(slot), FileAccess.WRITE)
	if f == null:
		push_error("存档：写不了 %s（错误 %d）" % [slot_path(slot), FileAccess.get_open_error()])
		return false
	# 缩进写 —— 存档是给人看的数据，压成一行以后想手改都难。
	f.store_string(JSON.stringify(d, "\t"))
	f.close()

	if thumb != null and not thumb.is_empty():
		var e: int = thumb.save_png(thumb_path(slot))
		if e != OK:
			push_warning("存档：缩略图没写进去（错误 %d），存档本身是好的" % e)
	elif FileAccess.file_exists(thumb_path(slot)):
		# 覆盖存档但这次没缩略图 —— 别留着上一张，那比没有更误导。
		DirAccess.remove_absolute(thumb_path(slot))

	changed.emit()
	return true


## 删一个槽位（JSON + 缩略图一起删）。空槽上调用是安全的。
func erase(slot: int) -> void:
	if not valid_slot(slot):
		return
	var had := false
	for p: String in [slot_path(slot), thumb_path(slot)]:
		if FileAccess.file_exists(p):
			var e: int = DirAccess.remove_absolute(p)
			if e != OK:
				push_warning("存档：删不掉 %s（错误 %d）" % [p, e])
			else:
				had = true
	if had:
		changed.emit()


## 读缩略图。没有 / 读不出来返回 null（面板显示空图，不崩）。
func thumb_texture(slot: int) -> Texture2D:
	if not has_save(slot):
		return null
	var p := thumb_path(slot)
	if not FileAccess.file_exists(p):
		return null
	var img := Image.new()
	if img.load(p) != OK:
		return null
	return ImageTexture.create_from_image(img)


# ===========================================================================
#  列表（给面板画格子用）
# ===========================================================================

## 六个槽位的摘要。**每次刷新都重读一遍盘** —— 6 个小文件，比维护缓存简单可靠。
func list_saves() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in range(1, SLOT_COUNT + 1):
		out.append(summary(i, read(i)))
	return out


## 完整存档 → 面板要的摘要。抽成静态纯函数是为了能单测（存档卡上写错字
## 不会崩，只会让玩家看着一排「空」）。
static func summary(slot: int, d: Dictionary) -> Dictionary:
	var line: Dictionary = d.get("line", {})
	return {
		"slot": slot,
		"empty": d.is_empty(),
		"saved_at": int(d.get("saved_at", 0)),
		"playtime": float(d.get("playtime", 0.0)),
		"speaker": str(line.get("speaker", "")),
		"body": str(line.get("body", "")),
	}


# ===========================================================================
#  正文那边交上来的「当前状态」
# ===========================================================================

## 正文场景 `_ready()` 时调。`node` 用来防串场景（见 `clear_source()`）。
func set_source(node: Node, snapshot: Callable, thumbnail: Callable) -> void:
	_source_node = node
	_snapshot_cb = snapshot
	_thumbnail_cb = thumbnail


## 正文场景 `_exit_tree()` 时调。
## ⚠️ **只在还是自己时才清**：换场景时新场景的 `_ready()`（set_source）和旧场景的
## `_exit_tree()` 谁先谁后是**没有保证**的，无条件清会把刚设好的那份抹掉。
func clear_source(node: Node) -> void:
	if _source_node != node:
		return
	_source_node = null
	_snapshot_cb = Callable()
	_thumbnail_cb = Callable()


## 现在能不能存（在正文里、而且那个场景还活着）。
func can_save() -> bool:
	return _source_node != null and is_instance_valid(_source_node) and _snapshot_cb.is_valid()


## 把「当前的正文状态」存进 `slot`。面板直接调它，不用经过任何宿主。
func save_current(slot: int) -> bool:
	if not can_save():
		push_warning("存档：不在正文里，没东西可存")
		return false
	var data: Dictionary = _snapshot_cb.call()
	var img: Image = null
	if _thumbnail_cb.is_valid():
		img = _thumbnail_cb.call()
	return write(slot, data, img)


# ===========================================================================
#  读档交接
# ===========================================================================

## 记下「等会儿要读这个档」。真正的恢复在新场景里做 —— 见文件头。
func request_load(slot: int) -> void:
	_pending_slot = slot if has_save(slot) else 0


## 取走待读槽位（取完清零，读一次只恢复一次）。
func consume_pending_load() -> int:
	var s := _pending_slot
	_pending_slot = 0
	return s


# ===========================================================================
#  游玩时长 / 时间显示
# ===========================================================================

func playtime() -> float:
	return _playtime


## 「新游戏」时调 —— 上一轮的时长不该算进新档。
func reset_playtime() -> void:
	_playtime = 0.0


## 「读档」时调 —— 接着那一档的时长往下算，不是从这次开机的 0 重新数。
func set_playtime(sec: float) -> void:
	_playtime = maxf(sec, 0.0)


## 秒 → `时:分:秒`。**不显示小数**：存档卡上 `00:12:34` 比 `753.42` 好认。
static func format_playtime(sec: float) -> String:
	var t: int = int(maxf(sec, 0.0))
	# 除的时候先转 float 再取整 —— `t / 3600` 两个 int 相除会触发 INTEGER_DIVISION 警告。
	return "%02d:%02d:%02d" % [int(t / 3600.0), int(t / 60.0) % 60, t % 60]


## unix 秒 → 本地时间 `年/月/日 时:分`。
## `get_unix_time_from_system()` 是 **UTC**，所以要加上本机时区偏移（单位是分钟）。
static func format_time(unix: int) -> String:
	if unix <= 0:
		return ""
	var bias: int = int(Time.get_time_zone_from_system().get("bias", 0))
	var d: Dictionary = Time.get_datetime_dict_from_unix_time(unix + bias * 60)
	return "%04d/%02d/%02d %02d:%02d" % [
		d.year, d.month, d.day, d.hour, d.minute]


## 把一张图裁成 `w:h` 再缩到 `w×h`（**先裁后缩**，直接压扁会把人脸拉变形）。
## 缩略图尺寸固定是 16:9，而背景图未必 —— 这条兜底就是为那个「未必」。
static func fit_image(src: Image, w: int, h: int) -> Image:
	if src == null:
		return null
	var img: Image = src.duplicate() as Image
	if img == null:
		return null
	var sw: int = img.get_width()
	var sh: int = img.get_height()
	if sw <= 0 or sh <= 0:
		return null
	var target: float = float(w) / float(h)
	var cw: int = sw
	var ch: int = sh
	if float(sw) / float(sh) > target:
		cw = int(round(float(sh) * target))
	else:
		ch = int(round(float(sw) / target))
	cw = clampi(cw, 1, sw)
	ch = clampi(ch, 1, sh)
	var x: int = int((sw - cw) / 2.0)
	var y: int = int((sh - ch) / 2.0)
	img = img.get_region(Rect2i(x, y, cw, ch))
	img.resize(w, h, Image.INTERPOLATE_BILINEAR)
	return img
