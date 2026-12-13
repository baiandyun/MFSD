extends Control
## 主菜单。
##
## 接了两个：「退出游戏」真退；「继续游戏」按有没有存档自动置灰。
## 「新游戏」现在进第一章正文（`scenes/story.tscn`）；「设置」开设置面板
## （`scenes/settings_panel.tscn`，和游戏内共用，2026-11-24）。
##
## 信号在代码里接、不在编辑器里点连接：连接写进 .tscn 的 [connection] 段以后，
## 节点改名只会给个软警告，很容易漏；写在这儿，路径一断启动就直接报错。
## `$` 路径失效时 _ready() 会炸得很大声，这正是想要的。

## 正文场景。
const STORY := "res://scenes/story.tscn"

const SceneFaderScript := preload("res://scripts/scene_fader.gd")
## 全局设置（显示模式 / 分辨率 / 文本速度 / 快进速度）。
const GameSettings := preload("res://scripts/game_settings.gd")
## 存 / 读档面板。标题画面只用它的**读**模式（`ContinueGame` 开它）。
const SavePanelScript := preload("res://scripts/save_panel.gd")
## 设置面板。和游戏内共用同一份场景，宿主只负责开 + 收 Esc。
const SettingsPanelScript := preload("res://scripts/settings_panel.gd")

@onready var _new_game_button: Button = $MenuPanel/Menu/NewGame
@onready var _continue_button: Button = $MenuPanel/Menu/ContinueGame
@onready var _settings_button: Button = $MenuPanel/Menu/Settings
@onready var _quit_button: Button = $MenuPanel/Menu/QuitGame
@onready var _fader: SceneFaderScript = get_node("/root/SceneFader")
## **可选**节点（同侧边栏那套）：场景里没有它就是 null，
## 「继续游戏」退回「点了没反应」，别的功能不受影响。
@onready var _save_panel: SavePanelScript = get_node_or_null("SavePanel") as SavePanelScript
## 同上，**可选**。
@onready var _settings_panel: SettingsPanelScript = \
		get_node_or_null("SettingsPanel") as SettingsPanelScript


func _ready() -> void:
	# 显示设置：进主菜单时套一次（窗口尺寸 / 全屏）。设置面板里改完也会立刻套。
	GameSettings.ensure_loaded()
	GameSettings.apply_display()
	_new_game_button.pressed.connect(_on_new_game_pressed)
	_continue_button.pressed.connect(_on_continue_pressed)
	_settings_button.pressed.connect(_on_settings_pressed)
	_quit_button.pressed.connect(_on_quit_pressed)
	if _save_panel:
		_save_panel.load_requested.connect(_on_load_requested)
	refresh_continue_button()


## 「继续游戏」本质上是「读档」，没档可读就没意义 —— 置灰、点不动，
## 鼠标也别再变手型（不然光标在骗人）。
## ⚠️ 「有没有档」问 `SaveManager`，别自己找文件 —— 存档有几个槽、放在哪，
## 只有那一层知道（以前这里和侧边栏各写一份 `SAVE_PATH`，改一边忘一边）。
func refresh_continue_button() -> void:
	var has_save: bool = SaveManager.any_save()
	_continue_button.disabled = not has_save
	_continue_button.mouse_default_cursor_shape = \
			Control.CURSOR_POINTING_HAND if has_save else Control.CURSOR_ARROW


## 「继续游戏」→ 打开读档面板（不是直接读最近那档）。
## 为什么不直接读：那样**从标题画面就没有任何办法读旧档** ——
## 存档有 6 个槽，玩家存过两档、想回到前一个，只能先进游戏再按 Esc。
## 面板打开时已经**默认选中最近那一档**（见 `save_panel._default_slot()`），
## 所以「接着上次玩」仍旧是两步：继续游戏 → 读取。
func _on_continue_pressed() -> void:
	if _save_panel:
		_save_panel.open(SavePanelScript.Mode.LOAD)


## 「设置」→ 设置面板（文本播放速度）。和游戏内是同一份场景。
func _on_settings_pressed() -> void:
	if _settings_panel:
		_settings_panel.open()


## 面板里选了档。**记下槽位再换场景** —— 真正的恢复在新场景的 `_ready()` 里
## （见 `story_director._restore()`），因为旧场景的节点在这一刻就要被 free 了。
func _on_load_requested(slot: int) -> void:
	SaveManager.request_load(slot)
	_fader.change_scene(STORY)


## Esc = 关当前那层面板。标题画面上没有「上一级」，所以只在面板开着时接管。
## 设置面板优先（它是后开的、盖在读档面板上面）。
func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("ui_cancel"):
		return
	if _settings_panel and _settings_panel.handle_cancel():
		get_viewport().set_input_as_handled()
		return
	if _save_panel and _save_panel.handle_cancel():
		get_viewport().set_input_as_handled()


## 「新游戏」→ 第一章正文。**游玩时长归零** —— 上一轮存过档的时长不该算进新档。
## ⚠️ **不要 await** `change_scene()` —— 本节点属于即将被换掉的场景，
## 一 await 就把协程吊死。理由与用法见 `scene_fader.gd:15-19`。
func _on_new_game_pressed() -> void:
	SaveManager.reset_playtime()
	_fader.change_scene(STORY)


func _on_quit_pressed() -> void:
	get_tree().quit()
