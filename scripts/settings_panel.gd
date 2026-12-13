extends Control
## 设置面板（2026-11-24）。**主菜单和游戏内共用同一份场景**
## （`scenes/settings_panel.tscn`，像存/读档面板那样由宿主托管）。
##
## 现在四项：
##   * 文本播放速度 —— 0.5x ~ 3.0x，每格 0.1x（1.0x = 默认）
##   * 快进速度     —— 0.1x ~ 3.0x，每格 0.1x（1.0x = 默认）
##   * 显示模式     —— 窗口 / 全屏，点一下立刻套到窗口上
##   * 分辨率       —— 2560×1440 / 1920×1080 / 1280×720（窗口模式下改窗口尺寸；
##                     全屏时只记住，切回窗口才用）。项目是整数缩放：
##                     2560 是干净的 2 倍，1920 只有 1 倍 + 黑边（用户 2026-11-24 选的）
##
## 两个刻度尺共用 `speed_ruler.gd`，范围由这里 `configure()` 传；
## 值的语义和持久化在 `game_settings.gd`。这一层只管开合、画当前值、
## 把尺子的 `value_changed` 转给设置层。
##
## 【谁托管它】
##   * 主菜单 —— `main_menu.tscn` 的 `SettingsPanel` 节点，「设置」按钮开；
##   * 游戏内 —— `pause_menu.tscn` 的 `SettingsPanel` 节点，侧边栏「设置」开。
## 两边都靠 `handle_cancel()` 收 Esc（和 `save_panel.gd` 同一个约定）。
##
## ⚠️ 关闭时才 `GameSettings.save()` —— 拖动过程中每格都改内存，
## 每格写一次盘既慢又没必要。

const GameSettings := preload("res://scripts/game_settings.gd")
const RulerScript := preload("res://scripts/speed_ruler.gd")

## 面板收起来了。宿主（侧边栏）可以拿它做收尾（现在没用到，留着对称）。
signal closed

@onready var _text_ruler: RulerScript = $Window/Body/SpeedRow/Ruler
@onready var _text_value: Label = $Window/Body/SpeedRow/Value
@onready var _ff_ruler: RulerScript = $Window/Body/FFRow/Ruler
@onready var _ff_value: Label = $Window/Body/FFRow/Value
@onready var _window_mode_button: Button = $Window/Body/DisplayRow/WindowMode
@onready var _fullscreen_button: Button = $Window/Body/DisplayRow/Fullscreen
## 和 `GameSettings.RESOLUTIONS` 同序（都是 2560 / 1920 / 1280）。
@onready var _resolution_buttons: Array[Button] = [
	$Window/Body/ResRow/Res2560,
	$Window/Body/ResRow/Res1920,
	$Window/Body/ResRow/Res1280,
]
@onready var _back_button: Button = $Window/Body/BackRow/Back


func _ready() -> void:
	visible = false
	GameSettings.ensure_loaded()
	# 两条尺子的范围不同，先各自配置（默认值 / 步长都在 game_settings 里）。
	_text_ruler.configure(GameSettings.TEXT_SPEED_MIN, GameSettings.TEXT_SPEED_MAX,
			GameSettings.TEXT_SPEED_STEP)
	_ff_ruler.configure(GameSettings.FF_SPEED_MIN, GameSettings.FF_SPEED_MAX,
			GameSettings.FF_SPEED_STEP)
	_back_button.pressed.connect(close)
	_text_ruler.value_changed.connect(_on_text_speed_changed)
	_ff_ruler.value_changed.connect(_on_ff_speed_changed)
	# 显示模式 / 分辨率：点了就**立刻套到窗口上**（全屏时分辨率只记住）。
	_window_mode_button.pressed.connect(_on_display_mode_pressed.bind(false))
	_fullscreen_button.pressed.connect(_on_display_mode_pressed.bind(true))
	for i in range(_resolution_buttons.size()):
		_resolution_buttons[i].pressed.connect(
				_on_resolution_pressed.bind(GameSettings.RESOLUTIONS[i]))
	_sync()


func open() -> void:
	GameSettings.ensure_loaded()
	visible = true
	_sync()


func close() -> void:
	if not visible:
		return
	visible = false
	# 拖动时只改内存，这里落一次盘（见文件头）。
	GameSettings.save()
	closed.emit()


func is_open() -> bool:
	return visible


## Esc 的唯一入口（和 `save_panel.handle_cancel()` 同一个约定）：
## 开着就关掉并返回 true，让宿主要么吃掉事件、不要再往下传。
func handle_cancel() -> bool:
	if not visible:
		return false
	close()
	return true


func _sync() -> void:
	_text_ruler.set_value(GameSettings.text_speed_scale)
	_text_value.text = GameSettings.format_scale(GameSettings.text_speed_scale)
	_ff_ruler.set_value(GameSettings.ff_speed_scale)
	_ff_value.text = GameSettings.format_scale(GameSettings.ff_speed_scale)
	# 程序里改 `button_pressed` 不会发 `pressed`，所以这里不会反过来触发上面的槽。
	_window_mode_button.button_pressed = not GameSettings.display_fullscreen
	_fullscreen_button.button_pressed = GameSettings.display_fullscreen
	for i in range(_resolution_buttons.size()):
		_resolution_buttons[i].button_pressed = \
				GameSettings.resolution == GameSettings.RESOLUTIONS[i]


func _on_text_speed_changed(value: float) -> void:
	GameSettings.set_text_speed_scale(value)
	_text_value.text = GameSettings.format_scale(GameSettings.text_speed_scale)


func _on_ff_speed_changed(value: float) -> void:
	GameSettings.set_ff_speed_scale(value)
	_ff_value.text = GameSettings.format_scale(GameSettings.ff_speed_scale)


func _on_display_mode_pressed(fullscreen: bool) -> void:
	GameSettings.set_display_fullscreen(fullscreen)
	GameSettings.apply_display()


## 全屏时**只记下来**（系统全屏不吃窗口尺寸），切回窗口模式才按这个尺寸。
func _on_resolution_pressed(size: Vector2i) -> void:
	GameSettings.set_resolution(size)
	if not GameSettings.display_fullscreen:
		GameSettings.apply_display()
