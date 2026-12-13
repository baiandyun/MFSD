extends Control
## 剧情里的「文件管理器」：在灰黑面板里浏览 `res://Background_resource` 下的
## `con_files` / `ex_files`，根目录显示成 `System`。
##
## 三种页面（同一节点内部切换，不外跳）：
##   · LIST    —— 路径 + 文件/文件夹列表（点文件夹进下一层，点文件打开）
##   · VIEWER  —— `.txt` 只读文本（可滚动）/ `.jpg` 图片（铺满区域、超出裁掉）
##   · MESSAGE —— `.zip` / `.dll` / `.bat` 打不开时的那套台词 + `go back in 3.0s / 3.0s`
##
## ⚠️ 根节点的 `mouse_filter` 是 **STOP**：这个界面是给玩家点的，
##    空白处也不能漏成「点击翻页」把剧情推走。
## ⚠️ 文件只能**看**不能改 —— `FileAccess.READ` 打开，页面上没有任何编辑入口。
## ⚠️ 计时在 `_process(delta)` 里：Esc 侧边栏一 `get_tree().paused`，
##    这里的倒计时跟着停（默认 process_mode 继承暂停）。

## 根目录对外显示的名字（不是真实路径）。
const ROOT_LABEL := "System"
## 真实根目录。虚拟根只露下面这两个文件夹，别的（audio/cg/…）不进界面。
const ROOT_DIR := "res://Background_resource"
const ROOTS: Array[String] = ["con_files", "ex_files"]

## 消息页第二句的倒计时：固定 3 秒。
const GO_BACK_SEC := 3.0

## 在这个界面里待够这么久，右下角才冒出 `quit`（只在列表页显示）。
## 按钮是**纯鼠标**的：不绑任何键，`quit_requested` 由导演接走。
##
## 【两段式】第一次点 `quit` **不真走**：在它左边立出
## 「Are you sure? / confirm / cancel」（用户 2026-11-10 要求）。
## `confirm` 才发 `quit_requested`；`cancel` 只把这一行收掉，界面留在原地。
const QUIT_AFTER_SEC := 60.0

## 确认行立起来时 `quit` 压到多暗（用户 2026-11-10：「让 quit 淡化」）。
## 用 `modulate.a` 而不是 `disabled` —— `disabled` 会套主题的置灰样式，
## 和这一排的其余按钮不是一个观感；这里只要「不再抢眼」。
const QUIT_DIM_ALPHA := 0.35
## 压暗 / 亮回来的过渡时长（秒）。短一点，别让人等。
const QUIT_DIM_SEC := 0.12

## 玩家点了 `quit`。导演负责关界面 + 换背景，这里只报信。
signal quit_requested

## 玩家进了一个文件夹（`rel` 是相对 `res://Background_resource` 的路径）。
## 剧本用 `@files waitdir <名字>` 等这个信号 —— 「打开 final_record 之后才说话」。
signal dir_entered(rel: String)

## `.zip` / `.dll` / 其它不认识的扩展名。
const UNOPENABLE_TEXT := "we cannot find any way to open this type of file."
const UNOPENABLE_WAIT := 3.0

## `.bat` 的默认台词（de_Ain / GZ / EY / Lisa 都走这条）。
const BAT_DEFAULT: Dictionary = {
	"text": "this file seems unable to be opened right now, please try again later.",
	"wait": 3.0,
}

## 特殊 `.bat` 的专属台词。键一律**小写文件名**。
const BAT_OVERRIDES: Dictionary = {
	"de_aur.bat": {
		"text": "the file is corrupted internally. we recommend that you repair or delete it.",
		"wait": 4.0,
	},
	"de_malkuth.bat": {
		"text": "the internal information of this file seems to have been lost,\n"
				+ "we recommend that you restore or delete it in the system.",
		"wait": 5.0,
	},
	"de_soph.bat": {
		"text": "this file cannot be executed because it has been opened elsewhere.",
		"wait": 4.0,
	},
}

enum Page { LIST, VIEWER, MESSAGE }

@onready var _path_label: Label = $Pane/Path
@onready var _list: VBoxContainer = $Pane/ListScroll/List
@onready var _list_scroll: ScrollContainer = $Pane/ListScroll
@onready var _viewer: Control = $Pane/Viewer
@onready var _text_box: RichTextLabel = $Pane/Viewer/TextBox
@onready var _image: TextureRect = $Pane/Viewer/Image
@onready var _msg: Control = $Pane/Message
@onready var _msg_main: Label = $Pane/Message/Msg
@onready var _msg_go: Label = $Pane/Message/Go
@onready var _quit: Button = $Pane/Quit
## 点 `quit` 之后立起来的那一行「Are you sure? / confirm / cancel」。
## 平时 hidden；`_hide_ask()` 是唯一的收起入口。
@onready var _ask: Control = $Pane/Ask
@onready var _confirm: Button = $Pane/Ask/Confirm
@onready var _cancel: Button = $Pane/Ask/Cancel

## 当前目录，**相对 `ROOT_DIR`**；空串 = 虚拟根（只露 con_files / ex_files）。
var _cwd := ""

## 这次的虚拟根。`open()` 可以传别的（剧本 `@files open roots=logs`），
## 不传就还是 `ROOTS`（con_files / ex_files）—— 老剧本的行为不变。
var _roots: Array[String] = ROOTS
var _page: Page = Page.LIST

## 消息页计时：`_msg_phase` 0 = 等第一句，1 = 正在倒计时。
var _msg_timer := 0.0
var _msg_phase := 0

## 界面开着期间一直在攒的停留时间，以及「攒够了」的锁存位。
## 锁存位一旦为真就不再回落：回到列表页时按钮要重新亮出来（内部页只是暂隐）。
var _idle := 0.0
var _quit_shown := false

## `quit` 这次打开允不允许出现。`@files open quit=off` 进来时是 false，
## 等剧本喊 `@files allowquit` 才翻回 true（见 `set_quit_allowed`）。
## 停留时间照常攒着 —— 所以「允许」那一刻如果早就过 60s，`quit` 会立刻出来。
var _quit_allowed := true

## 剧本的文本框压在界面上时，把界面里的按钮和「吃点击」的兜底都关掉，
## 否则玩家点一下不但不翻页，还会顺手点开一个文件（见 `set_input_locked`）。
var _lock_input := false

## `quit` 压暗 / 亮回来的动画。重复开合时先 kill 旧的，免得两条 tween 打架。
var _quit_tween: Tween

var _font: Font


func _ready() -> void:
	visible = false
	set_process(false)
	_font = _path_label.get_theme_font("font")
	$Pane/Viewer/Back.pressed.connect(_back)
	_quit.pressed.connect(_on_quit_pressed)
	_confirm.pressed.connect(_on_confirm_pressed)
	_cancel.pressed.connect(_on_cancel_pressed)


# ===========================================================================
#  开关
# ===========================================================================

## 打开并回到根目录，停留计时从零开始。
## `allow_quit = false`（剧本里 `@files open quit=off`）= 这次先不给 `quit`。
## `roots` = 这次的虚拟根（剧本 `@files open roots=logs`，多个用逗号隔开）；
## 不传就还是 `ROOTS`。
func open(allow_quit: bool = true, roots: Array[String] = ROOTS) -> void:
	visible = true
	_cwd = ""
	_roots = roots
	_idle = 0.0
	_quit_shown = false
	_quit_allowed = allow_quit
	_quit.visible = false
	_hide_ask()
	set_process(true)
	_show_list()


func close() -> void:
	visible = false
	_quit_shown = false
	_quit.visible = false
	_hide_ask()
	set_process(false)


## 剧本里 `@files allowquit` —— 把「这次不许 quit」放开。
## **放开那一刻就亮出来**（2026-11-12 用户明确要求「quit 直接出现喵」）：
## 这条只在剧情**主动放行**时用，玩家这时候已经在文件界面里看完一段戏了，
## 再让他干等 60s 没有意义。没写过 `quit=off` 的老用法仍走 60s 停留计时。
func set_quit_allowed(on: bool) -> void:
	_quit_allowed = on
	if on:
		_quit_shown = true
	_refresh_quit()


## 界面被剧情文本框压住时调 true：列表按钮、返回键、quit 全部不吃鼠标，
## 兜底那层 `_unhandled_input` 也不再抢点击 —— 点击直接落到导演身上翻页。
## 解锁后按钮恢复成 STOP（Label 之类本来就不吃点击，不去碰它们）。
func set_input_locked(on: bool) -> void:
	_lock_input = on
	_apply_input_lock()


## 界面是不是正被剧情文本框压着（导演靠它决定「鼠标要不要放行去翻页」）。
func is_input_locked() -> bool:
	return _lock_input


## ⚠️ 必须**连根节点一起**改：根 Control 原本是 STOP，单击在 GUI 阶段就被它吃掉，
## 根本落不到导演的 `_unhandled_input` —— 文本框压在上面时点不动。
## 锁的时候整棵树 IGNORE；解锁时整棵树收回 STOP（此时点击本来就该被界面吃掉）。
func _apply_input_lock() -> void:
	var mf: Control.MouseFilter = (
			Control.MOUSE_FILTER_IGNORE if _lock_input else Control.MOUSE_FILTER_STOP)
	mouse_filter = mf
	_set_filter_recursive(self, mf)


func _set_filter_recursive(n: Node, mf: Control.MouseFilter) -> void:
	for c: Node in n.get_children():
		if c is Control:
			(c as Control).mouse_filter = mf
		_set_filter_recursive(c, mf)


func is_open() -> bool:
	return visible


## 当前目录的**末段名字**（小写，根目录是空串）。`@files waitdir final_record` 用它比对。
func cwd_name() -> String:
	return _cwd.get_file().to_lower()


## 第一次点 `quit`：立出确认行、把 `quit` 压暗，**不报信**。真正走是 `confirm`。
func _on_quit_pressed() -> void:
	_ask.visible = true
	_fade_quit(QUIT_DIM_ALPHA)


func _on_confirm_pressed() -> void:
	# 已经确定要走：只收确认行，**不把 quit 亮回来** —— 紧接着就是导演的
	# 黑场淡出，这时它再亮一下很扎眼。整块界面反正会被黑幕盖掉。
	_ask.visible = false
	quit_requested.emit()


func _on_cancel_pressed() -> void:
	_hide_ask()


## 收掉确认行 + 把 `quit` 恢复原亮度。`open` / `close` / 翻页时也走这里。
func _hide_ask() -> void:
	_ask.visible = false
	_fade_quit(1.0)


## `quit` 的亮度过渡。**不碰 `visible`** —— 藏起来是 `_refresh_quit()` 的事。
func _fade_quit(a: float) -> void:
	if _quit_tween and _quit_tween.is_valid():
		_quit_tween.kill()
	_quit_tween = create_tween()
	_quit_tween.tween_property(_quit, "modulate:a", a, QUIT_DIM_SEC)


## 兜底：界面开着的时候把漏到导演那层的鼠标事件吃掉。
## （正常情况下列表里的按钮和根节点 STOP 已经在 GUI 阶段消费掉了，
##   这层防的是「点空白处翻页把剧情推走」和滚轮意外翻页。）
func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	# 剧情文本框压在界面上：点击要漏给导演翻页，不能在这儿吃掉。
	if _lock_input:
		return
	if event is InputEventMouseButton:
		get_viewport().set_input_as_handled()


## `quit` 只在**列表页**露脸；进了文本 / 图片 / 消息页就藏起来，
## 回到列表再按锁存位亮回来。
func _refresh_quit() -> void:
	_quit.visible = visible and _quit_allowed and _quit_shown and _page == Page.LIST
	# `quit` 都藏起来了，确认行当然也不该留在屏幕上
	# （进文本 / 图片 / 消息页都会走这里）。
	if not _quit.visible:
		_hide_ask()


# ===========================================================================
#  列表页
# ===========================================================================

func _show_list() -> void:
	_page = Page.LIST
	_refresh_quit()
	_list_scroll.visible = true
	_viewer.visible = false
	_msg.visible = false
	_path_label.text = path_text(_cwd)
	_rebuild_list()


func _rebuild_list() -> void:
	for child: Node in _list.get_children():
		child.queue_free()

	# 非根目录第一项是 `..`，回上一级。
	if _cwd != "":
		_add_entry("<DIR> ..", _go_up)

	for e: Dictionary in entres_for(_cwd, _roots):
		# ⚠️ 别叫 `name` —— 那是 `Node.name`，GDScript 会报 shadow 警告。
		var nm: String = str(e["name"])
		var rel: String = str(e["rel"])
		if bool(e["dir"]):
			_add_entry("<DIR> " + nm, _enter_dir.bind(rel))
		else:
			_add_entry("      " + nm, _open_file.bind(rel))


func _add_entry(label_text: String, cb: Callable) -> void:
	var b := Button.new()
	b.text = label_text
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size = Vector2(0, 34)
	b.add_theme_font_override("font", _font)
	b.add_theme_font_size_override("font_size", 20)
	b.pressed.connect(cb)
	# 锁着的时候新建的按钮也得是「不吃点击」的 —— 消息页的倒计时会把界面
	# 自己翻回列表页（`_show_list()`），那条路径会绕过 `_apply_input_lock()`。
	if _lock_input:
		b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_list.add_child(b)


func _enter_dir(rel: String) -> void:
	_cwd = rel
	_show_list()
	dir_entered.emit(rel)
	_list_scroll.scroll_vertical = 0


func _go_up() -> void:
	_cwd = _cwd.get_base_dir()
	_show_list()
	_list_scroll.scroll_vertical = 0


## 点文件的唯一入口：按扩展名分派。
func _open_file(rel: String) -> void:
	match rel.get_extension().to_lower():
		"txt":
			_show_text(rel)
		"jpg", "jpeg", "png":
			_show_image(rel)
		"bat":
			var data: Dictionary = BAT_OVERRIDES.get(rel.get_file().to_lower(), BAT_DEFAULT)
			_show_message(str(data["text"]), float(data["wait"]))
		_:
			_show_message(UNOPENABLE_TEXT, UNOPENABLE_WAIT)


# ===========================================================================
#  查看页
# ===========================================================================

func _show_text(rel: String) -> void:
	_page = Page.VIEWER
	_refresh_quit()
	_list_scroll.visible = false
	_viewer.visible = true
	_msg.visible = false
	_path_label.text = path_text(rel)
	_text_box.visible = true
	_text_box.text = read_text(ROOT_DIR.path_join(rel))
	_text_box.scroll_to_line(0)
	_image.visible = false
	_image.texture = null


func _show_image(rel: String) -> void:
	_page = Page.VIEWER
	_refresh_quit()
	_list_scroll.visible = false
	_viewer.visible = true
	_msg.visible = false
	_path_label.text = path_text(rel)
	_text_box.visible = false
	_text_box.text = ""
	_image.visible = true
	_image.texture = load_texture(ROOT_DIR.path_join(rel))


## 查看页的返回：回到**文件所在的目录**（不是根目录）。
func _back() -> void:
	if _page == Page.VIEWER:
		_show_list()


# ===========================================================================
#  消息页（打不开的文件）
# ===========================================================================

func _show_message(text: String, wait_sec: float) -> void:
	_page = Page.MESSAGE
	_refresh_quit()
	_list_scroll.visible = false
	_viewer.visible = false
	_msg.visible = true
	_msg_main.text = text
	_msg_go.text = ""
	_msg_timer = wait_sec
	_msg_phase = 0
	set_process(true)


func _process(delta: float) -> void:
	if not visible:
		set_process(false)
		return

	# 停留计时：界面开着就一直攒（翻文件夹、看文本都算「待在里面」），
	# 攒够 60s 就把右下角的 quit 亮出来 —— 但只在列表页真显示。
	if not _quit_shown:
		_idle += delta
		if should_show_quit(_idle):
			_quit_shown = true
			_refresh_quit()

	if _page != Page.MESSAGE:
		return
	if _msg_phase == 0:
		_msg_timer -= delta
		if _msg_timer <= 0.0:
			_msg_phase = 1
			_msg_timer = GO_BACK_SEC
			_msg_go.text = go_back_text(GO_BACK_SEC, GO_BACK_SEC)
		return

	_msg_timer = maxf(_msg_timer - delta, 0.0)
	_msg_go.text = go_back_text(_msg_timer, GO_BACK_SEC)
	if _msg_timer <= 0.0:
		_show_list()


# ===========================================================================
#  读目录 / 读文件
# ===========================================================================

## 当前目录里**玩家该看到的文件名**。
##
## ⚠️ 导出后 PCK 里图片只剩 `xxx.jpg.import`（导入侧配置），`DirAccess` 也只
## 列得出它 —— 按 `.import` 过滤会把图片**全部藏掉**。这里统一剥掉
## `.import` / `.remap` 还原成原文件名：界面显示正常，`load()` 也照样命中。
## 编辑器里真文件和 `.import` 并列，去重后同样只留一份。
static func _visible_files(abs_dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	var seen: Dictionary = {}
	for raw: String in DirAccess.get_files_at(abs_dir):
		var n: String = raw
		if n.ends_with(".import"):
			n = n.substr(0, n.length() - 7)
		elif n.ends_with(".remap"):
			n = n.substr(0, n.length() - 6)
		if seen.has(n):
			continue
		seen[n] = true
		out.append(n)
	return out


## 当前目录的条目。虚拟根只返回 `roots`（默认 `ROOTS` 两个文件夹）。
## 目录在前、文件在后，各自按名字排。
static func entres_for(rel: String, roots: Array[String] = ROOTS) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if rel == "":
		for n: String in roots:
			out.append({"name": n, "dir": true, "rel": n})
		return out

	var abs_dir: String = ROOT_DIR.path_join(rel)
	var dirs: PackedStringArray = DirAccess.get_directories_at(abs_dir)
	dirs.sort()
	for n: String in dirs:
		out.append({"name": n, "dir": true, "rel": rel.path_join(n)})

	var files: PackedStringArray = _visible_files(abs_dir)
	files.sort()
	for n: String in files:
		out.append({"name": n, "dir": false, "rel": rel.path_join(n)})
	return out


## `System` / `System / con_files` / `System / con_files / final_record`。
static func path_text(rel: String) -> String:
	if rel.is_empty():
		return ROOT_LABEL
	return ROOT_LABEL + " / " + rel.replace("/", " / ")


## `go back in 3.0s / 3.0s` —— 左边夹到 0，右边是开始时的总时长。
static func go_back_text(left: float, total: float) -> String:
	return "go back in %.1fs / %.1fs" % [maxf(left, 0.0), total]


## 停留够久了吗？（抽出来只是为了让单测钉住 60s 这个数。）
static func should_show_quit(idle_sec: float) -> bool:
	return idle_sec >= QUIT_AFTER_SEC


static func read_text(path: String) -> String:
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	return f.get_as_text()


## 优先用编辑器导入好的纹理；没导入成功的（新丢进来的图）直接用原图兜底。
static func load_texture(path: String) -> Texture2D:
	var tex: Texture2D = load(path) as Texture2D
	if tex != null:
		return tex
	var img: Image = Image.load_from_file(path)
	if img == null or img.is_empty():
		return null
	return ImageTexture.create_from_image(img)
