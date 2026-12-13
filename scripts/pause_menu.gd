extends Control
## 游戏中的左侧边栏（2026-11-01 用户要求）。
##
## 按 Esc 从左边滑出，从上到下：保存游戏 / 加载游戏 / 设置 / 退回主菜单 / 退回桌面。
## 版面：左 1/4（x 0→320）是**带些许透明的黑**，1/4 → 1/3（320→426.7）是一条渐变，
## 到 1/3 处完全消失。这几个数的换算见场景里 `Shade` 那张 GradientTexture2D 的 stops
## （0.75 就是 320/426.67，正好压在 1/4 上）。
##
## 【为什么它自己管暂停】它要把整个剧情冻住：打字机、`@wait`、快进、抖动 tween
## 全都挂在场景树上，`get_tree().paused = true` 一次全停。由此有三个连带条件：
##   1. 本节点 `process_mode = ALWAYS` —— 否则自己也冻住，按钮点不动、Esc 收不到；
##   2. `SceneFader` 也得是 ALWAYS —— 否则「退回主菜单」的黑场在暂停中跑不起来；
##   3. `story_director._wait()` 用的是 `create_timer(sec, false)` ——
##      SceneTreeTimer 默认 `process_always = true`，**无视暂停**，不改的话
##      菜单开着的时候 `@wait` 照样走完、剧情在背后继续推。
##
## 【谁来开、谁来关】开在导演那边（`story_director._unhandled_input` 的 ①''）；
## **关在自己这儿** —— 一暂停，导演那个（PAUSABLE 的）节点就收不到任何输入了，
## Esc 只能由这一层收。
##
## 【两步确认】「退回主菜单」「退回桌面」**不当场走**：先在选项下面立出
## 「确定要退出吗？/ 未保存的进度将消失 + 是 / 否」，点「是」才真的走，
## 点「否」只收掉那一块。⚠️ 这两条路都会丢进度，所以确认块是**默认藏着、
## 每次拉开都重置**（`_reset_confirm()`），别让它跟着上次的状态复活。
##
## 【哪些是空壳】「设置」暂时不接逻辑（用户 2026-11-01：先做效果）。
## 「保存游戏」按 `SaveManager.can_save()` 自动置灰 —— 3D 关里没有正文快照
## （`story_director` 退出时 `clear_source()` 了），存了也读不回来，所以按钮
## 暗下去、点不动。「加载游戏」按有没有存档自动置灰 —— 和主菜单「继续游戏」
## 同一个规矩。
##
## ⚠️ 本节点是**可选**的：从 `story.tscn` 里删掉它，导演那边会退回「Esc 直接回主菜单」
## 的老行为（见 `story_director._unhandled_input`），不会变成「Esc 没反应」。

## 点「退回主菜单」。**谁去换场景不在这儿决定** —— 这里只管自己收干净（关面板、
## 解暂停），换场景那一路是导演的事（它手里才有 `_goto_menu()` 和状态机）。
signal menu_requested
## 点「退回桌面」。
signal quit_requested
## 在读档面板里选了一个存档。**同样是「想要的意图」**，换场景是导演的事。
signal load_requested(slot: int)
## 面板收起来了（正常关 / `hide_now()` 都发）。
## 给「自己不在暂停中处理输入」的场景用 —— 3D 关靠它把鼠标重新捕获。
signal closed

## 存 / 读档面板（`scenes/save_panel.tscn`）。**可选** —— 场景里没有它就是 null，
## 那「保存游戏 / 加载游戏」就退回空壳（点了没反应），别的功能不受影响。
const SavePanelScript := preload("res://scripts/save_panel.gd")
## 设置面板（`settings_panel.tscn`）。和主菜单共用同一份；这里只负责开 + 收 Esc。
const SettingsPanelScript := preload("res://scripts/settings_panel.gd")

## 滑入距离 = 画布宽的 1/4（1280 / 4 = 320）。滑完之后面板右缘停在左 1/4，
## 渐变那段（320→426.7）正好接着它。
const SLIDE_DIST := 320.0
## 外面那个**白框**比五个按钮各外扩多少像素（用户要的是「一个框框住整列」，
## 不是每个按钮一个框）。框的位置由 `_fit_frame()` 现算，不写死在场景里 ——
## 改字号 / 按钮高 / 间距都不用回来调场景里的那四个 offset。
const FRAME_PAD := 10.0
const OPEN_TIME := 0.18
const CLOSE_TIME := 0.15

## 「确定要退出吗？」后面要执行哪件事。**点「是」之前一个都不许真走** ——
## 退回主菜单会丢进度，退回桌面更是直接杀掉进程。
enum Pending { NONE, MENU, QUIT }

@onready var _slide: Control = $Slide
@onready var _menu: VBoxContainer = $Slide/Menu
@onready var _frame: Panel = $Slide/Frame
@onready var _load_button: Button = $Slide/Menu/LoadGame
@onready var _menu_button: Button = $Slide/Menu/BackToMenu
@onready var _quit_button: Button = $Slide/Menu/QuitGame
## 选项下面那一块「确定要退出吗？/ 未保存的进度将消失 + 是 / 否」。
## 平时 hidden，点「退回主菜单」或「退回桌面」时才立起来（见 `_ask()`）。
@onready var _confirm: VBoxContainer = $Slide/Confirm
@onready var _yes_button: Button = $Slide/Confirm/ButtonFrame/Row/Yes
@onready var _no_button: Button = $Slide/Confirm/ButtonFrame/Row/No
@onready var _save_game_button: Button = $Slide/Menu/SaveGame
@onready var _settings_button: Button = $Slide/Menu/Settings
## 存 / 读档面板。**可选**（见 `SavePanelScript` 那段注释）。
@onready var _save_panel: SavePanelScript = get_node_or_null("SavePanel") as SavePanelScript
## 设置面板。**可选**，同上。
@onready var _settings_panel: SettingsPanelScript = \
		get_node_or_null("SettingsPanel") as SettingsPanelScript

## 面板是不是「开着」（**动画期间也算**）。`visible` 在关闭动画跑完前还是 true，
## 所以判开合一律看这个，别看 `visible`。
var _open := false
var _tween: Tween
## 「是」要执行的去向。`NONE` = 还没问过 / 已经答过。
var _pending: int = Pending.NONE


func _ready() -> void:
	visible = false
	_menu_button.pressed.connect(_on_back_to_menu_pressed)
	_quit_button.pressed.connect(_on_quit_pressed)
	_yes_button.pressed.connect(_on_yes_pressed)
	_no_button.pressed.connect(_on_no_pressed)
	# 保存游戏 / 加载游戏 → 同一个面板，两种模式（2026-11-01 做的存档系统）。
	# **设置仍旧是空壳**（用户：其余先不动）。
	_save_game_button.pressed.connect(_on_save_game_pressed)
	_load_button.pressed.connect(_on_load_game_pressed)
	_settings_button.pressed.connect(_on_settings_pressed)
	if _save_panel:
		_save_panel.load_requested.connect(func(slot: int) -> void: load_requested.emit(slot))
	# ⚠️ 存 / 删都要让「加载游戏」当场改状态：侧边栏是**开着的时候**存的档，
	# 只在 `open()` 里刷一次的话，第一次存完回到菜单，按钮还是灰的（得关掉再开）。
	SaveManager.changed.connect(refresh)
	refresh()
	# 白框跟着按钮列走。`resized` 而不是只在 _ready 里算一次 —— `_ready()` 那一刻
	# 容器还没排完版（`_menu.size` 是 0），排完才会发这个信号。
	_menu.resized.connect(_fit_frame)
	_fit_frame()


## 打开。**幂等** —— 已经开着就什么都不做（连按两下 Esc 不该重播动画）。
func open() -> void:
	if _open:
		return
	_open = true
	refresh()
	# 每次拉开都从「没问过」开始 —— 上次残留的确认块不该跟着弹出来。
	_reset_confirm()
	# 存档 / 设置面板同理：上次关侧边栏时它可能还开着（比如玩家按 Esc 连走了两层）。
	if _save_panel:
		_save_panel.close()
	if _settings_panel:
		_settings_panel.close()
	_kill_tween()
	visible = true
	_slide.position.x = -SLIDE_DIST
	_slide.modulate.a = 0.0
	_tween = create_tween().set_parallel(true)
	_tween.tween_property(_slide, "position:x", 0.0, OPEN_TIME) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_property(_slide, "modulate:a", 1.0, OPEN_TIME) \
			.set_trans(Tween.TRANS_SINE)
	# ⚠️ 放在最后：上面那两行还没真开始跑（tween 下一帧才跑第一步），
	# 暂停与否不影响它们 —— 本节点是 ALWAYS，暂停中照样播。
	get_tree().paused = true


## 关闭。**立刻解暂停**，不等动画 —— 玩家已经做了决定，没有理由再冻 0.15 秒。
func close() -> void:
	if not _open:
		return
	_open = false
	_reset_confirm()
	if _save_panel:
		_save_panel.close()
	if _settings_panel:
		_settings_panel.close()
	get_tree().paused = false
	closed.emit()
	_kill_tween()
	_tween = create_tween().set_parallel(true)
	_tween.tween_property(_slide, "position:x", -SLIDE_DIST, CLOSE_TIME) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	_tween.tween_property(_slide, "modulate:a", 0.0, CLOSE_TIME)
	# 动画跑完才藏。中途被 open() 杀掉也无所谓 —— open() 会重新把 visible 立起来。
	_tween.chain().tween_callback(func() -> void: visible = _open)


func is_open() -> bool:
	return _open


## 刷新「保存 / 加载」两个按钮的可用状态。**问 `SaveManager` 而不是自己找文件** ——
## 存档有几个槽、放在哪、现在有没有正文可存，只有那一层知道。
##
## **「保存游戏」看 `can_save()`**：3D 关里没有正文快照（`story_director`
## 退出时 `clear_source()` 了），置灰、点不动（用户 2026-11-24 要求）。
func refresh() -> void:
	var can_store: bool = SaveManager.can_save()
	_save_game_button.disabled = not can_store
	_save_game_button.mouse_default_cursor_shape = \
			Control.CURSOR_POINTING_HAND if can_store else Control.CURSOR_ARROW

	var has_save: bool = SaveManager.any_save()
	_load_button.disabled = not has_save
	_load_button.mouse_default_cursor_shape = \
			Control.CURSOR_POINTING_HAND if has_save else Control.CURSOR_ARROW


## Esc 关面板。⚠️ 只在本节点**开着**时接管 —— 不开着的时候 Esc 该由导演接（开面板）。
## 鼠标点击到不了这里（全屏 `Catcher` 只是吞掉，不关面板）：用户没要求「点外面关」。
##
## 分三层，**从里往外收**：
##   1. 存档面板开着 → 先交给它（它自己还有一层确认框，Esc 也是先收那一层）
##   2. 退出确认块立着 → Esc = **否定**（只收掉那一块，面板留着）——
##      和「否」按钮一个意思：人到这一步想的是「算了」，不是「那我把整个菜单也关了」
##   3. 否则 → 关侧边栏
func _unhandled_input(event: InputEvent) -> void:
	if not _open:
		return
	if event.is_action_pressed("ui_cancel"):
		# 从里往外收：设置面板（最上层）→ 存档面板 → 退出确认块 → 侧边栏本身。
		if _settings_panel and _settings_panel.handle_cancel():
			pass
		elif _save_panel and _save_panel.handle_cancel():
			pass
		elif _confirm.visible:
			_on_no_pressed()
		else:
			close()
		get_viewport().set_input_as_handled()


## 「保存游戏」→ 存档面板的存模式。面板自己完成保存（`SaveManager.save_current()`），
## 这边不用知道正文状态长什么样。
func _on_save_game_pressed() -> void:
	# 按钮置灰时本来点不到，这里再挡一次是防「程序里直接调」。
	if not SaveManager.can_save():
		return
	if _save_panel:
		_save_panel.open(SavePanelScript.Mode.SAVE)


## 「加载游戏」→ 存档面板的读模式。`warn_load = true`：游戏里读档会丢掉当前进度，要问一句。
func _on_load_game_pressed() -> void:
	if _save_panel:
		_save_panel.open(SavePanelScript.Mode.LOAD, true)


## 「设置」→ 设置面板。整棵树已经因为侧边栏而暂停，面板自己（ALWAYS）照常能点。
func _on_settings_pressed() -> void:
	if _settings_panel:
		_settings_panel.open()


## 「退回主菜单」/「退回桌面」都不当场走，先问一句（用户 2026-11-01 要求）。
func _on_back_to_menu_pressed() -> void:
	_ask(Pending.MENU)


func _on_quit_pressed() -> void:
	_ask(Pending.QUIT)


## 立起确认块。**只记去向，什么都不执行** —— 真正的动作在 `_on_yes_pressed()`。
func _ask(what: int) -> void:
	_pending = what
	_confirm.visible = true


## 「是」= 照 `_pending` 真的走。顺序：先把自己收干净（关面板 + 解暂停），再发信号 ——
## 导演收到 `menu_requested` 会立刻起黑场换场景，那时这边已经不该再持有任何状态。
func _on_yes_pressed() -> void:
	if _pending == Pending.NONE:
		return
	var what: int = _pending
	_reset_confirm()
	hide_now()
	if what == Pending.MENU:
		menu_requested.emit()
	else:
		quit_requested.emit()


## 「否」= 只收掉确认块，侧边栏和暂停都留着（玩家可能只是想改点别的）。
func _on_no_pressed() -> void:
	_reset_confirm()


func _reset_confirm() -> void:
	_pending = Pending.NONE
	_confirm.visible = false


## 「要走」的收尾：关面板 + 解暂停，**不留动画**（下一步就是黑场换场景/退出进程，
## 再播 0.15 秒的收起动画只会和黑场打架）。
##
## 公开的：读档那条路（`story_director._on_load_requested()`）也要用它 ——
## 那是**换场景**而不是关菜单，但同样不能带着暂停和动画走。
func hide_now() -> void:
	var was_open: bool = _open
	_open = false
	_reset_confirm()
	if _save_panel:
		_save_panel.visible = false
	if _settings_panel:
		# 走 close() 而不是直接藏：它要在关的时候把设置落一次盘。
		_settings_panel.close()
	get_tree().paused = false
	_kill_tween()
	visible = false
	if was_open:
		closed.emit()


## 让外面那一个白框正好框住五个按钮（各边留 `FRAME_PAD`）。
## ⚠️ 框是 `Slide` 的**前面的兄弟**（画在按钮下面），所以这里只管位置和大小，
## 不能改成容器去包 VBox —— 那样按钮路径全变，而且容器会把框撑成整块高度。
func _fit_frame() -> void:
	var pad := Vector2(FRAME_PAD, FRAME_PAD)
	# ⚠️ 高度取**内容的最小高**（`get_combined_minimum_size()`），不是 `_menu.size.y`。
	# `_menu` 只是 `Slide` 下一个普通 Control，它的 size 来自场景里写死的四个
	# offset —— 那是个上界，内容再矮它也不会自己收，框就会在「退回桌面」下面
	# 空出一大块。宽度仍旧用 `_menu.size.x`：选项列是定宽 240 的，
	# 分隔线的宽度也跟它走，框一收窄线就戳出去了。
	var used := _menu.get_combined_minimum_size()
	_frame.position = _menu.position - pad
	_frame.size = Vector2(_menu.size.x, used.y) + pad * 2.0


func _kill_tween() -> void:
	if _tween and _tween.is_valid():
		_tween.kill()
	_tween = null
