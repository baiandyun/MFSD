extends Control
## 存 / 读档面板（RPG Maker 那套：左边一排存档格，右边动作按钮，动之前先问一句）。
##
## 【谁来托管它】两处，**面板自己不知道差别**：
##   * 游戏里 —— `pause_menu.tscn` 的 `SavePanel` 节点（侧边栏「保存游戏 / 加载游戏」开它）
##   * 标题画面 —— `main_menu.tscn` 的 `SavePanel` 节点（「继续游戏」开它，只给读档）
## 保存是**自给自足**的（直接问 `SaveManager.save_current()`），所以宿主只接一个信号
## `load_requested` —— 读档要换场景，那是宿主才知道的事。
##
## 【两种模式，按钮跟着换】
##   `Mode.SAVE` 标题「保存游戏」，右边 保存 / 删除 / 取消
##   `Mode.LOAD` 标题「读取游戏」，右边 读取 / 删除 / 取消
## 不搞「按钮永远都在、一半是灰的」那种 —— 灰按钮还得让玩家猜为什么灰。
##
## 【「取消」= 关面板返回上一级（用户 2026-11-04 要的）】
## 以前只有 Esc 能退出去，鼠标玩家在面板里是**没有出路**的（左下角没有任何返回）。
## 它和 Esc 走的是同一个 `close()`，所以两种模式都有 —— 存/读面板是同一个场景，
## 藏一半留一半反而让人以为存的那边坏了。位置按用户要求放在「删除」下面：
## 从上到下 读取/保存 → 删除 → 取消，「退出去」这一类统一压在最底下。
##
## 【删除是必须的（用户 2026-11-01 明确要）】RPG Maker 的存档界面没有删除，
## 但这边槽位少、试错多，不能删就只能覆盖。删除走**二次确认**，而且提示里
## 写清楚「删了就回不来」—— 这是唯一一个真正不可逆的操作。
##
## 【覆盖也要问】存到一个已经有档的格子 = 覆盖，同样先问一句。
## 反向的规矩：**空槽直接存**，不问 —— 多一次确认只会让正常流程变烦。
##
## 【格子是现造的，不是场景里手摆的】6 个格子长得一模一样，在 .tscn 里复制 6 份
## 以后改一个字段要改 6 遍。`_build_rows()` 一次造完，改样式只改一个函数。
## ⚠️ 想改格子高度 / 缩略图大小，改这里和 `_build_rows()` 里的常量，
## **不要回场景里调 offset** —— 那些 offset 是代码算的。

## 读档请求。宿主（`pause_menu` / `main_menu`）接到后自己换场景。
signal load_requested(slot: int)
## 面板收起来了（读完档不算 —— 那时场景已经在换了）。
signal closed

## 存档层的脚本 —— **只借它的常量和静态函数**（槽位数、时间格式化）。
## 实例那一半走 autoload `SaveManager`（读写盘、问宿主要状态）。
## 分开是因为「静态函数通过实例调」在 GDScript 里是允许但不推荐的写法。
const SM := preload("res://scripts/save_manager.gd")

enum Mode {
	SAVE,   ## 存：标题「保存游戏」，按钮 保存 / 删除
	LOAD,   ## 读：标题「读取游戏」，按钮 读取 / 删除
}

## 「确定吗」那一下要执行什么。`NONE` = 没在问。
enum Ask { NONE, OVERWRITE, DELETE, LOAD }

## 格子高度 / 缩略图尺寸（设计像素）。**两处一起改**的话缩略图要等比缩放 ——
## 缩略图是 96×54（16:9），格子比它高就上下居中。
const ROW_H := 64.0
const THUMB_W := 96.0
const THUMB_H := 54.0

## 选中框（那个白圈）。**画在格子自己身上**，不画在 Button 的样式里 ——
## Button 的 normal/hover 是 gal_theme 给的，动它会影响整个工程的按钮。
const SEL_ALPHA := 0.14

@onready var _title: Label = $Window/Body/Title
@onready var _list: VBoxContainer = $Window/Body/Main/List
@onready var _save_button: Button = $Window/Body/Main/Actions/Save
@onready var _load_button: Button = $Window/Body/Main/Actions/Load
@onready var _delete_button: Button = $Window/Body/Main/Actions/Delete
@onready var _cancel_button: Button = $Window/Body/Main/Actions/Cancel
@onready var _confirm: Panel = $Confirm
@onready var _prompt: Label = $Confirm/Box/Prompt
@onready var _yes: Button = $Confirm/Box/ButtonFrame/Row/Yes
@onready var _no: Button = $Confirm/Box/ButtonFrame/Row/No

var _mode: int = Mode.SAVE
## 从游戏里打开时要提醒「读档会丢掉当前进度」；从标题画面打开时不用（没进度可丢）。
var _warn_load := false
## 当前选中的槽位（1 起）。
var _selected := 1
var _ask_kind: int = Ask.NONE
## 每个格子的零件，下标 = 槽位号 - 1。
var _rows: Array[Button] = []
var _sels: Array[Panel] = []
var _thumbs: Array[TextureRect] = []
var _captions: Array[Label] = []
var _previews: Array[Label] = []
## 最近一次 `list_saves()` 的结果，`_update_actions()` 靠它判空 / 非空，
## 免得点一下按钮再重读一遍盘。
var _metas: Array[Dictionary] = []


func _ready() -> void:
	visible = false
	_build_rows()
	_save_button.pressed.connect(_on_save_pressed)
	_load_button.pressed.connect(_on_load_pressed)
	_delete_button.pressed.connect(_on_delete_pressed)
	_cancel_button.pressed.connect(_on_cancel_pressed)
	_yes.pressed.connect(_on_yes_pressed)
	_no.pressed.connect(_on_no_pressed)
	SaveManager.changed.connect(_on_saves_changed)


# ===========================================================================
#  开 / 关
# ===========================================================================

## 打开。`warn_load` = 读档前要不要提醒「会丢进度」（游戏里 true、标题画面 false）。
func open(mode: int = Mode.SAVE, warn_load: bool = false) -> void:
	_mode = mode
	_warn_load = warn_load
	_ask_kind = Ask.NONE
	_confirm.visible = false
	_title.text = "保存游戏" if mode == Mode.SAVE else "读取游戏"
	_save_button.visible = mode == Mode.SAVE
	_load_button.visible = mode == Mode.LOAD
	# 默认选中**最近存过的那个格子**，没有就选第一个有档的，再没有就选 1 ——
	# 「继续游戏」进来的人要的就是上一次，不该让他先手动点一下。
	_selected = _default_slot()
	visible = true
	refresh()


func close() -> void:
	if not visible:
		return
	visible = false
	_ask_kind = Ask.NONE
	_confirm.visible = false
	closed.emit()


func is_open() -> bool:
	return visible


## Esc 的唯一入口。**确认框立着时 Esc = 否**（只收掉那一层），否则关面板。
## 宿主（`pause_menu` / `main_menu`）收到 Esc 先问这一句，返回 true 就别再往下传。
func handle_cancel() -> bool:
	if not visible:
		return false
	if _ask_kind != Ask.NONE:
		_dismiss_ask()
	else:
		close()
	return true


# ===========================================================================
#  刷新
# ===========================================================================

## 重读全部槽位并重画。存 / 删之后都要喊一次（`SaveManager.changed` 也会代劳）。
func refresh() -> void:
	_metas = SaveManager.list_saves()
	for i in range(_metas.size()):
		_paint_row(i, _metas[i])
	_update_actions()


func _paint_row(i: int, meta: Dictionary) -> void:
	var empty: bool = bool(meta.get("empty", true))
	_sels[i].visible = (i + 1 == _selected)
	if empty:
		_thumbs[i].texture = null
		_captions[i].text = "存档 %d    —— 空 ——" % (i + 1)
		_previews[i].text = ""
		return
	_thumbs[i].texture = SaveManager.thumb_texture(i + 1)
	_captions[i].text = "存档 %d    %s    游玩 %s" % [
		i + 1,
		SM.format_time(int(meta.get("saved_at", 0))),
		SM.format_playtime(float(meta.get("playtime", 0.0)))]
	var speaker: String = str(meta.get("speaker", ""))
	var body: String = str(meta.get("body", ""))
	_previews[i].text = body if speaker.is_empty() else "%s：%s" % [speaker, body]


func _update_actions() -> void:
	var has: bool = not bool(_metas[_selected - 1].get("empty", true))
	# 保存要看「现在是不是在正文里」—— 标题画面的面板没有 source，存不了。
	_save_button.disabled = not SaveManager.can_save()
	_load_button.disabled = not has
	_delete_button.disabled = not has


## 「读档」按钮：连按钮本身都要跟着灰 —— 存档删光之后它不该还亮着。
func _on_saves_changed() -> void:
	if visible:
		refresh()


# ===========================================================================
#  格子
# ===========================================================================

## 造槽位格子。一个格子 = `Button`（接点击）+ 三个子节点（选中框 / 缩略图 / 两行字）。
## ⚠️ 子节点**必须 `mouse_filter = IGNORE`**，否则它们会把点击吞掉，格子点不动。
func _build_rows() -> void:
	for i in range(SM.SLOT_COUNT):
		var slot: int = i + 1

		var row := Button.new()
		row.name = "Slot%d" % slot
		row.custom_minimum_size = Vector2(0.0, ROW_H)
		row.focus_mode = Control.FOCUS_NONE
		row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		row.pressed.connect(_on_row_pressed.bind(slot))
		_list.add_child(row)

		var sel := Panel.new()
		sel.name = "Sel"
		sel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		sel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		sel.visible = false
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(1.0, 1.0, 1.0, SEL_ALPHA)
		sb.border_color = Color(1.0, 1.0, 1.0, 0.85)
		sb.set_border_width_all(2)
		sb.set_corner_radius_all(8)
		sel.add_theme_stylebox_override("panel", sb)
		row.add_child(sel)

		var thumb := TextureRect.new()
		thumb.name = "Thumb"
		thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		# ⚠️ 缩略图是**插画**，项目默认的 Nearest 会出锯齿（同立绘那条规矩）。
		thumb.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		thumb.offset_left = 8.0
		thumb.offset_top = (ROW_H - THUMB_H) * 0.5
		thumb.offset_right = 8.0 + THUMB_W
		thumb.offset_bottom = thumb.offset_top + THUMB_H
		row.add_child(thumb)

		var caption := Label.new()
		caption.name = "Caption"
		caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
		caption.add_theme_font_size_override("font_size", 20)
		caption.offset_left = THUMB_W + 22.0
		caption.offset_top = 6.0
		caption.offset_right = 2000.0
		caption.offset_bottom = 30.0
		row.add_child(caption)

		var preview := Label.new()
		preview.name = "Preview"
		preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
		preview.add_theme_font_size_override("font_size", 16)
		preview.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0, 0.62))
		preview.clip_text = true
		preview.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		preview.offset_left = THUMB_W + 22.0
		preview.offset_top = 32.0
		preview.offset_right = 2000.0
		preview.offset_bottom = 56.0
		row.add_child(preview)

		_rows.append(row)
		_sels.append(sel)
		_thumbs.append(thumb)
		_captions.append(caption)
		_previews.append(preview)


## 标签文字的右边界是 `2000`（写死一个大数）—— 格子在 VBox 里是**撑满宽度**的，
## 但 Label 不会自动跟着父节点变宽（它们不是容器），所以要么每帧算一次，
## 要么写一个大到永远够用的值。`clip_text` 会把它裁在格子右边，所以溢出不可见。
func _on_row_pressed(slot: int) -> void:
	if slot == _selected:
		return
	_selected = slot
	refresh()


## 打开时选哪一格：最近的 > 第一个有档的 > 1。
## ⚠️ 「最近的」不能省 —— 「继续游戏」从标题画面进来，玩家想接着的是**最后玩的那一档**，
## 而槽位号小的不代表时间近（可以存 3 号、再存 1 号）。
func _default_slot() -> int:
	var latest := SaveManager.latest_slot()
	if latest > 0:
		return latest
	for i in range(1, SM.SLOT_COUNT + 1):
		if SaveManager.has_save(i):
			return i
	return 1


# ===========================================================================
#  动作
# ===========================================================================

func _on_save_pressed() -> void:
	if bool(_metas[_selected - 1].get("empty", true)):
		_do_save()
		return
	# 覆盖 = 抹掉一份已有的进度，和删除一样该问一句。
	_ask(Ask.OVERWRITE, "存档 %d 已经有进度了。\n要覆盖它吗？" % _selected)


func _on_load_pressed() -> void:
	if _warn_load:
		_ask(Ask.LOAD, "读取存档会丢掉当前进度。\n要继续吗？")
		return
	_do_load()


## 「取消」= 返回上一级。和 Esc 走的是**同一个** `close()`（`handle_cancel()` 那条），
## 所以两条路不可能长得不一样：都是「面板收起来 + 发 `closed`」，不碰存档也不碰场景。
## ⚠️ **确认框立着的时候点不到它**（确认框是覆盖整个面板的一层），
##    那时候想反悔点「否」，语义也一样是「只收掉这一层」。
func _on_cancel_pressed() -> void:
	close()


func _on_delete_pressed() -> void:
	if bool(_metas[_selected - 1].get("empty", true)):
		return
	_ask(Ask.DELETE, "确定要删除存档 %d 吗？\n删掉就找不回来了" % _selected)


func _do_save() -> void:
	if SaveManager.save_current(_selected):
		# 存上了就关 —— 面板留着的话玩家会以为还得再点一下什么。
		refresh()
		close()


func _do_load() -> void:
	var slot := _selected
	if not SaveManager.has_save(slot):
		return
	SaveManager.request_load(slot)
	# 不调 `close()`：那会发 `closed`，而宿主正是要换场景的人，收尾交给他。
	visible = false
	load_requested.emit(slot)


func _do_delete() -> void:
	SaveManager.erase(_selected)
	# `SaveManager.changed` 会回来触发 `refresh()`，这里不用重复。


# ===========================================================================
#  确认框
# ===========================================================================

func _ask(kind: int, text: String) -> void:
	_ask_kind = kind
	_prompt.text = text
	_confirm.visible = true


func _dismiss_ask() -> void:
	_ask_kind = Ask.NONE
	_confirm.visible = false


func _on_yes_pressed() -> void:
	var kind: int = _ask_kind
	_dismiss_ask()
	match kind:
		Ask.OVERWRITE:
			_do_save()
		Ask.DELETE:
			_do_delete()
		Ask.LOAD:
			_do_load()


func _on_no_pressed() -> void:
	_dismiss_ask()
