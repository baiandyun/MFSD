extends CanvasLayer
## 正文流程驱动：**读剧本、跑指令、管唯一的点击入口**。
##
## 分工：`story_parser.gd` 把文本变成指令数组，`story_assets.gd` 把名字变成路径，
## `story_stage.gd` 管立绘怎么动 —— 这里只负责**按顺序把指令喂下去**，
## 以及决定「这一下点击算跳过、算翻页、还是该吃掉」。
##
## 【推进模型：三种停点，其余自动连播】
##   台词行 → 等打字完 + 等点击
##   `@click` → 等点击
##   `@wait`  → 等时间（期间点击被吃，保节奏）
##   其余指令**按顺序自动连播**，动画自己 `await` 完再走下一条。
## ⚠️ 唯一的例外：`@shake … wait=0` **不 await**，它和后面的指令并行跑
##   （「一边说一边抖」）。这种**后台动画**记在 `_busy` 里，抖完之前点击不翻页。
## 这条模型同时支持两种手感，由作者在剧本里选：
##   * 标准 galgame 感：不写 `@click`，画面变化自动跟着台词走
##   * road_test 的「点一下走一格」：静默拍后面补一个 `@click`
##
## 【为什么是「跑到停点就 return」的 `_pump()`，而不是长驻 `await 信号` 的协程】
## 长驻协程遇上「换场景把当前场景 free 掉」会被吊死（`SceneFader` 当初就是这个坑）。
## `_pump()` 每次 `await` 完动画、或在停点 `return`，不留悬空等待。
## `_pump()` 的调用点**只有两处**：点击放行（`_advance_gate()`）和快进自动翻页
## （`_process()`）。两条路走同一个函数，所以「翻页」的语义只有一份。
##
## 【快进】K 键 / 右上角小控件切，见「快进」一节。它管两件事：
##   1. 正文秒显 + 在停点自动翻页（`_process()` / `FF_STEP_SEC`）
##   2. **把「等时间」的指令缩到 `FF_TIME_SCALE` 倍**：`@wait`、立绘上/下/走位、
##      `@shake` / `@nudge`、`@bg … fade`。取时长一律走 `_dur()` / `_t()`。
##      ⚠️ **音频不缩** —— `@sfx wait=len` 照旧整段播完（用户要的「正常演出」）。
##
## 【回顾】L 键 / 右上角那个 L 控件开面板，见「回顾」一节。历史在这儿攒
## （`_history`），**面板只负责画**（`backlog.gd`）。
##
## 【自动播放】O 键 / 右上角那个 O 控件切，见「自动播放」一节。
##   和快进**互斥**（开一个就关另一个）。它**不改速度** —— 打字照常一个字一个字吐，
##   只是「这句读完 → 停一会儿 → 自己翻页」。停多久按字数算，见 `AUTO_*`。
##
## 【点击入口的顺序不能变】写反了不是「点不动」就是「一格被跳过」：
##   ① 转场中 (_fader.is_busy) → 吃掉（转场优先级最高）
##   ①' 回顾面板开着           → 只认 L / Esc（都是「关掉面板」），其余全吃掉
##   ①'' Esc                    → 开左侧边栏（`PauseMenu`；场景里没有它就退回「回主菜单」）
##   ①''' K                     → 开/关快进（见「快进」一节）
##   ①'''' L                    → 开/关回顾（见「回顾」一节）
##   ①''''' O                   → 开/关自动播放（见「自动播放」一节）
##   ② 还在打字               → skip()（第一下 = 补完这句）
##   ③ 状态不是「等点击」，或还有后台动画在跑 → 吃掉（正在演动画 / @wait / 抖）
##   ④ 否则                   → 走下一段

const Parser := preload("res://scripts/story_parser.gd")
## 全局设置（快进速度倍率）。只借静态值/静态函数，不是 autoload。
const GameSettings := preload("res://scripts/game_settings.gd")
const Assets := preload("res://scripts/story_assets.gd")
const StageScript := preload("res://scripts/story_stage.gd")
const DialogBoxScript := preload("res://scripts/dialog_box.gd")
const SceneFaderScript := preload("res://scripts/scene_fader.gd")
const BacklogScript := preload("res://scripts/backlog.gd")
## 存档层。实例那一半走 autoload `SaveManager`（读写盘、问宿主要状态）；
## **静态函数和常量从这一层拿** —— `SaveManager.fit_image()` 走实例调会报
## STATIC_CALLED_ON_INSTANCE（能跑，但编辑器一直挂个警告）。
const SM := preload("res://scripts/save_manager.gd")
## 右上角那两个键位控件（`K / 快进`、`L / 回顾`）**共用这一个脚本** ——
## 区别全在场景里那两行字，见 `key_hint.gd` 的文件头。
const KeyHintScript := preload("res://scripts/key_hint.gd")
## 左侧边栏（Esc 开）。**可选** —— 场景里没有这个节点就是 null，
## Esc 退回「直接回主菜单」的老行为。见 `pause_menu.gd` 的文件头。
const PauseMenuScript := preload("res://scripts/pause_menu.gd")
## 剧情里的终端窗口（`@term`）。**可选** —— 场景里没有这个节点就整段跳过，
## 老版本的 story.tscn 副本不会因为少了它而崩。
const TerminalScript := preload("res://scripts/terminal_window.gd")
## 终端画面里的摩斯密码小游戏（`@morse`）。和终端一样**可选**。
const MorseScript := preload("res://scripts/morse_game.gd")
const FileBrowserScript := preload("res://scripts/file_browser.gd")

const CHAPTER := "res://story/chapter01.txt"
const MENU := "res://scenes/main_menu.tscn"

## **下一份要读的剧本**（2026-11-24）。空 = 用 `CHAPTER`。
## 3D 关的结局靠它切到 `story/ending.txt`：先 `request_chapter()`，再换场景。
## 为什么用 static：换场景会把当前实例 free 掉，交接不能挂在实例上。
static var _next_chapter := ""
## 进场时**跳过开场白线动画**（结局是从黑里淡入的，不该再演一遍开场）。
static var _next_skip_open := false


## 请求下一份剧本。`skip_open_anim` = `_begin()` 不调 `play_open_anim()`。
static func request_chapter(path: String, skip_open_anim: bool = false) -> void:
	_next_chapter = path
	_next_skip_open = skip_open_anim

## `@bg … fade` 不写 `dur=` 时的单程时长（秒）。见 `_do_bg()`。
const BG_FADE_SEC := 0.6

## `@title` 标题卡的字号。对话框正文是 28，这里按用户 2026-11-22 的要求「稍大一些」。
const TITLE_FONT_SIZE := 40
## `@title`：黑屏**先**出来，停这么久之后文字才开始淡入（用户 2026-11-22）。
const TITLE_TEXT_DELAY := 0.5
## `@title` 文字淡入的时长（秒）。
const TITLE_TEXT_FADE := 0.4

## `@files` 里点 `quit` 回监控室时，**淡出 / 淡入各用多久**（秒）。
## 文件管理器铺满屏幕的黑底本来就接近全黑，硬切会「啪」一下；走 `SceneFader`
## 的黑场，两段同长，别一快一慢。
const FILES_RETURN_FADE_SEC := 0.5

## 设计分辨率。`@zoom` 的锚点是归一化坐标（0~1），换算成像素要它；
## `_apply_bg()` 铺满背景用的也是同一个宽。改项目基准分辨率时**两处一起改**。
const DESIGN_W := 1280.0
const DESIGN_H := 720.0

## 快进时两句之间停多久（秒）。**别设成 0** —— 那样一帧能推好几条指令，
## 中间夹的演出（`@bg` / `@show` / `@wait`）会挤成一坨，
## 而且连「刚刚跳过了什么」都看不出来。0.08 ≈ 每秒十几句，够快了。
const FF_STEP_SEC := 0.08

## 快进时**演出时长**的缩放系数。0.2 = 五倍速。
## 配合 `_t()` 用，落点见那个函数。
##
## ⚠️ **只缩「等时间」的指令**：`@wait`、立绘上/下/走位、`@shake`、`@nudge`、
## `@bg … fade`（含和背景一起淡的对话框）。
## **音频一律不缩** —— `@sfx wait=len` 照旧等整段播完，站台广播那种
## 「播完再往下」的演出不该被快进吃掉（2026-10-06 用户明确要的）。
const FF_TIME_SCALE := 0.2

## 自动播放：一句**读完**之后再等多久才翻下一页（秒）。
##   等待 = AUTO_BASE_SEC + 字数 × AUTO_PER_CHAR_SEC，封顶 AUTO_MAX_SEC。
## 为什么按字数算：短句「嗯。」停 3 秒像卡住，长旁白停 1 秒又根本读不完。
## 为什么还要封顶：一段 100 字的独白按 0.08 算要停 9 秒，会以为游戏死了。
## ⚠️ 三个都是**手感旋钮**，2026-11-04 先按「中文正常朗读速度」估的，
##    觉得快/慢就改这三个数，别去动 `_auto_step()` 的逻辑。
##    2026-11-04 用户反馈：基础时间 1.0 → 0.75 → 0.8，每字 0.08 → 0.05
##    （短句多给一点、长句收敛一些）。
const AUTO_BASE_SEC := 0.8
const AUTO_PER_CHAR_SEC := 0.05
const AUTO_MAX_SEC := 6.0

## `@term progress` 不写 `dur=` 时走多久（秒）。剧本里一般显式写，
## 这个默认值只是别让漏写变成 0 秒瞬移。
const TERM_PROGRESS_SEC := 20.0

## 状态机。`WAITING_CLICK` 是唯一允许点击推进的状态。
enum State { IDLE, RUNNING, WAITING_CLICK, ENDED }

## 每个指令接受的键值对。多出来的会 warning —— 免得 `enter=slid` 这种笔误静默失效。
const KV_ALLOWED := {
	"bg": ["fade", "dur"],
	"cg": ["fade", "dur"],
	"show": ["enter", "dur", "focus", "from", "ease", "wait"],
	"hide": ["dur"],
	"move": ["dur", "wait"],
	"shake": ["dur", "strength", "axis", "cycles", "decay", "wait"],
	"nudge": ["dx", "dy", "dur"],
	"zoom": ["dur", "x", "y"],
	"term": ["dur", "total", "done", "width", "prefix", "stall_at", "stall"],
	"morse": [],
	"files": ["quit", "roots"],
	"size": [],
	"sfx": ["wait"],
	"hidebox": ["dur"],
	"showbox": [],
	"end": ["fadein"],
}

@onready var _bg: Sprite2D = $BG
## 事件 CG 层。**可选节点**：场景里没有就是 null（`@cg` 会 warning 并跳过，
## 但旧的 story.tscn 副本不会因为少了这个节点而崩）。
@onready var _cg: Sprite2D = get_node_or_null("CG") as Sprite2D
## CG→CG 交叉溶解用的「上一张」。和 `_cg` 同样可选；没有它就退化成
## 「淡出旧的 → 换图 → 淡入新的」（中间会露出背景）。
@onready var _cg_swap: Sprite2D = get_node_or_null("CGSwap") as Sprite2D
@onready var _stage: StageScript = $Stage
@onready var _dialog: DialogBoxScript = $Dialog
@onready var _fader: SceneFaderScript = get_node("/root/SceneFader")
## 右上角那两个「K / 快进」「L / 回顾」小控件。**可选** —— 场景里没有就是 null
## （和 `Dialog` 里的 `Indicator` 一个待遇：不要它 = 从场景里删掉节点，这个文件不动）。
@onready var _ff_ui: KeyHintScript = get_node_or_null("FastForwardHint") as KeyHintScript
@onready var _backlog_ui: KeyHintScript = get_node_or_null("BacklogHint") as KeyHintScript
@onready var _auto_ui: KeyHintScript = get_node_or_null("AutoHint") as KeyHintScript
## 回顾面板本体。**可选**，同上。
@onready var _backlog: BacklogScript = get_node_or_null("Backlog") as BacklogScript
## 左侧边栏。**可选**，同上。开在这边、关在它自己那边（一暂停这边就收不到输入了）。
@onready var _pause: PauseMenuScript = get_node_or_null("PauseMenu") as PauseMenuScript
## 终端窗口（`@term`）。**可选**，同上：场景里没有就是 null。
@onready var _term: TerminalScript = get_node_or_null("Terminal") as TerminalScript
## 摩斯密码小游戏（`@morse`）。**可选**，同上。
@onready var _morse: MorseScript = get_node_or_null("Morse") as MorseScript
## 文件管理器（`@files`）。**可选**，同上。
@onready var _files: FileBrowserScript = get_node_or_null("FileBrowser") as FileBrowserScript
## 全黑标题卡（`@title`）。**懒建** —— 第一次用到才 new，story.tscn 不用加节点。
var _title: Control
var _title_bg: ColorRect
var _title_label: Label

var _directives: Array[Dictionary] = []
var _index := 0
var _state: int = State.IDLE
var _cast: Dictionary = {}
var _expressions: Dictionary = {}
## 本次实际读的剧本（正常是 `CHAPTER`，3D 结局是 `story/ending.txt`）。
## 存档快照里记的就是它 —— 不然在读档时永远对不上。
var _chapter_path: String = CHAPTER
## 这次进场要不要播开场那两条白线的展开动画（结局不要）。
var _skip_open_anim := false
var _sfx_player: AudioStreamPlayer
## `@speed` 改的默认速度，`reset` 用
var _speed_home: float = 30.0
## `@name` 改的显示名覆盖：`{码: {name, affil}}`。空 = 全部用 cast.txt 的原名。
## 会进存档快照（见 `_snapshot_now()` / `_restore()`）。
var _name_override: Dictionary = {}
## **后台动画**（`@shake … wait=0`）的在跑条数。>0 时点击不翻页 ——
## 这就是用户要的「抖完之前不能跳到下一句」。见 `_unhandled_input` 的 ③。
## ⚠️ 它只挡住**翻页**，不挡 `skip()`（第一下「补完这句」照旧有效）。
var _busy: int = 0
## 快进开着吗。K 键和右上角那个小控件都汇到 `_toggle_fast_forward()` 来切它。
## ⚠️ **它只是个开关，具体表现分两处**：秒显在 `_dialog.set_fast()`，
## 自动翻页在 `_process()`。只切这一个变量 = 什么都不发生。
var _ff := false
## 快进时「再过多久翻下一句」的倒计时（秒）。**一离开停点就归零**（见 `_process()`）
## —— 不归零的话，关掉快进再开、或者中间插了一段演出，会「欠着上一次的账」当场跳一句。
var _ff_cool := 0.0
## 自动播放开着吗。O 键和右上角那个小控件都汇到 `_toggle_auto()` 来切它。
## ⚠️ 和 `_ff` **互斥** —— 两个一起开就是「秒显 + 等一秒就翻」，看着像在抽搐。
var _auto := false
## 自动播放的倒计时（秒）。和 `_ff_cool` 同一个套路：**一离开停点就归零**。
var _auto_cool := 0.0
## 这一句的「读完后等待」**已经算好了吗**。为什么呢：等多久要按字数算，
## 而字数只有停下来那一刻才知道（`_current_line`）；在打字期间反复重算是白算，
## 还会把倒计时重置成满值 —— 结果就是「字数越多，等得越离谱」。
## 所以第一次进到停点时算一次、`_auto_cool` 开始走，翻页/离开停点再清掉。
var _auto_armed := false
## 已经在屏幕上出现过的台词，给回顾面板用。每条 `{speaker, body}`，
## **`speaker` 是空格字符串 = 旁白**（面板只显正文，不显名字）。
##
## ⚠️ **快进过去的也照记** —— 「快进时没看清、回头翻一下」正是这个面板的用途之一。
## ⚠️ **所属（affil）不记** —— 用户说了回顾里不显示所属，记了也没人用。
var _history: Array[Dictionary] = []
## 当前背景的**素材名**（`@bg` 那个 token，不是路径）。存档要用它 ——
## 存路径的话以后改了 `Background_resource` 的目录结构，老存档就全指空了。
var _bg_name := ""
## `@files open` 那一刻的背景名。玩家点 quit 之后**回到这里**，不再写死监控室
## （2026-11-12：文件界面是在 higher_land 上打开的，退回监控室就穿帮了）。
## 空串 = 老路子，退回监控室。
var _files_return_bg := ""
## `@files awaitquit` 等的东西：`_on_files_quit()` 把场景还原完之后发一次。
signal files_returned
## 背景的**基准缩放**（铺满画布时那个 `1280/宽`）。`@zoom` 是在它上面乘的 ——
## 不记基准的话，连着两次 `@zoom` 就会「乘上乘」，而且换背景后回不到原位。
var _bg_base_scale := Vector2.ONE
## 当前推近倍率（1.0 = 没推）。**存档要存它** —— 玩家在推近后的画面上存档，
## 读回来还是同一个构图。
var _zoom_factor := 1.0
## 推近的**锚点**（归一化 0~1，画面坐标）。`(0.75, 0.25)` = 第一象限中心偏右。
var _zoom_anchor := Vector2(0.5, 0.5)
## 当前挂着的 CG **素材名**（`@cg` 那个 token）。空 = 没挂。
## 和 `_bg_name` 同一个理由：存名字不存路径。
var _cg_name := ""
## 屏幕上那句台词的**显示态**：`{speaker(显示名), affil(所属), body}`。
## **和 `_history` 最后一条不是一回事** —— 回顾只记 `{speaker, body}`（不记所属），
## 而读档要把名字 + 所属一起摆回对话框。别为了省一个变量去改 `_history` 的形状。
var _current_line: Dictionary = {}
## **存档快照**：最近一次「停在等点击」那一刻的完整状态。
## ⚠️ 存的是它，**不是**调 `to_save()` 那一刻的实时状态 —— 玩家可能是在
## 一段 `@show` 淡入到一半时按的 Esc，那时立绘 alpha 才 0.3，恢复出来就是
## 一张半透明的脸。停点永远是干净的（见 `_update_stop()`）。
var _stop: Dictionary = {}


# ===========================================================================
#  生命周期
# ===========================================================================

func _ready() -> void:
	# 快进速度倍率：读一次盘（幂等）。
	GameSettings.ensure_loaded()
	_speed_home = _dialog.chars_per_second
	_sfx_player = AudioStreamPlayer.new()
	_sfx_player.name = "Sfx"
	add_child(_sfx_player)

	_dialog.visible = false
	# 右上角那两个控件只发「被点了」，切不切是这边的事（见 key_hint.gd 的文件头）。
	if _ff_ui:
		_ff_ui.pressed.connect(_toggle_fast_forward)
	if _backlog_ui:
		_backlog_ui.pressed.connect(_toggle_backlog)
	if _auto_ui:
		_auto_ui.pressed.connect(_toggle_auto)
	# 侧边栏只发「玩家想走了」，换场景 / 退出进程仍旧是这边的事
	# （`_goto_menu()` 里有状态机，交给面板去换场景会绕过 ENDED 那一支）。
	if _pause:
		_pause.menu_requested.connect(func() -> void: _goto_menu())
		_pause.quit_requested.connect(func() -> void: get_tree().quit())
		_pause.load_requested.connect(_on_load_requested)
	# 文件管理器里右下角那个 `quit`：关界面 + 把画面切回监控室。
	if _files:
		_files.quit_requested.connect(_on_files_quit)
	_cast = Assets.load_cast()
	_expressions = Assets.load_expressions()

	# 读档进场：上一个场景留了个待读槽位给我们。**先取出来**（取完清零），
	# 因为要在 `_load_chapter()` **之前**知道这次该读哪份剧本 —— 存档可能来自
	# 另一份剧本（结局 `story/ending.txt`），拿默认章节的指令表去恢复那个 index
	# 会对错行。没有待读档时 `pending == 0`，走正常流程。
	var pending: int = SaveManager.consume_pending_load()
	var pending_data: Dictionary = {}
	if pending > 0:
		pending_data = SaveManager.read(pending)
		if not pending_data.is_empty():
			var saved_chapter: String = str(pending_data.get("chapter", ""))
			# 只有「另一份、且还在磁盘上」的剧本才切；老存档没有 chapter 键、
			# 或者文件被删了，就按当前章节走（`_restore()` 会给对不上的警告）。
			if not saved_chapter.is_empty() and saved_chapter != CHAPTER \
					and FileAccess.file_exists(saved_chapter):
				_next_chapter = saved_chapter
				# 读档直接摆画面、不演开场（`_restore()` 会提前 return，这里只是稳妥）。
				_next_skip_open = true

	_load_chapter()

	# 存档：把「当前状态」和「缩略图」两个回调交给 SaveManager。面板（无论在
	# 侧边栏还是标题画面）都是直接问它要，所以不用把正文的引用到处传。
	SaveManager.set_source(self, _snapshot_now, _thumbnail_image)

	# **恢复它，而不是从头开跑** —— 这就是「读档」和「新游戏」在场景这一层的
	# 全部区别（`_begin()` 会让黑幕散完再展开对话框并开跑，读档不需要那些，
	# 画面直接就是存档那一刻的样子）。
	if pending > 0:
		if pending_data.is_empty():
			push_warning("存档 %d 读不出来，从头开始" % pending)
		else:
			_restore(pending_data)
			return
	_begin()


func _exit_tree() -> void:
	# 交回去。⚠️ `SaveManager` 那边是「只在还是自己时才清」，见 `clear_source()`。
	SaveManager.clear_source(self)


## 读剧本 + **加载期一次性报告**（不是演到一半才逐条报）。
func _load_chapter() -> void:
	# 消费「下一份剧本」的交接（见 `request_chapter()`）。没有就回默认章节。
	_chapter_path = _next_chapter if not _next_chapter.is_empty() else CHAPTER
	_skip_open_anim = _next_skip_open
	_next_chapter = ""
	_next_skip_open = false

	var parsed: Dictionary = Parser.parse_file(_chapter_path, _cast.keys())
	_directives = parsed.directives

	var reports: Array[String] = []
	var hard: int = 0
	for e: Dictionary in parsed.errors:
		reports.append("  %s:%d  %s" % [_chapter_path, e.line, e.msg])
		if e.severity == "error":
			hard += 1
	if not reports.is_empty():
		print("[正文] 解析提醒（%d 条）：\n%s" % [reports.size(), "\n".join(reports)])

	var problems: Array = Assets.validate(_directives, _cast, _expressions)
	if not problems.is_empty():
		print(Assets.format_report(problems, _chapter_path))

	if hard > 0 or not problems.is_empty():
		push_warning("正文：%s 有 %d 行被丢弃、%d 条素材/写法问题，详情见输出面板"
				% [_chapter_path, hard, problems.size()])
	if _directives.is_empty():
		push_warning("正文：%s 一条指令都没解析出来" % _chapter_path)


## 开场：**等黑场散完再开跑** —— 否则第一句会在黑屏里就开始打字。
## 黑幕散完后先让对话框把两条白线展开（`play_open_anim()`），再开始跑指令。
## ⚠️ **不用等展开结束** —— 展开期间打字机自己会停（`dialog_box.gd` 的 `_opening`），
## 所以「展完了才显字」是控件保证的，这边就是一句普通调用，不 await。
func _begin() -> void:
	while _fader.is_busy():
		await get_tree().process_frame
	# 结局是从黑里淡进来的，开场那两条白线不该再演一遍（见 `request_chapter()`）。
	if not _skip_open_anim:
		_dialog.play_open_anim()
	_pump()


# ===========================================================================
#  输入：唯一的点击入口
# ===========================================================================

func _unhandled_input(event: InputEvent) -> void:
	# ① 转场中一律吃掉。转场中途连点会一次性把整段演出点完。
	if _fader.is_busy():
		return

	# ①' 回顾面板开着 = 键鼠全归它。**只认 L（关）和 Esc（也是关，不回主菜单）**。
	#     不挡的话，空格 / 回车走的是 `ui_accept`，会在面板后面把剧情一格格推下去
	#     —— 鼠标点击本来就到不了这里（面板那层 STOP 吞了），键盘可不会。
	#     Esc 在这儿**不让它走到回主菜单**：面板开着的时候人想的是「退出吗」，
	#     不是「回标题」，直接弹回主菜单会把手感打断。
	if _backlog and _backlog.is_open():
		if event.is_action_pressed("backlog") or event.is_action_pressed("ui_cancel"):
			_toggle_backlog()
			get_viewport().set_input_as_handled()
		return

	# ①'' Esc = 开左侧边栏（2026-11-01 用户要求；以前这里直接回主菜单）。
	#      **关**不在这里 —— 面板一开就把整棵树暂停了，本节点（PAUSABLE）收不到输入，
	#      Esc 由 `pause_menu._unhandled_input` 收。所以这里只要「开」。
	#      场景里没有 PauseMenu 节点时退回老行为，别让 Esc 变成按了没反应。
	if event.is_action_pressed("ui_cancel"):
		if _pause:
			_pause.open()
		else:
			_goto_menu()
		get_viewport().set_input_as_handled()
		return

	# ①''' 文件管理器开着 = 这个界面自己的地盘：**K / L / O 一律不响应**，
	#      空格 / 回车也不许翻页（2026-11-10 用户撞上「按 K 直接显示剧情」）。
	#      原因：文件管理器只吃鼠标，键盘会漏到这一层；对话框 z=10 在它（z=8）上面，
	#      快进一开就直接把剧情画到文件管理器脸上了。
	#      ⚠️ Esc **不挡** —— 上面那一支已经先处理了，侧边栏照常能开。
	if _files and _files.is_open():
		# ⚠️ 例外（2026-11-12）：**文本框压在文件界面上**那一段（`@files waitdir`
		#    到 `@files allowquit`），界面被锁成不吃点击，鼠标必须漏到这一层来翻页，
		#    否则剧情卡在第一句、点哪儿都没反应。键盘照旧全挡。
		var mouse_through: bool = _files.is_input_locked() \
				and event is InputEventMouseButton
		if not mouse_through:
			return

	# ①''' K = 开/关快进。**必须排在那三支之前** —— 快进要能在打字中途开、
	#      也要能在演出中途关，被任何一支吃掉都会变成「按了没反应」。
	#      （键事件到不了右上角那两个控件，所以这条是 K 键的唯一落点；
	#        鼠标点那个控件走它自己的 `pressed` 信号，两条路汇到同一个函数。）
	if event.is_action_pressed("fast_forward"):
		_toggle_fast_forward()
		get_viewport().set_input_as_handled()
		return

	# ①'''' L = 开/关回顾。同上，是 L 键的唯一落点。
	if event.is_action_pressed("backlog"):
		_toggle_backlog()
		get_viewport().set_input_as_handled()
		return

	# ①''''' O = 开/关自动播放。同上，是 O 键的唯一落点。
	#       ⚠️ **自动播放开着的时候，手点鼠标照样能翻页** —— 这是故意的：
	#       想提前过就点一下，不用先关掉。点完倒计时会重新开始（见 `_auto_step()`）。
	if event.is_action_pressed("auto_play"):
		_toggle_auto()
		get_viewport().set_input_as_handled()
		return

	var click: bool = false
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		# ⚠️ 滚轮也是 `InputEventMouseButton`（`pressed = true`）。不排除的话，
		#    在终端/文件列表上**随便滚一下就当成点击翻页**（2026-11-08 用户撞上）。
		click = mb.pressed and not _is_wheel(mb.button_index)
	elif event.is_action_pressed("ui_accept"):
		click = true
	if not click:
		return

	# ② 还在打字 → 第一下 = 补完这句
	if _dialog.is_playing():
		_dialog.skip()
		get_viewport().set_input_as_handled()
		return

	# ③ 正在演动画 / 正在 @wait / **后台抖动还没抖完** → 吃掉
	#    ⚠️ `_busy` 这半句是「抖完之前不能跳到下一句」的落点。放在 `skip()` 之后，
	#    所以打字中那一下照样是「补完这句」，只是补完之后还得等抖完才能翻页。
	if _state != State.WAITING_CLICK or _busy > 0:
		return

	# ④ 放行
	_advance_gate()
	get_viewport().set_input_as_handled()


# ===========================================================================
#  快进
# ===========================================================================

## 滚轮算不算「点击」？不算 —— 它是 `InputEventMouseButton` 但语义是滚动。
static func _is_wheel(b: MouseButton) -> bool:
	return b == MOUSE_BUTTON_WHEEL_UP or b == MOUSE_BUTTON_WHEEL_DOWN \
			or b == MOUSE_BUTTON_WHEEL_LEFT or b == MOUSE_BUTTON_WHEEL_RIGHT


## 开/关快进。**唯一的落点** —— K 键（`_unhandled_input`）和右上角那个小控件
## （`key_hint.gd` 的 `pressed`）都走到这里，所以两条路不可能长得不一样。
##
## 两件事**必须一起做**，只做一半就是半吊子：
##   1. `_dialog.set_fast()` —— 让正文秒显。漏掉的话「快进过去了，但每句还在
##      一个字一个字吐」，玩家会觉得按钮没生效。
##   2. `_ff` —— `_process()` 靠它自动翻页。漏掉的话秒显完就卡在那句上，
##      比不开快进还难用（字全出来了但没有能点的东西了，得手点）。
## ↺ 关掉是同一个函数（取反），不需要对称的 `_stop_fast_forward()`。
func _toggle_fast_forward() -> void:
	# 标题卡亮着的时候**不许开快进**（用户 2026-11-22）：黑屏 / 全白那几段是按秒
	# 演的，快进会把时长缩掉、整段一闪而过。已经开着的照常允许关 —— 两个入口
	# （K 键 / 右上角小控件）都走这里，所以挡住这一处就够了。
	if _title_visible() and not _ff:
		return
	_ff = not _ff
	# 倒计时归零：开局/重开都快进的话，第一句不该还欠着上一轮的 0.08 秒。
	_ff_cool = 0.0
	# 和自动播放**互斥**（见 `_toggle_auto()`）。开快进就顺手把自动关了 ——
	# 反方向那一半写在 `_toggle_auto()` 里，两边各管「我要开」时对方怎么办。
	if _ff and _auto:
		_set_auto(false)
	_dialog.set_fast(_ff)
	if _ff_ui:
		_ff_ui.set_active(_ff)


## 快进：**在停点上自动翻页**。只有这一个职责，别的什么都不碰。
##
## ⚠️ 闸门条件**必须和 `_unhandled_input` 的第 ③ 支一字不差** —— 点击那儿挡什么，
## 这里就得等什么。少写一个条件的表现是「手点不让过，快进却过去了」，
## 两个入口手感不一样，而且很难说清是哪个坏了。所以几个条件全列在这儿：
##   转场中 / **回顾面板开着** / 不在「等点击」 / 还有后台动画（`_busy`）
##   / 还在打字（含开场展开）
##
## ⚠️ **回顾开着这一条不能省** —— 不然看着回顾的时候剧情会在面板后面自己往下跑，
## 关掉面板已经错过好几句了。
##
## ⚠️ 反过来，**这一帧不满足就把倒计时清零**。不清的话倒计时会在演出期间
## 悄悄走完，等再回到停点时当场「啪」地翻掉一句。
##
## 用 `_process` 而不是 `await 计时器`：和 `_pump()` 一样，长驻协程遇上换场景
## 会被 free 掉当前场景而吊死（`SceneFader` 当初就是这个坑）。
func _process(delta: float) -> void:
	# 快进优先。两者本该互斥（见 `_toggle_auto()`），万一状态不干净也以快进为准 ——
	# 快进是「我想快点过」，自动是「我懒得点」，同时开时听更急的那个。
	if _ff:
		_ff_step(delta)
	elif _auto:
		_auto_step(delta)


## 快进的那一半，条件见上面 `_process` 的说明。
func _ff_step(delta: float) -> void:
	if _fader.is_busy() or _state != State.WAITING_CLICK or _busy > 0 \
			or _dialog.is_playing() or (_backlog and _backlog.is_open()) \
			or _title_visible():
		_ff_cool = 0.0
		return
	_ff_cool -= delta
	if _ff_cool > 0.0:
		return
	_ff_cool = ff_step_sec(GameSettings.ff_speed_scale)
	# 和点击那一路走的是同一个 `_pump()`，所以「翻页」的语义只有一份。
	_pump()


# ===========================================================================
#  自动播放
# ===========================================================================

## 开/关自动播放。**唯一的落点** —— O 键（`_unhandled_input` 的 ①'''''）和
## 右上角那个 O 控件（`key_hint.gd` 的 `pressed`）都走到这里。
##
## 和快进**互斥**：自动开着按 K 就把自动关掉，快进开着按 O 就把快进关掉
## （见 `_toggle_fast_forward()` 里那一行）。不互斥的话两个计时器抢着 `_pump()`，
## 一边刚翻完页另一边还以为自己在停点上，表现是「越开越乱」而不是「更快」。
func _toggle_auto() -> void:
	if _auto:
		_set_auto(false)
		return
	if _ff:
		_toggle_fast_forward()
	_set_auto(true)


## 真正的落状态。`_toggle_auto()` 走这里，「按 K 时顺手关掉自动」也走这里。
## ↺ 倒计时和「已算过」标志**一起清** —— 不清的话关了再开，上半句的账还在，
## 一开就当场翻一句。
func _set_auto(on: bool) -> void:
	_auto = on
	_auto_cool = 0.0
	_auto_armed = false
	if _auto_ui:
		_auto_ui.set_active(_auto)


## 这句读完该等多久（秒）。**纯函数** —— 单测直接调它，不用把导演实例化
## （导演挂在 CanvasLayer 上，跑起来还要场景和 autoload，见 `test_story_director.gd`）。
## 公式：`AUTO_BASE_SEC + 字数 × AUTO_PER_CHAR_SEC`，封顶 `AUTO_MAX_SEC`。
static func auto_wait_for(body: String) -> float:
	return minf(AUTO_BASE_SEC + float(body.length()) * AUTO_PER_CHAR_SEC, AUTO_MAX_SEC)


## 自动播放：**在停点上等一会儿再自己翻页**。只碰这一件事。
##
## ⚠️ 闸门条件**要和 `_unhandled_input` 的第 ③ 支一字不差** —— 点击那儿挡什么，
## 这里就得等什么。少写一个的表现是「手点不让过，自动却过去了」：
## 抖还在跑就往下跳，抖的人会飘到下一句上面。
##   转场中 / 回顾面板开着 / 不在「等点击」 / 还有后台动画（`_busy`）
##
## **另外多一条「还在打字」。** 快进正好相反 —— 它抢在打字中途翻页；
## 自动要的是用户那句「文本播放完后等待一定时间」，所以**等字吐完才开始计时**。
##
## ⚠️ 和快进一样，这一帧不满足就把倒计时清零。不清的话，一段演出期间倒计时
## 悄悄走完，回到停点当场「啪」地翻掉一句。
func _auto_step(delta: float) -> void:
	if _fader.is_busy() or _state != State.WAITING_CLICK or _busy > 0 \
			or _dialog.is_playing() or (_backlog and _backlog.is_open()):
		_auto_armed = false
		_auto_cool = 0.0
		return
	# 「停下来了、字也吐完了」= 这句读完的那一刻。等多久按字数算一次，别每帧重算。
	if not _auto_armed:
		_auto_armed = true
		_auto_cool = auto_wait_for(str(_current_line.get("body", "")))
	_auto_cool -= delta
	if _auto_cool > 0.0:
		return
	_auto_armed = false
	# 和点击那一路走的是同一个 `_pump()`，所以「翻页」的语义只有一份。
	_pump()


# ===========================================================================
#  回顾
# ===========================================================================

## 开/关回顾面板。**唯一的落点** —— L 键（`_unhandled_input` 的 ①'''' / ①'）和
## 右上角那个 L 控件（`key_hint.gd` 的 `pressed`）都走到这里。
##
## 开的时候把 `_history` **整包递过去** —— 面板不自己攒历史（见 `backlog.gd` 文件头），
## 「记什么、什么时候记」只有 `_show_line()` 那一个地方。
##
## 两件事**必须一起做**，只做一半就是半吊子：
##   1. `_backlog.open()/close()` —— 面板自己的动画
##   2. `_backlog_ui.set_active()` —— 右上角那个键帽亮不亮
func _toggle_backlog() -> void:
	if _backlog == null:
		return
	if _backlog.is_open():
		_backlog.close()
		if _backlog_ui:
			_backlog_ui.set_active(false)
	else:
		_backlog.open(_history)
		if _backlog_ui:
			_backlog_ui.set_active(true)


# ===========================================================================
#  推进
# ===========================================================================

## 跑指令，**到停点就 return**。再次进来由 `_advance_gate()` 调用。
func _pump() -> void:
	if _state == State.ENDED:
		return
	# 翻页了：上一句的「自动等待」作废，下一句重新按字数算（见 `_auto_step()`）。
	# 清在这一处 = **手点跳过也清** —— 不清的话，手点跳过的半截倒计时会带到下一句，
	# 新句子刚露头就被自动翻掉，看着像「点一下跳了两句」。
	_auto_armed = false
	_auto_cool = 0.0
	_state = State.RUNNING
	while _index < _directives.size():
		var d: Dictionary = _directives[_index]
		_index += 1
		match d.op:
			"say":
				_state = State.WAITING_CLICK
				_show_line(d)
				return
			"click":
				_state = State.WAITING_CLICK
				# `@click` 也是停点（没有台词的那种）。不比台词少见 ——
				# road_test 那套「点一下走一格」全是它，不记的话存档会停在上一句。
				_update_stop()
				return
			"wait":
				await _wait(_t(_num(d, 0, 0.0)))
			_:
				await _exec(d)
	# 剧本走完 = 结束
	_goto_menu()


func _advance_gate() -> void:
	_pump()


# ===========================================================================
#  指令执行
# ===========================================================================

func _exec(d: Dictionary) -> void:
	_warn_extra_kv(d)
	match d.op:
		"bg":
			await _do_bg(d)
		"cg":
			await _do_cg(d)
		"show":
			# `from=left|right` 只对 `enter=slide` 有效：改「从哪一侧滑进来」。
			# 不写就按落点的横坐标自动判（见 `story_stage.show_char`）。
			# `wait=0` = 不等淡入/滑入走完就往下走 —— 连着写两条就是「两个人一起淡进来」。
			var sh_code: String = _arg(d, 0, "")
			var sh_slot: String = _arg(d, 1, "center")
			var sh_ver: String = _arg(d, 2, "0.1")
			var sh_enter: String = _kv(d, "enter", "fade")
			var sh_dur: float = _dur(d, "show", sh_enter)
			var sh_from: String = _kv(d, "from", "")
			var sh_ease: String = _kv(d, "ease", "")
			# `focus=none` = 不抢焦点（几个人一起淡进来时不出现明暗差）。
			var sh_focus: String = _kv(d, "focus", "")
			if _kv_true(d, "wait", true):
				await _stage.show_char(sh_code, sh_slot, sh_ver, sh_enter, sh_dur,
						sh_from, sh_ease, sh_focus)
			else:
				_show_background(sh_code, sh_slot, sh_ver, sh_enter, sh_dur,
						sh_from, sh_ease, sh_focus)
		"hide":
			await _stage.hide_char(_arg(d, 0, ""), _dur(d, "hide"))
		"expr":
			_stage.set_expr(_arg(d, 0, ""), _arg(d, 1, "0.1"))
		"move":
			# `wait=0` = 「不等走完就往下走」—— 和 `@show` 一起用就是「两个人
			# 同时换位」（两边默认时长都是 0.45s）。不写 = 老行为（走完才走下一句）。
			var mv_target: String = _arg(d, 0, "")
			var mv_slot: String = _arg(d, 1, "center")
			var mv_dur: float = _dur(d, "move")
			if _kv_true(d, "wait", true):
				await _stage.move_to(mv_target, mv_slot, mv_dur)
			else:
				_move_background(mv_target, mv_slot, mv_dur)
		"focus":
			_stage.focus_on(_arg(d, 0, ""))
		"dim":
			_stage.set_dim(_arg(d, 0, ""), _num(d, 1, 1.0))
		"shake":
			var sh: Array = [_arg(d, 0, ""), _kv_num(d, "strength", _num(d, 1, 1.0)),
					_dur(d, "shake"), _kv(d, "axis", "y"),
					int(_kv_num(d, "cycles", 1.0)), _kv_num(d, "decay", -1.0)]
			# `wait=0` = 「不等它抖完，接着走下一句」—— 和后面那句台词**同时**跑。
			# 典型用法是「一边说一边抖」：
			#     @shake gz axis=x cycles=3 wait=0
			#     GZ: 我好命苦...呜呜呜...
			# ⚠️ 此时**不能** `await`（await 了就退化成老行为）。
			if _kv_true(d, "wait", true):
				await _stage.shake(sh[0], sh[1], sh[2], sh[3], sh[4], sh[5])
			else:
				_shake_background(sh[0], sh[1], sh[2], sh[3], sh[4], sh[5])
		"nudge":
			await _stage.nudge(_arg(d, 0, ""), _kv_num(d, "dx", 0.0), _kv_num(d, "dy", 0.0),
					_dur(d, "nudge"))
		"zoom":
			# 推近背景（锚点固定）。默认 1 秒，见 `story_stage.zoom_dur`。
			await _do_zoom(d)
		"term":
			# 剧情里的终端窗口。子命令见 `_do_term()`。
			await _do_term(d)
		"morse":
			# 终端画面上的摩斯密码小游戏。解开才往下走。
			await _do_morse(d)
		"files":
			# 文件管理器（`@files open` / `close` / `allowquit` / `waitdir` / `awaitquit`）。
			# `waitdir` / `awaitquit` 是**卡住的**（等玩家真的进去 / 真的退出），所以要 await。
			await _do_files(d)
		"title":
			# 全黑标题卡：正中一行大字（`@title off` 收起）。见 `_do_title()`。
			# 要 await —— 黑屏先出来、停 0.5s 文字才淡入，这段时间不该被点击推过去。
			await _do_title(d)
		# 收 / 放对话框。**只动可见性**，版面（`set_layout`）和正文都不碰。
		# 用途：演出期间把框收起来，别让上一句的台词压在新画面上。
		# ⚠️ 之后的台词行会自己把框显回来（`_show_line` 里有 `visible = true`），
		# 所以只在「下一句之前要留一段纯画面」时才需要写 `@showbox`。
		"hidebox":
			# `dur=` → 先把文本框淡掉再藏（结局「背景和文本框一起淡出」用）；
			# 不写 = 硬收（老行为）。
			var hb_dur: float = _t(_kv_num(d, "dur", 0.0))
			if hb_dur > 0.0 and _dialog.visible:
				var hb_tw: Tween = create_tween()
				hb_tw.tween_property(_dialog, "modulate:a", 0.0, hb_dur)
				await hb_tw.finished
			_dialog.visible = false
			# ⚠️ 淡完必须复位：下一次 `_show_line` 只设 `visible = true`、不碰 modulate，
			# alpha 留在 0 就是「框出来了但整块看不见」。
			_dialog.modulate.a = 1.0
		"showbox":
			_dialog.modulate.a = 1.0
			_dialog.visible = true
		"clear":
			await _stage.clear(_dur(d, "clear"))
		"sfx":
			# `wait=` 见 `_do_sfx()`：不写就是「放完就走」（老行为），
			# 写 `wait=len` 才等整段播完 —— 广播那种「播完再往下」用它。
			await _do_sfx(_arg(d, 0, ""), _kv(d, "wait", ""))
		"speed":
			_do_speed(_arg(d, 0, "reset"))
		"size":
			_do_size(_arg(d, 0, "reset"))
		"name":
			_do_name(d)
		"end":
			# `fadein=` = 从**全黑**画面进新场景（3D 关那种）：跳过淡出，
			# 淡入走这么久（秒），淡入期间自动锁住 `control_lock` 组里的可控节点。
			# 不写 = 老行为（黑场淡出 → 换场景 → 黑场淡入，回主菜单或指定场景）。
			var end_to: String = _arg(d, 0, MENU)
			if d.get("kv", {}).has("fadein"):
				_goto_scene(end_to, _kv_num(d, "fadein", 0.0))
			else:
				_goto_menu(end_to)
		_:
			push_warning("正文：第 %d 行 `@%s` 没人处理（解析器认它、导演没接）"
					% [int(d.get("line", 0)), d.op])


## 抖一下但**不挡住后面的指令** —— 紧跟着接一句台词就是「一边说一边抖」。
## 由 `_exec()` 的 `shake` 分支在 `wait=0` 时调用，**故意不 await**。
##
## ⚠️ **`_busy` 必须成对增减**：漏减一次 = 这一章之后点击再也翻不了页
## （③ 支永远吃掉），而且**不报错**。所以「目标不在台上」那条早退路径
## 也得走到 `_busy -= 1` —— 靠 `shake()` 自己 return 后控制流回到这里。
func _shake_background(target: String, strength: float, dur: float, axis: String,
		cycles: int, decay: float) -> void:
	_busy += 1
	await _stage.shake(target, strength, dur, axis, cycles, decay)
	_busy -= 1


## `@move … wait=0` 的后台版本：不挡住后面的指令，让两条位移并排跑。
## ⚠️ `_busy` 的成对增减和 `_shake_background()` 同一个理由 —— 漏减一次，
## 这一章之后点击再也翻不了页，而且不报错。
func _move_background(target: String, slot: String, dur: float) -> void:
	_busy += 1
	await _stage.move_to(target, slot, dur)
	_busy -= 1


## `@show … wait=0` 的后台版本：不等入场动画走完就往下走 —— 连着两条就是
## 「两个人**同时**淡进来 / 滑进来」。⚠️ `_busy` 的成对增减同 `_move_background()`。
func _show_background(code: String, slot: String, token: String, enter: String,
		dur: float, from_side: String, ease_name: String, focus_mode: String = "") -> void:
	_busy += 1
	await _stage.show_char(code, slot, token, enter, dur, from_side, ease_name, focus_mode)
	_busy -= 1


## 换背景。**默认瞬时**，写了 `fade` 才做「暗场换景」；`dur=` 改**单程**时长（秒）。
##
##   @bg road                  硬切（老行为，demo_road四格.txt 不受影响）
##   @bg road fade             淡入/淡出，用 BG_FADE_SEC
##   @bg road fade dur=1.2     单程 1.2 秒（bg→bg 时是 1.2 出 + 1.2 入，共 2.4）
##
## 【为什么「淡到黑」而不是两张图交叉溶解】交叉溶解要同时挂两张**不透明全屏图**
## 再混合，得加节点、加第二张 Sprite2D。而 `Story` 底下本来就垫着一块纯黑
## `Black`（见 `scenes/story.tscn`）—— 把 `BG` 的 alpha 淡到 0 自然就露出黑底，
## 「暗场换景」白拿，一个节点都不用加。
##
## ⚠️ **从「还没有背景」（开场全黑）切进来时只有淡入那半程** —— 没有旧图可以淡出，
## 硬跑一遍淡出就是干等 `dur` 秒黑屏。所以这里判 `_bg.texture != null` 才淡出。
##
## 【顺带切对话框版面】`@bg` 是「有背景了」的那个时刻，所以**换背景就换版面**
## （`BLACK` → `OLD`，即旧版那条蓝渐变 + 白线 + 名字/所属）。两者用同一根 tween
## 一起淡出来，见下面。硬切（不带 `fade`）时版面也是硬切，不分两套逻辑。
##
## ⚠️ 这是**协程**，`_exec()` 里必须 `await`。期间 `_state` 是 RUNNING，
## 点击走 `_unhandled_input` 的第 ③ 支被吃掉 —— 和 `@wait` 一个待遇，不会点穿。
func _do_bg(d: Dictionary) -> void:
	var bg_name: String = _arg(d, 0, "")
	# 特例：`@bg none` = 回到全黑（不是换一张图，是「没有图」）。见 `_do_no_bg()`。
	# 判在查素材**之前** —— 这个名字本来就没有对应的文件。
	if Assets.is_no_background(bg_name):
		await _do_no_bg(d)
		return
	var path: String = Assets.background_path(bg_name)
	if path.is_empty():
		push_warning("正文：第 %d 行 背景 `%s` 不存在，跳过" % [int(d.get("line", 0)), bg_name])
		return
	var tex: Texture2D = load(path) as Texture2D
	if tex == null:
		push_warning("正文：背景 %s 加载失败" % path)
		return

	# 快进时暗场换景也一起加速（`_t()`）。它和下面那根 tween、对话框的淡入
	# 共用这一个 `dur`，所以缩一次三样一起快，不会「背景瞬切、框还在慢慢淡」。
	# 记下素材名 —— 存档存的是它，不是路径（见 `_bg_name`）。
	_bg_name = bg_name

	var dur: float = _t(_kv_num(d, "dur", BG_FADE_SEC))
	# `cross` = 交叉溶解（旧图留在上层淡出、新图整张垫在下面），**不是**暗场换景。
	# 两张图必须构图一致（同锚点裁剪），否则切换时看得出「跳」。
	if _bg_wants_cross(d):
		if _bg.texture == null or dur <= 0.0:
			_apply_bg(tex)
			_dialog.set_layout(DialogBoxScript.Layout.OLD)
			return
		await _crossfade_bg(tex, dur)
		return
	if not _bg_wants_fade(d) or dur <= 0.0:
		_apply_bg(tex)
		# 硬切也得换版面 —— 有背景了就该用旧版蓝框，不然开场那两条白线会压在画上。
		_dialog.set_layout(DialogBoxScript.Layout.OLD)
		return

	if _bg.texture != null:
		await _fade_bg(0.0, dur)

	_apply_bg(tex)
	_bg.modulate.a = 0.0
	# 版面**跟着背景一起**换，并且让对话框和背景同一根 tween 从黑里淡出来。
	# 不一起淡的话，全黑那几帧里对话框会「啪」地从屏幕中间跳到底下那条线上。
	var swap: bool = _dialog.set_layout(DialogBoxScript.Layout.OLD)
	if swap:
		_dialog.modulate.a = 0.0
	var tw: Tween = create_tween()
	tw.set_parallel(true)
	tw.set_trans(Tween.TRANS_SINE)
	tw.tween_property(_bg, "modulate:a", 1.0, dur)
	if swap:
		tw.tween_property(_dialog, "modulate:a", 1.0, dur)
	await tw.finished


## `@bg none [fade] [dur=]` —— **回到全黑**：撤掉背景、台上立绘一起退场、
## 对话框切回 `BLACK` 版面（开场那种「全黑 + 上下两条白线」的文本框）。
##
##   @bg none                  硬切黑
##   @bg none fade             淡到黑，用 BG_FADE_SEC
##   @bg none fade dur=1.2     单程 1.2 秒
##
## 【和上面 `_do_bg()` 的淡入分支是一对】两者是同一条时间线的两半，形状必须镜像，
## 否则「切到有背景」和「切回黑屏」两个方向观感不对等（一边会跳）。差别只有两处：
##
##   * **没有旧图可以淡入** —— 所以这里只有淡出的半程。`_do_bg()` 判 `texture != null`
##     才淡出是同一个道理，只是方向反过来，而且反过来之后**白拿**：
##     回到全黑后 `_bg.texture` 是 `null`，下次 `@bg <真背景> fade` 自动只跑淡入半程。
##   * **立绘也要带走** —— 「全黑」的意思是画面空了。只撤背景、把立绘留在黑屏上，
##     那不是用户要的东西。想换背景但把人留着，用 `@bg <真背景>`，别用 `none`。
##
## 【为什么立绘和背景要挤在同一段时间里】`clear()` **故意不 await**（见下）——
## 分开 await 会变成「立绘先淡完 0.45 秒、背景才开始淡 1 秒」，看着像两段事故。
##
## 【对话框】只换版面，**不动 `visible`** —— 想让上一句台词别跟着版面跳到屏幕中间，
## 在剧本里先 `@hidebox`（那是它本来就有的用途）。下一条台词会自动把框放回来。
##
## ⚠️ 也是协程，`_exec()` 里必须 `await`（和 `_do_bg` 同待遇）。
func _do_no_bg(d: Dictionary) -> void:
	# 和 `_do_bg()` 同一个理由：缩一次，背景 / 立绘 / 对话框三样一起快。
	# ⚠️ 下面 `_stage.clear(dur)` 收的是**已经缩过**的 `dur`（显式正数），
	# 所以不会和 `_dur()` 那条路重复缩。
	var dur: float = _t(_kv_num(d, "dur", BG_FADE_SEC))
	var do_fade: bool = _bg_wants_fade(d) and dur > 0.0

	if do_fade:
		# ⚠️ 这一句**故意不 await**：让立绘和背景一起淡。见函数头注释。
		_stage.clear(dur)
		# CG 也一起淡走 —— 「回到全黑」的意思是**画面空了**，CG 盖在最上面，
		# 不带走它的话下面全淡黑了、上面还挂着一张亮图（看着像没执行）。
		var cg_up: bool = has_cg()
		if cg_up:
			_fade_cg(0.0, dur)
		if _bg.texture != null:
			await _fade_bg(0.0, dur)
		elif cg_up:
			# 没有背景可淡、只有 CG：等 CG 那半程走完再清掉，别让它半路被抽走。
			await _wait(dur)
	else:
		await _stage.clear(0.0)

	_clear_cg()
	_bg.texture = null
	_bg.modulate.a = 0.0
	_bg_name = ""
	_reset_bg_zoom()
	# 版面跟着从 OLD 切回 BLACK。`swap` = 真的换了（本来就黑屏时是 false）。
	var swap: bool = _dialog.set_layout(DialogBoxScript.Layout.BLACK)
	if not do_fade or not swap or not _dialog.visible:
		# 硬切 / 本来就是黑屏版面 / **框已经收起来了** —— 三种都没有要淡的东西。
		# ⚠️ 第三种最要紧：剧本里惯例是先 `@hidebox` 再 `@bg none fade`（不然上一句
		# 会跟着版面跳到屏幕中间），那时再等 `dur` 秒就是**白等 1 秒黑屏** ——
		# 用户要的「换场」时长就是 `dur`，不该悄悄翻倍。
		_dialog.modulate.a = 1.0
		return
	# 换了版面 = 文本框的几何变了（从底下那条线跳到屏幕中间），不淡一下会「啪」地跳位置。
	# 和 `_do_bg()` 的 `swap` 分支同一个理由、同一个写法。
	_dialog.modulate.a = 0.0
	var tw: Tween = create_tween()
	tw.tween_property(_dialog, "modulate:a", 1.0, dur).set_trans(Tween.TRANS_SINE)
	await tw.finished


## 换贴图 + 定缩放。**瞬时**，不含淡入淡出。
func _apply_bg(tex: Texture2D) -> void:
	_bg.texture = tex
	# 背景是 2× 设计尺寸的 2560×1440，铺满 1280×720 靠 scale 0.5（同 road_test）。
	# 万一是别的尺寸，按宽度兜底铺满，别留边。
	var size: Vector2 = tex.get_size()
	if size.x > 0.0:
		var k: float = DESIGN_W / size.x
		_bg_base_scale = Vector2(k, k)
		_bg.scale = _bg_base_scale
	# 换一张图 = 把镜头退回原位。不重置的话，上一场推近的构图会跟着
	# **新**背景一起出现（而且倍率还会在基准上越乘越大）。
	_reset_bg_zoom()


## 把 `@zoom` 的状态和变换一次性摆到「基准位置」。
## 换背景 / 回全黑 / 读档前都要走这里 —— 三处漏一处就是画面错位。
func _reset_bg_zoom() -> void:
	_zoom_factor = 1.0
	_zoom_anchor = Vector2(0.5, 0.5)
	_bg.position = Vector2.ZERO


## `@zoom <倍率> [x=] [y=] [dur=]` —— **向某个点推近**背景（锚点不动）。
##   @zoom 1.15                 以画面中心为锚点放大到 1.15 倍，默认 1 秒
##   @zoom 1.15 x=0.75 y=0.25   锚点在第一象限中心偏右（x/y 是 0~1 归一化）
##   @zoom reset                回到原构图
##
## 【锚点是怎么固定的】`BG` 是 `centered = false` 的 Sprite2D，缩放绕**左上角**。
## 想让画面上的点 `p` 缩放后还落在 `p`，就把节点整体挪 `p × (1 − 倍率)`。
## `p = 锚点 × 设计分辨率`。倍率 > 1 时偏移是负的（图往左上角拉），所以
## 画面右/下边缘不会露出黑底 —— 前提是倍率 ≥ 1。
##
## ⚠️ 倍率**是在基准缩放上乘**，不是叠加在上一次的结果上（否则连着两次就爆）。
## ⚠️ 这是协程，`_exec()` 里必须 `await`：推近期间点击被吃掉（和 `@bg fade` 同待遇）。
func _do_zoom(d: Dictionary) -> void:
	var first: String = _arg(d, 0, "reset").strip_edges().to_lower()
	var factor: float = 1.0 if first == "reset" else _num(d, 0, 1.0)
	# 低于 1 也行（拉远），但不许 ≤ 0 —— 那会把图缩成一条线。
	factor = maxf(factor, 0.05)
	_zoom_factor = factor
	_zoom_anchor = Vector2(
			clampf(_kv_num(d, "x", 0.5), 0.0, 1.0),
			clampf(_kv_num(d, "y", 0.5), 0.0, 1.0))
	var dur: float = _dur(d, "zoom")
	# 没有背景可推（黑屏段）—— 照样记状态，等背景上来时不会莫名其妙跳一下。
	if _bg.texture == null or dur <= 0.0:
		_apply_zoom_transform()
		return
	var to: Dictionary = zoom_transform(_bg_base_scale, factor, _zoom_anchor)
	var tw: Tween = create_tween()
	tw.set_parallel(true)
	tw.set_trans(Tween.TRANS_SINE)
	tw.tween_property(_bg, "scale", to["scale"], dur)
	tw.tween_property(_bg, "position", to["position"], dur)
	await tw.finished


## 按当前 `_zoom_factor` / `_zoom_anchor` **瞬时**摆好背景（不补间）。
## 读档用 —— 玩家刚看过这一幕，不用再推一遍。
func _apply_zoom_transform() -> void:
	var to: Dictionary = zoom_transform(_bg_base_scale, _zoom_factor, _zoom_anchor)
	_bg.scale = to["scale"]
	_bg.position = to["position"]


## `@zoom` 的落点：`{scale, position}`。**纯函数**，单测直接对拍
## （锚点算错的表现是「推近以后画面偏了」，不报错，只能看）。
##
## `BG` 是 `centered = false` 的 Sprite2D，缩放绕**左上角**：
## 画面上的点 `p` 缩放后会跑到 `p × 倍率`，所以把节点往回挪 `p × (1 − 倍率)`，
## 那个点就还钉在原地。`p` = 归一化锚点 × 设计分辨率。
static func zoom_transform(base_scale: Vector2, factor: float, anchor: Vector2) -> Dictionary:
	var p: Vector2 = Vector2(
			clampf(anchor.x, 0.0, 1.0) * DESIGN_W,
			clampf(anchor.y, 0.0, 1.0) * DESIGN_H)
	return {"scale": base_scale * factor, "position": p * (1.0 - factor)}


# ===========================================================================
#  终端窗口（@term）
# ===========================================================================

## `@term <子命令> ...` —— 剧情里的「总控电脑」画面。
##
##   @term open [dur=]          打开（`dur` = 淡入秒数；不写就硬切）
##   @term close                关掉并清空
##   @term clear                只清内容，不动可见性
##   @term print <文本...>      刷一行（没有打字机，终端本来就该是「刷」出来的）
##   @term dots <文本...>       刷一行，结尾的点在 `.`/`..`/`...` 之间循环
##   @term progress [total=] [dur=] [done=] [width=]
##                              命令行式进度条；走完在末尾接 `done`（如 success!）
##   @term countdown [dur=]     倒计时行 `Continue in X.Xs / Y.Ys`；走到 0.0s 自动返回
##                              （剧本紧接着 `@morse` 就是「时间到直接切进小游戏」）
##   @term count [total=] [dur=] [done=] [prefix=] [stall_at=] [stall=]
##                              计数行 `input files 0 / 3785`；非线性变速，可在
##                              `stall_at` 处卡 `stall` 秒；走满追加 `done`
##   @term error <文本...>      刷一行**淡红色**的（`ERROR : ...` 那种）
##
## ⚠️ `open` 会把右上角那三个 K/L/O 小控件收起来 —— 整块屏幕已经是电脑画面了，
##    纯黑边角上再浮三个按键提示很出戏。`close`（以及读档恢复）会放回去。
func _do_term(d: Dictionary) -> void:
	if _term == null:
		push_warning("正文：第 %d 行 `@term` 需要场景里有 Terminal 节点，已跳过"
				% int(d.get("line", 0)))
		return
	var cmd: String = _arg(d, 0, "").to_lower()
	var text: String = _term_text(d)
	match cmd:
		"open":
			_show_hints(false)
			var o_dur: float = _t(_kv_num(d, "dur", 0.0))
			if o_dur > 0.0:
				await _term.open(o_dur)
			else:
				_term.open(0.0)
		"close":
			# `dur=` 走黑场：淡到全黑 → 关终端 → 从黑淡入（2026-11-11 加）。
			# 不给 dur（默认 0）= 硬切，老剧本的行为不变。
			# 淡的期间 `_busy` 立起来，免得空格 / 回车把后面的 `@click` 推过去
			# （鼠标本来就被 SceneFader 的黑幕吃掉）；和 `_on_files_quit()` 同一套。
			var c_dur: float = _t(_kv_num(d, "dur", 0.0))
			if c_dur > 0.0:
				_busy += 1
				await _fader.fade_out(c_dur)
				_term.close()
				_show_hints(true)
				await _fader.fade_in(c_dur)
				_busy -= 1
			else:
				_term.close()
				_show_hints(true)
		"clear":
			_term.clear()
		"print":
			_term.add_line(text)
		"dots":
			_term.add_dots_line(text)
		"progress":
			await _term.play_progress(
					_kv_num(d, "total", 249.2),
					_t(_kv_num(d, "dur", TERM_PROGRESS_SEC)),
					_kv(d, "done", ""),
					int(_kv_num(d, "width", TerminalScript.DEFAULT_BAR_WIDTH)))
		"countdown":
			# ⚠️ 快进缩的只是**真实等待**；斜杠右边仍要显示原始时长（10.0s 不能变 2.0s）。
			var cd: float = _kv_num(d, "dur", 10.0)
			await _term.play_countdown(_t(cd), cd)
		"count":
			await _term.play_counter(
					int(_kv_num(d, "total", 0.0)),
					_t(_kv_num(d, "dur", 15.0)),
					_kv(d, "done", "success!"),
					_kv(d, "prefix", "input files"),
					int(_kv_num(d, "stall_at", -1.0)),
					_t(_kv_num(d, "stall", 0.0)))
		"error":
			_term.add_line_colored(text, TerminalScript.COLOR_ERROR)
		_:
			push_warning("正文：第 %d 行 `@term %s` 不认识（支持 open/close/clear/print/dots/progress/countdown/count/error）"
					% [int(d.get("line", 0)), cmd])


## `@term print/dots` 的正文：**第一个位置参数之后的所有 token 用空格拼回去**。
## 解析器按空格切参数，所以 `Waiting missions...` 是两个 token；这里拼回原样。
## ⚠️ 连续多个空格会被压成一个（终端文案里基本用不到）。
static func _term_text(d: Dictionary) -> String:
	var args: Array = d.get("args", [])
	if args.size() <= 1:
		return ""
	var parts: PackedStringArray = []
	for i in range(1, args.size()):
		parts.append(str(args[i]))
	return " ".join(parts)


## 右上角三个小控件（K/O/L）一起显隐。任何一个都可能是 null（可选节点）。
func _show_hints(v: bool) -> void:
	for ui: Node in [_ff_ui, _backlog_ui, _auto_ui]:
		if ui != null:
			ui.visible = v


## `@morse` —— 终端画面上的摩斯密码小游戏。
##
## **会一直等到玩家解开**：没输对只是重开一轮（失败那 1 秒变红），不会跳过。
## 解开后它自己变绿停 2 秒、收起画面，这里才返回 —— 剧本紧接着写
## `@wait 1.0` + `@term dots Loading...` 就是用户要的那段收尾。
##
## ⚠️ 调用它之前**必须先 `@term open`**（那是黑边 + 灰面板），并用
##    `@term clear` 把上面的终端文字擦掉，否则小游戏会和旧命令行叠在一起。
func _do_morse(d: Dictionary) -> void:
	if _morse == null:
		push_warning("正文：第 %d 行 `@morse` 需要场景里有 Morse 节点，已跳过"
				% int(d.get("line", 0)))
		return
	# 终端开着的时候 K/O/L 本来就收着；这里再收一次是防止有人不按套路直接写 @morse。
	_show_hints(false)
	await _morse.play()


## `@files open` / `@files close` —— 文件管理器（浏览 con_files / ex_files）。
## 不阻塞：打开后玩家自己点，剧情继续往下走由后面的 `@click` 或 `@wait` 决定。
## 文件管理器里的 `quit`（在列表页停留 60s 后出现，只有鼠标点得动）：
## **第一次点只问一句**（界面里的 confirm / cancel，见 `file_browser.gd`），
## 这里收到的是 confirm 之后的「确定要走」。
##
## 【淡出淡入（2026-11-10）】文件管理器本身就是一块全屏黑，直接关掉会「啪」地
## 切到监控室。走 `SceneFader` 的黑场：淡到全黑 → 关界面 + 换回监控室 → 从黑淡入。
## 两段各 `FILES_RETURN_FADE_SEC` 秒。淡的期间把 `_busy` 立起来，免得空格 / 回车
## 在这 1 秒里把后面的 `@click` 推过去（鼠标本来就被黑幕吃掉）。
##
## 不推进剧情 —— 后面的 `@click` 还是停在那儿。
func _on_files_quit() -> void:
	# 回到监控室 = 默认**不快进、不自动播放**（用户 2026-11-10 要求）。
	# 进去时已经关过一次（见 `_do_files`），这里再落一次是兜底，幂等。
	_stop_playback_modes()
	_busy += 1
	await _fader.fade_out(FILES_RETURN_FADE_SEC)

	_files.close()
	_files.set_input_locked(false)
	_show_hints(true)
	# 回到**打开文件界面时的那张背景**（`@files open` 记下的）；老剧本没记过就退回监控室。
	var bg_name: String = _files_return_bg
	if bg_name.is_empty():
		bg_name = "monitoring_room-1-0.2"
	var path: String = Assets.background_path(bg_name)
	var tex: Texture2D = null
	if path.is_empty():
		push_warning("`@files` quit：背景 %s 不存在" % bg_name)
	else:
		tex = load(path) as Texture2D
		if tex == null:
			push_warning("`@files` quit：背景 %s 加载失败" % bg_name)
	if tex != null:
		_bg_name = bg_name
		_apply_bg(tex)
		_dialog.set_layout(DialogBoxScript.Layout.OLD)

	# 素材缺失时也要把画面还回来，否则会永远停在黑屏上（和 SceneFader.change_scene
	# 的失败分支同一个道理）。
	await _fader.fade_in(FILES_RETURN_FADE_SEC)
	_busy -= 1
	# 剧本里 `@files awaitquit` 等的就是这个：黑场淡完、场景已经还回来了。
	files_returned.emit()


## 把快进 / 自动播放都关掉 —— **文件管理器的进出口都走这里**（2026-11-10 用户要求）。
##
## 为什么进去也要关、不能只在出来时关：这两个模式是靠 `_process()` 自动翻页的，
## 文件管理器开着的时候剧情并没有停（它只是盖住了画面）。快进/自动会把剧本继续
## 往后推，玩家还在翻文件夹，后面的台词已经演完了。进去关掉，出来自然还是关的。
func _stop_playback_modes() -> void:
	if _ff:
		_toggle_fast_forward()
	if _auto:
		_set_auto(false)


func _do_files(d: Dictionary) -> void:
	if _files == null:
		push_warning("正文：第 %d 行 `@files` 需要场景里有 FileBrowser 节点，已跳过"
				% int(d.get("line", 0)))
		return
	var cmd: String = _arg(d, 0, "open").to_lower()
	match cmd:
		"open":
			_stop_playback_modes()
			_show_hints(false)
			# 记下此刻的背景 —— `quit` 之后要回到这里（不是写死的监控室）。
			_files_return_bg = _bg_name
			# `quit=off`：这次先不给 quit（等 `@files allowquit` 再放出来）。
			# `roots=a,b`：这次虚拟根换成别的目录（不写 = con_files / ex_files）。
			var roots_tok: String = _kv(d, "roots", "").strip_edges()
			var roots: Array[String] = []
			if roots_tok.is_empty():
				roots = FileBrowserScript.ROOTS
			else:
				for part: String in roots_tok.split(",", false):
					var p: String = part.strip_edges()
					if not p.is_empty():
						roots.append(p)
			_files.open(_truthy(_kv(d, "quit", "1")), roots)
		"close":
			_files.close()
			_files.set_input_locked(false)
			_stop_playback_modes()
			_show_hints(true)
		"allowquit":
			# 放开 quit，并把界面**解锁** —— 剧本刚把文本框收掉，玩家要重新能点。
			_files.set_quit_allowed(true)
			_files.set_input_locked(false)
		"waitdir":
			# ⚠️ 参数是**第 1 个**：第 0 个是子命令自己（`waitdir`）。
			await _files_wait_dir(_arg(d, 1, ""))
		"awaitquit":
			# 卡到玩家点 quit、黑场淡完为止（后面的 `@wait 1.0` 才开始计时）。
			if _files.is_open():
				await files_returned
			_files.set_input_locked(false)
		_:
			push_warning("正文：第 %d 行 `@files %s` 不认识（支持 open/close/allowquit/waitdir/awaitquit）"
					% [int(d.get("line", 0)), cmd])


## `@files waitdir <名字>` —— 等玩家进到那个文件夹，然后把界面**锁住**：
## 接下来剧本要在文件界面上放文本框，界面里的按钮不能再吃点击（见
## `file_browser.set_input_locked`）。名字只比最后一段（`final_record`），不分大小写。
func _files_wait_dir(target: String) -> void:
	var want: String = target.strip_edges().to_lower()
	if want.is_empty():
		push_warning("正文：`@files waitdir` 少了文件夹名，已跳过")
		return
	# 玩家可能已经先进去了：先查一次当前目录，别干等一个不会再来的信号。
	if _files.cwd_name() == want:
		_files.set_input_locked(true)
		return
	while _files.is_open():
		var rel: String = await _files.dir_entered
		if rel.get_file().to_lower() == want:
			_files.set_input_locked(true)
			return
	push_warning("正文：`@files waitdir %s` 没等到（界面先关了）" % want)


## `@title` —— 全黑标题卡：整屏黑 + 正中一行大字。
##
##   @title 以我们的名义——   挂上（硬切；不动背景 / 立绘 / 对话框）
##   @title off               收起（硬收）
##   @title off dur=0.4       收起**前先把字淡出**（黑底留着；结局用）
##
## 【为什么懒建】story.tscn 不必加节点 —— 老版本的 story.tscn 副本也能跑
## （和 Terminal / FileBrowser 的「可选节点」同一思路，只是这里直接 new）。
## 层高压在对话框(10)和右上角 K/L/O 提示(20)之上、回顾面板(30)之下：
## 黑屏时那三个提示不该浮在字上，但 L / Esc 还得能用。
## 根节点 mouse_filter = IGNORE：点击照常漏给导演翻页。
func _do_title(d: Dictionary) -> void:
	var body: String = _arg(d, 0, "").strip_edges()
	var low: String = body.to_lower()
	if low == "off" or low.begins_with("off "):
		await _do_title_off(body)
		return
	if low == "flash" or low.begins_with("flash "):
		await _do_title_flash(body)
		return
	_ensure_title()
	# 标题卡期间快进不生效（用户 2026-11-22）；已经开着就先关掉。
	_stop_title_fast_forward()
	_title_bg.color = Color.BLACK
	_title_label.text = body
	# 黑屏**立刻**出来；字先透明，停 0.5s 再淡入（用户 2026-11-22 的要求）。
	# ⚠️ modulate 整个复位（上一次 `flash` 会把它留在黑色）。
	_title_label.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_title.visible = true
	await _wait(_t(TITLE_TEXT_DELAY))
	var tw: Tween = create_tween()
	tw.tween_property(_title_label, "modulate:a", 1.0, _t(TITLE_TEXT_FADE))
	await tw.finished


## `@title off [dur=秒]` —— 收起标题卡。
## 给 `dur=` 时**只淡字**（黑底留着：屏幕本来就是黑的，淡底没有意义），
## 淡完再 `visible = false`。不给 = 立刻收（老行为）。
func _do_title_off(body: String) -> void:
	var off_dur: float = 0.0
	for w: String in body.split(" ", false):
		if w.begins_with("dur="):
			var v: String = w.substr(4)
			if v.is_valid_float():
				off_dur = v.to_float()
	if _title == null:
		return
	if off_dur > 0.0 and _title.visible:
		var tw: Tween = create_tween()
		tw.tween_property(_title_label, "modulate:a", 0.0, off_dur)
		await tw.finished
	_title.visible = false


## 标题卡是不是正亮着。快进的两个入口（`_toggle_fast_forward()` / `_ff_step()`）
## 都靠它判断「这一拍不许快进」。
func _title_visible() -> bool:
	return _title != null and _title.visible


## 标题卡一出来就把快进关掉 —— 黑屏 / 全白那几段是按秒演的。
func _stop_title_fast_forward() -> void:
	if _ff:
		_toggle_fast_forward()


## `@title flash [in=0.4] [gap=0.25] [dur=4] [textstart=3] [textdur=3] [hold=2] <文字...>`
## —— 白光。
##
## 用户 2026-11-22 定的节奏（全按**真实秒数**，不接受快进）：
##   1. 文字淡入 `in` 秒；
##   2. 停 `gap` 秒；
##   3. 背景黑→白 `dur` 秒（白字会慢慢淹没在光里）；
##      背景变白第 `textstart` 秒时，文字开始白→黑，用 `textdur` 秒
##      （**和背景变白并排跑**，不是等全白再变 —— 用户第二次调的就是这个）；
##   4. 背景全白后**不再变黑**；
##   5. 文字变黑后停 `hold` 秒；
##   6. **突然**回到全黑（硬切，没有过渡），卡片留在黑屏上、字是黑的（看不见）。
##
## ⚠️ 这里的时长**故意不走 `_t()`** —— 这一段「不可被快进」。
##    （标题卡开着时 K 本来就被挡掉，这里是第二道保险。）
## 参数写在文字前面；其余 token 用空格拼回正文（文字里带 `=` 也不会被误吃，
## 只要键名不是那六个）。
func _do_title_flash(body: String) -> void:
	var rest: String = body.substr(5).strip_edges()
	var in_dur: float = 0.4
	var gap: float = 0.25
	var dur: float = 4.0
	var text_start: float = 3.0
	var text_dur: float = 3.0
	var hold: float = 2.0
	var text_parts: PackedStringArray = []
	for w: String in rest.split(" ", false):
		var eq: int = w.find("=")
		if eq > 0:
			var k: String = w.substr(0, eq).to_lower()
			var v: String = w.substr(eq + 1)
			if v.is_valid_float():
				if k == "in":
					in_dur = v.to_float()
					continue
				if k == "gap":
					gap = v.to_float()
					continue
				if k == "dur":
					dur = v.to_float()
					continue
				if k == "textstart":
					text_start = v.to_float()
					continue
				if k == "textdur":
					text_dur = v.to_float()
					continue
				if k == "hold":
					hold = v.to_float()
					continue
		text_parts.append(w)
	var text: String = " ".join(text_parts)

	_ensure_title()
	_stop_title_fast_forward()
	_title_bg.color = Color.BLACK
	_title_label.text = text
	# ⚠️ modulate 要整个复位（上一次 flash 把它留在黑色了）。
	_title_label.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_title.visible = true

	# 1. 文字淡入。
	var in_tw: Tween = create_tween()
	in_tw.tween_property(_title_label, "modulate:a", 1.0, in_dur)
	await in_tw.finished

	# 2. 停一下再开始变白。
	await _wait(gap)

	# 3. 黑→白（白字逐渐淹没）；文字从背景变白第 `textstart` 秒开始白→黑。
	#    两条**并排跑**（并行 tween + delay），tween 在最长那条结束时收尾。
	var white_tw: Tween = create_tween()
	white_tw.set_parallel(true)
	white_tw.tween_property(_title_bg, "color", Color.WHITE, dur)
	var text_tw: PropertyTweener = white_tw.tween_property(
			_title_label, "modulate", Color(0.0, 0.0, 0.0, 1.0), text_dur)
	text_tw.set_delay(text_start)
	await white_tw.finished

	# 5. 文字变黑之后停 `hold` 秒。
	await _wait(hold)

	# 6. 突然回到全黑。
	_title_bg.color = Color.BLACK


func _ensure_title() -> void:
	if _title != null:
		return
	_title = Control.new()
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.z_index = 25
	_title.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_title)

	_title_bg = ColorRect.new()
	_title_bg.color = Color.BLACK
	_title_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_title.add_child(_title_bg)

	_title_label = Label.new()
	_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# 字体跟着对话框正文走（font_1-0.2.ttf），阴影参数也照抄 —— 黑底上不描边会糊。
	var text_label: Label = _dialog.get_node("Text") as Label
	_title_label.add_theme_font_override("font", text_label.get_theme_font("font"))
	_title_label.add_theme_font_size_override("font_size", TITLE_FONT_SIZE)
	_title_label.add_theme_color_override("font_color", Color.WHITE)
	_title_label.add_theme_constant_override("shadow_offset_x", 0)
	_title_label.add_theme_constant_override("shadow_offset_y", 2)
	_title_label.add_theme_constant_override("shadow_outline_size", 8)
	_title.add_child(_title_label)

	_title.visible = false


## 把背景的 `modulate.a` 补到 `to_a`。
## `SINE` = 两头慢中间快；线性淡会觉得"起手很突兀"，肉眼差别比想象中大。
func _fade_bg(to_a: float, sec: float) -> void:
	var tw: Tween = create_tween()
	tw.tween_property(_bg, "modulate:a", to_a, sec).set_trans(Tween.TRANS_SINE)
	await tw.finished


## 这一条 `@bg` 要不要淡。认位置参数 `fade`，也认 `fade=1/true/yes`（`=0/false/no/off` 是否）。
static func _bg_wants_fade(d: Dictionary) -> bool:
	var args: Array = d.get("args", [])
	for i in range(1, args.size()):
		if str(args[i]).strip_edges().to_lower() == "fade":
			return true
	var kv: Dictionary = d.get("kv", {})
	if kv.has("fade"):
		return not (str(kv["fade"]).strip_edges().to_lower() in ["0", "false", "no", "off"])
	return false


## 这一条 `@bg` 要不要**交叉溶解**。只认位置参数 `cross` —— 和 `fade` 是两条
## 不同的路：`fade` 是暗场（先淡到黑再亮），`cross` 是两张图对着淡。
static func _bg_wants_cross(d: Dictionary) -> bool:
	var args: Array = d.get("args", [])
	for i in range(1, args.size()):
		if str(args[i]).strip_edges().to_lower() == "cross":
			return true
	return false


## 挂 / 收事件 CG。
##
##   @cg WXG-1-ol              挂上 CG（硬切）
##   @cg WXG-1-ol fade         淡入，用 BG_FADE_SEC
##   @cg WXG-1-ol fade dur=1.2 淡入 1.2 秒
##   @cg none [fade]           收起 CG（回到背景 + 立绘）
##
## 【为什么不是 `@bg`】CG 是**盖在立绘上面**的一层：`CG` 节点的 `z_index = 5`
## （立绘按槽位是 1~3、对话框是 10）。`@bg` 换的是**背景**（在立绘下面），
## 拿它放 CG 会变成「人物立绘飘在 CG 上」。⚠️ 光靠「节点排在 Stage 后面」压不住 ——
## 立绘自己有 z_index，2026-11-03 就是这么被用户看见的。
##
## 【对话框不自动收】CG 是画面，不是换场 —— 台词照常显示在 CG 上。所以这儿**没有**
## `@hidebox` 的惯例；要收框自己写（2026-11-03 用户要求「切换的时候把文本框也下了」）。
##
## 【CG → CG 是交叉溶解，**不是淡到背景**】已经有 CG 时 `@cg <新的> fade` 把旧图挪到
## `CGSwap` 那层、新图放在 `CG` 层，两条 alpha 同时反向跑（旧的 1→0、新的 0→1）。
## ⚠️ **不能**沿用 `_do_bg()` 那种「先淡到 0 再淡入」：CG 底下垫着的是**背景图**，
## 淡到 0 的那几帧会把背景（`corner-1-0.1`）露出来 —— 用户 2026-11-03 的原话是
## 「cg 切 cg 的时候不要再调一次 background 了」。两张图必须**重叠着换**。
## 场景里没有 `CGSwap` 节点时退回两半程（能看，但会闪一下背景）。
##
## 【和 `@bg` 一样是协程】淡入淡出期间 `_state` 是 RUNNING，点击被吃掉。
func _do_cg(d: Dictionary) -> void:
	var cg_name: String = _arg(d, 0, "")
	if _cg == null:
		push_warning("正文：第 %d 行 场景里没有 `CG` 节点，`@cg %s` 跳过"
				% [int(d.get("line", 0)), cg_name])
		return
	# 特例：`@cg none` = 收起。
	if Assets.is_no_cg(cg_name):
		await _do_cg_none(d)
		return
	var path: String = Assets.cg_path(cg_name)
	if path.is_empty():
		push_warning("正文：第 %d 行 CG `%s` 不存在，跳过" % [int(d.get("line", 0)), cg_name])
		return
	var tex: Texture2D = load(path) as Texture2D
	if tex == null:
		push_warning("正文：CG %s 加载失败" % path)
		return

	_cg_name = cg_name
	# —— 有 CG 就等于「画面有图了」：对话框换成 OLD 版面（名字 / 所属要能显示）。
	#    BLACK 那套白线是给**还没有图**的黑屏用的。本章结尾正是「黑屏上淡入 CG」，
	#    不切的话二严的台词会没有名字。惯例是 `@cg` 前先 `@hidebox`，所以这里
	#    不做淡入（框收着的时候换版面看不见）。
	_dialog.set_layout(DialogBoxScript.Layout.OLD)
	var dur: float = _t(_kv_num(d, "dur", BG_FADE_SEC))
	if not _bg_wants_fade(d) or dur <= 0.0:
		_apply_cg(tex)
		return
	# 已经在挂着一张：两张图**重叠着**换，别淡到背景上去（见函数头）。
	if has_cg() and _cg_swap != null:
		await _crossfade_cg(tex, dur)
		return
	if has_cg():
		# 没有 `CGSwap` 节点时的退路：只能先淡掉旧的（会露一瞬间背景）。
		await _fade_cg(0.0, dur)
	_apply_cg(tex)
	_cg.modulate.a = 0.0
	await _fade_cg(1.0, dur)


## `@cg none` —— 收起 CG，露出下面的背景和立绘。
## 没挂 CG 时直接返回（不报错：剧本里多写一条收尾不该打断演出）。
func _do_cg_none(d: Dictionary) -> void:
	if _cg == null or _cg.texture == null:
		return
	var dur: float = _t(_kv_num(d, "dur", BG_FADE_SEC))
	if _bg_wants_fade(d) and dur > 0.0:
		await _fade_cg(0.0, dur)
	_clear_cg()
	# 收起 CG 之后：底下还有背景 → 保持 OLD；本来就是黑屏（`@bg none`）→ 回 BLACK。
	_dialog.set_layout(DialogBoxScript.Layout.OLD if _bg.texture != null
			else DialogBoxScript.Layout.BLACK)


## 换 CG 贴图 + 定缩放。**瞬时**，不含淡入淡出（同 `_apply_bg`）。
func _apply_cg(tex: Texture2D) -> void:
	_cg.texture = tex
	_cg.visible = true
	_cg.modulate.a = 1.0
	var size: Vector2 = tex.get_size()
	if size.x > 0.0:
		var k: float = 1280.0 / size.x
		_cg.scale = Vector2(k, k)


## 现在屏幕上有没有挂着 CG（`_cg` 是可选节点，场景里没有就是 false）。
func has_cg() -> bool:
	return _cg != null and _cg.texture != null


func _clear_cg() -> void:
	_cg_name = ""
	if _cg_swap != null:
		_cg_swap.texture = null
		_cg_swap.visible = false
		_cg_swap.modulate.a = 1.0
	if _cg == null:
		return
	_cg.texture = null
	_cg.visible = false
	_cg.modulate.a = 1.0


## CG → CG：旧图留在 `CGSwap` 层淡出、新图在 `CG` 层淡入，两条 alpha 反向同时跑。
## **不经过背景** —— 这是它和 `_do_bg()` 「淡到 0 再淡入」唯一的区别，也是它存在的理由。
func _crossfade_cg(tex: Texture2D, dur: float) -> void:
	# 旧图的贴图 / 缩放 / 当前 alpha **原样**搬到备用层：中途不能有一帧空画面。
	_cg_swap.texture = _cg.texture
	_cg_swap.scale = _cg.scale
	_cg_swap.modulate.a = _cg.modulate.a
	_cg_swap.visible = true

	# 新图**不淡入**，直接整张垫在下面；只把上面那张旧图淡掉。
	# ⚠️ 两边同时反向淡是不行的：两层都半透明时，底下垫着的**背景**会从缝里漏出来
	# （中点最多漏 25%）—— 那就又变成「调了一次 background」。
	_apply_cg(tex)
	var tw: Tween = create_tween()
	tw.tween_property(_cg_swap, "modulate:a", 0.0, dur).set_trans(Tween.TRANS_SINE)
	await tw.finished
	_cg_swap.texture = null
	_cg_swap.visible = false
	_cg_swap.modulate.a = 1.0


## `@bg … cross` —— 背景**交叉溶解**：旧图搬到 `CGSwap` 层淡出，新图整张垫在
## `BG` 层、**不淡入**（两层同时半透明会在中点透出黑底，同 `_crossfade_cg`）。
##
## 旧图连**当前 scale / position** 一起搬（`@zoom` 过也要照着走），否则淡出途中
## 构图会跳。`CGSwap` 平时 z=5（压立绘）；这里临时降到 0 —— 和 `BG` 同层时树里
## 靠后的 `CGSwap` 盖住背景，但立绘（z 1~3）仍然压在它上面。
func _crossfade_bg(tex: Texture2D, dur: float) -> void:
	_cg_swap.z_index = 0
	_cg_swap.texture = _bg.texture
	_cg_swap.scale = _bg.scale
	_cg_swap.position = _bg.position
	_cg_swap.modulate.a = _bg.modulate.a
	_cg_swap.visible = true

	_apply_bg(tex)
	_bg.modulate.a = 1.0
	_dialog.set_layout(DialogBoxScript.Layout.OLD)

	var tw: Tween = create_tween()
	tw.tween_property(_cg_swap, "modulate:a", 0.0, dur).set_trans(Tween.TRANS_SINE)
	await tw.finished
	_cg_swap.texture = null
	_cg_swap.visible = false
	_cg_swap.modulate.a = 1.0
	_cg_swap.z_index = 5


## 把 CG 的 `modulate.a` 补到 `to_a`。曲线和 `_fade_bg()` 一致（SINE）。
func _fade_cg(to_a: float, sec: float) -> void:
	var tw: Tween = create_tween()
	tw.tween_property(_cg, "modulate:a", to_a, sec).set_trans(Tween.TRANS_SINE)
	await tw.finished


## 放音频。名字是 `sfx/` 或 `audio/` 下的文件名（不带扩展名，见 `Assets.sfx_path`）。
##
## `wait_mode` 决定**要不要等它**（`@sfx <名> wait=…`）：
##   * 不写 / 空         → 不等，放完就走（老行为，短音效用这个）
##   * `wait=len`        → 等**整段播完**（`full` / `all` 同义）—— 「播放后再往下」
##   * `wait=1.5`        → 等 1.5 秒（比音频短时用，或音频比需要长时截断）
## 认不出来的 `wait=` 会 **push_warning 并按「不等」处理** —— 静默变成不等，
## 演出会「音频还在响就把下一句推出来」，而且不报错，很难查（同 `@shake` 的 `wait=`）。
##
## ⚠️ 等待期间 `_state` 是 RUNNING，点击被第 ③ 支吃掉 —— 和 `@wait` 一个待遇。
func _do_sfx(sfx_name: String, wait_mode: String = "") -> void:
	var path: String = Assets.sfx_path(sfx_name)
	if path.is_empty():
		push_warning("正文：音频 `%s` 不存在，跳过" % sfx_name)
		return
	var stream: AudioStream = load(path) as AudioStream
	if stream == null:
		push_warning("正文：音频 %s 加载失败" % path)
		return
	_sfx_player.stream = stream
	_sfx_player.play()

	# ⚠️ **这里故意不套 `_t()`** —— 快进只快进「动作」，音频照旧整段播完。
	# 站台广播那种「播完才往下」的演出被快进吃掉的话，玩家会只听到半句、
	# 后面那行字跟着就飞过去了（2026-10-06 用户明确要的：音频正常演）。
	var w: float = _sfx_wait_seconds(wait_mode, stream.get_length())
	if w < 0.0:
		push_warning("正文：`@sfx %s` 的 `wait=%s` 认不出来（写 `len` 或秒数），当「不等」处理"
				% [sfx_name, wait_mode])
		return
	if w > 0.0:
		await _wait(w)


## `@sfx` 的 `wait=` → 等多少秒。
##   `""`（没写）→ `0.0`（不等）          `len`/`full`/`all` → 整段时长
##   秒数        → 那个数                 **认不出来 → `-1.0`**（调用方报警告，别静默当 0）
##
## 抽成静态纯函数是为了能单测：「`wait=len` 被读成 0」的表现是「音频还没放完
## 下一句就出来了」—— 不报错，只有盯着看才发现（和 `@shake` 的 `wait=` 同一类坑）。
static func _sfx_wait_seconds(token: String, length: float) -> float:
	var t: String = token.strip_edges().to_lower()
	if t.is_empty():
		return 0.0
	if t in ["len", "full", "all"]:
		return maxf(length, 0.0)
	if t.is_valid_float():
		return maxf(t.to_float(), 0.0)
	return -1.0


## `@speed 60` 改打字速度，`@speed reset` 回默认。
func _do_speed(tok: String) -> void:
	if tok.to_lower() == "reset":
		_dialog.chars_per_second = _speed_home
		return
	_dialog.chars_per_second = maxf(1.0, tok.to_float())


## `@name <角色码> <显示名> [所属]` —— **从这句起**改台词行的显示名（不改 cast.txt）。
## `@name LL reset` 恢复角色表里的原名。
##
## 用途：角色在章节中途才报出真名（现在 `LL` 在 cast.txt 里一直写「？？？」，
## 自我介绍那一拍才用 `@name ll 铃兰 罗德岛` 揭晓）。改 cast.txt 是**整章生效**的，
## 会把前面出场的「？？？」也一起剧透掉。
##
## `_name_override` 里存的是 `{码: {name, affil}}`，会进存档快照 —— 否则读档之后
## 显示名会退回 cast.txt 的原名；不会再往前重跑一遍指令，所以必须存下来。
func _do_name(d: Dictionary) -> void:
	var code: String = _arg(d, 0, "").strip_edges().to_upper()
	if code.is_empty():
		return
	if not _cast.has(code):
		push_warning("正文：第 %d 行 `@name` 的角色码 `%s` 不在角色表里，跳过"
				% [int(d.get("line", 0)), code])
		return
	var disp: String = _arg(d, 1, "")
	if disp.to_lower() == "reset":
		_name_override.erase(code)
		return
	if disp.is_empty():
		return
	var affil: String = _arg(d, 2, str(_cast[code].get("affil", "")))
	# 颜色跟着角色码走，不跟着「这次显示名」走 —— 不改名的时候也照样要上色。
	_name_override[code] = {"name": disp, "affil": affil,
			"color": str(_cast[code].get("color", ""))}


## `@size 40` 把正文放大到 40px，`@size reset` 回默认（28px）。
## ⚠️ 和 `@speed` 一样是**持续生效**的：影响之后所有台词，不是单独一句。
##    喊完记得再写一条 `@size reset`，不然后面整章都是大字。
func _do_size(tok: String) -> void:
	if tok.to_lower() == "reset":
		_dialog.set_text_size(0)
		return
	_dialog.set_text_size(int(round(tok.to_float())))


## 显示一句。说话人命中角色表 → 显名字 + 所属并高亮他；否则当旁白（不显名字）。
func _show_line(d: Dictionary) -> void:
	var speaker: String = str(d.get("speaker", ""))
	var body: String = str(d.get("body", ""))
	# 回顾面板要显示的说话人名字（旁白 = 空）。**跟对话框显的是同一个字符串** ——
	# 分开算的话将来改了角色表的取名规则，正文和回顾会对不上。
	var shown_name := ""
	var affil := ""
	var color_tok := ""
	if speaker.is_empty():
		# 旁白：名字/所属留空。（计划开放问题 6：要不要整行隐藏名字，等你看到效果再定）
		_dialog.show_line(body, "", "")
	else:
		# `@name` 改过的先用覆盖值，否则用角色表里的原名。
		var info: Dictionary = _name_override.get(speaker, _cast.get(speaker, {}))
		shown_name = str(info.get("name", speaker))
		affil = str(info.get("affil", ""))
		color_tok = str(info.get("color", ""))
		_dialog.show_line(body, shown_name, affil, Assets.name_color(color_tok))
		_stage.focus_on(speaker)
	_dialog.visible = true
	# 记事。**放在最后** —— 上面任何一步改主意（比如将来「旁白不进回顾」），
	# 都只动这一行，不会记出半条没显示成的台词。
	# 回顾面板显示**去掉旁注标记**的正文：`{牙嘞|孩子}` 里的「孩子」只该以
	# 小字出现在对话框里，回顾里不该露出花括号。（存档快照仍存原文，读档能还原旁注。）
	_history.append({"speaker": shown_name, "body": DialogBoxScript.strip_ruby(body)})
	# 存档用：这一句的**显示态**（含所属，回顾里不记它）+ 打一个停点快照。
	_current_line = {"speaker": shown_name, "affil": affil, "body": body,
			"color": color_tok}
	_update_stop()


# ===========================================================================
#  存档 / 读档
# ===========================================================================
#
# 【一句话】「存档 = 停点快照，读档 = 把快照摆回屏幕上」。
# 快照里全是**普通数据**（字典 / 数组 / 字符串 / 数字），没有 Node 引用 ——
# 所以它能直接 `JSON.stringify` 落盘，也能跨场景用。
#
# 【为什么快照只打在停点上】见 `_stop` 的注释：玩家随时可能按 Esc，
# 而演出中途的 alpha / 位置是「过渡态」，存下来读回去就是一张半透明的脸。
# 停点（等点击的那一刻）上一切都是定值。

## 现在这一刻的状态。**只在停点上调用**（`_show_line()` / `_pump()` 的 `click` 分支）。
func _snapshot_now() -> Dictionary:
	return {
		# 存在哪份剧本里 —— 读档时要靠它把**结局档**恢复回 `ending.txt` 的指令表，
		# 拿默认章节的 index 去读会对错行（2026-11-24）。
		"chapter": _chapter_path,
		"index": _index,
		"bg": _bg_name,
		"cg": _cg_name,
		"stage": _stage.to_dict(),
		"line": _current_line.duplicate(true),
		"history": _history.slice(maxi(0, _history.size() - SM.HISTORY_CAP)),
		# 推近构图跟着背景一起存 —— 不存的话，玩家在推近后的画面上存档、
		# 读回来会「镜头突然拉远」，像换了一幕。
		"zoom": {"factor": _zoom_factor, "x": _zoom_anchor.x, "y": _zoom_anchor.y},
		# 终端窗口也是画面的一部分：开着终端存档，读回来得还是那屏命令行。
		"term": _term.to_dict() if _term != null else {},
		"layout": _dialog.layout(),
		"dialog_visible": _dialog.visible,
		"speed": _dialog.chars_per_second,
		"names": _name_override.duplicate(true),
	}


func _update_stop() -> void:
	_stop = _snapshot_now()


## 交给 `SaveManager.save_current()` 的东西。**什么都不写死**（时间、游玩时长、
## 格式版本都由 SaveManager 补），这边只负责「正文此刻长什么样」。
func to_save() -> Dictionary:
	var d: Dictionary = _stop.duplicate(true)
	if d.is_empty():
		# 开场那句还没出来（黑幕散到一半就按 Esc）—— 退化成实时快照。
		# 这时台上什么都没有，实时和停点没区别。
		d = _snapshot_now()
	d["chapter"] = _chapter_path
	return d


## 存档卡上的那张图。**用背景图，不截屏** —— 理由见 `save_manager.gd` 的文件头。
## 开场全黑时没有背景，就存一张纯黑。
func _thumbnail_image() -> Image:
	# 挂着 CG 时缩略图用 CG —— 玩家看到的就是那张图，拿背景会「货不对板」。
	var tex: Texture2D = _cg.texture if has_cg() else _bg.texture
	if tex == null:
		var blank: Image = Image.create_empty(
				SM.THUMB_W, SM.THUMB_H, false, Image.FORMAT_RGBA8)
		blank.fill(Color(0.0, 0.0, 0.0, 1.0))
		return blank
	var src: Image = tex.get_image()
	if src == null:
		return null
	return SM.fit_image(src, SM.THUMB_W, SM.THUMB_H)


## 读档：把快照摆回屏幕上。**不跑任何演出**（不淡入、不打字）——
## 玩家刚刚才看过这一幕，再演一遍只是等。
func _restore(d: Dictionary) -> void:
	var chapter: String = str(d.get("chapter", _chapter_path))
	if chapter != _chapter_path:
		push_warning("存档来自 `%s`，当前是 `%s` —— 进度号可能对不上"
				% [chapter, _chapter_path])

	_index = clampi(int(d.get("index", 0)), 0, _directives.size())

	# 背景：存的是素材名，这里重新解析成路径。
	_bg_name = str(d.get("bg", ""))
	var tex: Texture2D = null
	if not _bg_name.is_empty():
		var p: String = Assets.background_path(_bg_name)
		if not p.is_empty() and ResourceLoader.exists(p):
			tex = load(p) as Texture2D
	if tex != null:
		_apply_bg(tex)
		_bg.modulate.a = 1.0
	else:
		_bg.texture = null
		_bg.modulate.a = 0.0

	# 推近构图（`@zoom` 的落点）。老存档没有这个键 → 1.0 = 原位，不报错。
	# 走瞬时版本：读档不演推近，玩家刚看过这一幕。
	_reset_bg_zoom()
	var z: Dictionary = d.get("zoom", {})
	_zoom_factor = maxf(float(z.get("factor", 1.0)), 0.05)
	_zoom_anchor = Vector2(
			clampf(float(z.get("x", 0.5)), 0.0, 1.0),
			clampf(float(z.get("y", 0.5)), 0.0, 1.0))
	_apply_zoom_transform()

	# 终端窗口（`@term`）。老存档没有这个键 → 空字典 = 关着。
	# 右上角的 K/O/L 小控件跟着终端可见性一起放 —— `@term open` 时收了起来，
	# 读回来要是终端还开着，它们也不该冒出来。
	if _term != null:
		_term.restore(d.get("term", {}))
		_show_hints(not _term.visible)

	# CG：同背景，存的是素材名。读档时直接摆回去，不演淡入。
	_cg_name = str(d.get("cg", ""))
	var ctex: Texture2D = null
	if not _cg_name.is_empty():
		var cp: String = Assets.cg_path(_cg_name)
		if not cp.is_empty() and ResourceLoader.exists(cp):
			ctex = load(cp) as Texture2D
	if ctex != null and _cg != null:
		_apply_cg(ctex)
	else:
		_clear_cg()

	_stage.restore(d.get("stage", []))

	# 游玩时长接着这一档往下数（否则读档后「本次开机」的时长会盖掉存档里的）。
	SaveManager.set_playtime(float(d.get("playtime", 0.0)))

	_history.clear()
	for h: Dictionary in d.get("history", []):
		_history.append(h)

	# `@name` 改过的显示名 —— 不恢复的话读档后名字会退回 cast.txt 的原名。
	_name_override.clear()
	var names: Dictionary = d.get("names", {})
	for k in names:
		if names[k] is Dictionary:
			_name_override[str(k)] = (names[k] as Dictionary).duplicate(true)

	# 版面：有背景就是 `OLD`，全黑就是 `BLACK`。**按存档里记的来**，
	# 不从「有没有背景」重推 —— 那是另一条真相，迟早和存档对不上。
	_dialog.set_layout(int(d.get("layout", DialogBoxScript.Layout.OLD)))
	var cps: float = float(d.get("speed", 0.0))
	if cps > 0.0:
		_dialog.chars_per_second = cps

	var line: Dictionary = d.get("line", {})
	if line.is_empty():
		# 停在 `@click` 上：没有台词，框该是收着的。
		_current_line = {}
		_dialog.visible = bool(d.get("dialog_visible", false))
	else:
		_dialog.visible = true
		_dialog.show_line(str(line.get("body", "")), str(line.get("speaker", "")),
				str(line.get("affil", "")), Assets.name_color(str(line.get("color", ""))))
		# 秒显：读档不该再把这一句一个字一个字打一遍。
		_dialog.skip()
		# ⚠️ **必须补上 `_current_line`** —— 它是「当前这句的显示态」，`_show_line()`
		# 里设的；读档这条路绕过了它，不补的话紧接着再存一次会把台词存成空的。
		_current_line = {
			"speaker": str(line.get("speaker", "")),
			"affil": str(line.get("affil", "")),
			"body": str(line.get("body", "")),
			"color": str(line.get("color", "")),
		}

	# 存档点一律是停点，所以恢复出来就是「等点击」：下一次点击 `_pump()`，
	# 从 `_index` 接着往下跑。
	_state = State.WAITING_CLICK
	_update_stop()


## 侧边栏里选了「读取」→ 记下槽位、收干净、**重载正文场景**。
##
## ⚠️ 为什么是「重载场景」而不是就地恢复：舞台上的立绘是 `story_stage` 动态造的，
## 就地恢复还要考虑「正在跑的 tween」「半截的动画」等等；重载一个干净场景，
## 再按快照摆一遍，是**唯一不会留下残余状态**的做法。慢半秒，但不会出鬼。
func _on_load_requested(slot: int) -> void:
	if _state == State.ENDED:
		return
	_state = State.ENDED
	SaveManager.request_load(slot)
	if _pause:
		# 侧边栏还开着的话会一直挂在黑场上面 —— 先收干净（顺带解暂停）。
		_pause.hide_now()
	get_tree().paused = false
	_fader.change_scene(get_tree().current_scene.scene_file_path)


func _goto_menu(to: String = MENU) -> void:
	if _state == State.ENDED:
		return
	# 置 ENDED 让残留点击全落在「不是等点击」那一支，不再推进。
	_state = State.ENDED
	# ⚠️ **绝不 await** —— SceneFader 是 autoload，await 它会在换场景时吊死协程。
	_fader.change_scene(to)


## `@end <场景> fadein=秒` —— 从**全黑**进新场景（3D 关那种）。
##
## 和 `_goto_menu()` 一样置 ENDED、**绝不 await**。区别只在换场方式：没有淡出段
## （上一拍本来停在黑屏上），淡入自己定长，且淡入期间锁住角色操作
## （见 `SceneFader.enter_scene()`）。
func _goto_scene(to: String, fade_in_sec: float) -> void:
	if _state == State.ENDED:
		return
	_state = State.ENDED
	_fader.enter_scene(to, fade_in_sec)


# ===========================================================================
#  参数取值（都是静态的，好单测）
# ===========================================================================

static func _arg(d: Dictionary, i: int, fallback: String) -> String:
	var args: Array = d.get("args", [])
	if i < args.size() and str(args[i]).strip_edges() != "":
		return str(args[i]).strip_edges()
	return fallback


static func _kv(d: Dictionary, key: String, fallback: String) -> String:
	var kv: Dictionary = d.get("kv", {})
	return str(kv[key]) if kv.has(key) else fallback


## 键值参数的「是 / 否」。不写 = fallback（调用方给）；写 `=0/off/no/false/不` 是否。
static func _truthy(tok: String) -> bool:
	return not (tok.strip_edges().to_lower() in ["0", "off", "no", "false", "n", "不"])


static func _num(d: Dictionary, i: int, fallback: float) -> float:
	var args: Array = d.get("args", [])
	if i < args.size():
		var s: String = str(args[i])
		if s.is_valid_float():
			return s.to_float()
	return fallback


static func _kv_num(d: Dictionary, key: String, fallback: float) -> float:
	var kv: Dictionary = d.get("kv", {})
	if kv.has(key) and str(kv[key]).is_valid_float():
		return str(kv[key]).to_float()
	return fallback


## 键值对里的布尔：`0/false/no/off` 为假，其余（`1/true/yes/on`）为真。
## **没写、或者写成空的 `key=`，一律用 `fallback`** —— 空值多半是漏打了右边，
## 这时候按默认走比按「假」走安全（对 `wait=` 来说默认是「等」，不会静默改手感）。
## 认法和 `_bg_wants_fade()` 一致，别两边长出两套。
static func _kv_true(d: Dictionary, key: String, fallback: bool) -> bool:
	var kv: Dictionary = d.get("kv", {})
	if not kv.has(key):
		return fallback
	var s: String = str(kv[key]).strip_edges().to_lower()
	if s.is_empty():
		return fallback
	return not (s in ["0", "false", "no", "off"])


## 多出来的键值对（`enter=slid` 这种笔误）报出来，**不静默**。
static func _warn_extra_kv(d: Dictionary) -> void:
	var allowed: Array = KV_ALLOWED.get(d.op, [])
	var kv: Dictionary = d.get("kv", {})
	for k: String in kv:
		if not allowed.has(k):
			push_warning("正文：第 %d 行 `@%s` 不认识参数 `%s`（支持：%s）"
					% [int(d.get("line", 0)), d.op, k,
					"、".join(allowed) if not allowed.is_empty() else "无"])


## 按快进缩放一段时长。**`<= 0` 一律原样返回。**
##
## 那条早退不是「顺手省事」，是两个都有意义的边界：
##   * `-1` 是「没写 `dur=`」的哨兵，缩成 `-0.2` 碰巧还是负数、行为没坏，
##     但那是运气不是设计（`stage._use()` 认的是 `< 0`，改成 `<= -1` 就炸）
##   * `0` 是「硬切」。0 乘多少都是 0，早退只是别绕一圈
##
## ⚠️ 哨兵**不能就这么传给 stage** —— 「用你的默认值」= `fade_dur` 0.7 秒，
## 那是**没被缩过的**。所以取时长一律走 `_dur()`，它先把哨兵换成默认值再进来。
func _t(sec: float) -> float:
	if sec <= 0.0 or not _ff:
		return sec
	return sec * ff_time_scale(GameSettings.ff_speed_scale)


## 快进的**演出缩放**：1x（默认）= `FF_TIME_SCALE`（0.2，五倍速）。
## 设置里调快 → 更小；调慢 → 放大，但**封顶 1.0** —— 比正常演出还慢就不叫快进了，
## 慢速快进只是「两句之间等得久一点」（见 `ff_step_sec`）。纯函数，好单测。
static func ff_time_scale(speed_scale: float) -> float:
	return minf(FF_TIME_SCALE / maxf(speed_scale, 0.01), 1.0)


## 快进时**两句之间的间隔**：默认 `FF_STEP_SEC`，按倍率反比缩放。
## 0.1x → 0.8s（慢吞吞地翻），3x → 约 0.027s（几乎连着翻）。纯函数。
static func ff_step_sec(speed_scale: float) -> float:
	return FF_STEP_SEC / maxf(speed_scale, 0.01)


## 取一条指令的 `dur=`（秒），**已按快进缩放**。所有取时长的分支都该走这里。
##
## 没写 `dur=` 时先把哨兵换成 `stage` 的默认值再缩 —— 直接缩哨兵的话，
## `@show gz`（不写 dur）在快进时还是慢慢淡 0.7 秒，正是要避免的「快进没动动作」。
## 默认值只有 stage 知道（`show` 按 `enter` 分走 `slide_dur` / `fade_dur`），
## 所以问它拿，不在这边重推一遍。
func _dur(d: Dictionary, op: String, enter: String = "fade") -> float:
	var raw: float = _kv_num(d, "dur", -1.0)
	return _t(raw if raw >= 0.0 else _stage.default_dur_for(op, enter))


func _wait(sec: float) -> void:
	if sec <= 0.0:
		return
	# ⚠️ 第二个参数 `process_always = false` **不能省**（2026-11-01 加暂停菜单时补的）：
	# 默认是 true，SceneTreeTimer **无视 `get_tree().paused`** —— 那样侧边栏开着时
	# `@wait` 照样走完，剧情在黑糊糊的菜单背后继续往下推。
	await get_tree().create_timer(sec, false).timeout


# ---- 调试/测试用 ----

## 当前状态名 + 进度，排障时一眼能看出卡在哪。
func debug_state() -> String:
	return "state=%s index=%d/%d" % [
		State.keys()[_state], _index, _directives.size()]


func directives() -> Array[Dictionary]:
	return _directives


func current_state() -> int:
	return _state
