extends RefCounted
## 全局设置（2026-11-24 加）。
##
## 现在两项，都是**倍率**（1.0 = 当前默认）：
##   * `text_speed_scale` —— 文本播放速度（`dialog_box` 逐字吐字的速度）
##   * `ff_speed_scale`   —— 快进速度（`story_director` 的快进节奏 + 演出缩放）
##
## 【为什么不是 autoload】只有几个静态值，谁先用谁 `ensure_loaded()` 就行 ——
## 不用动 `project.godot` 的 [autoload]（那边要走 MCP 接口）。
##
## 【为什么是倍率】剧本里的 `@speed`、存档里的 `speed`、快进的 `FF_TIME_SCALE`
## 都还是**基准值**，倍率只在播放/演出的那一刻乘上去 —— 设置和内容互不污染。
##
## 【持久化】`user://settings.cfg`。`ensure_loaded()` 读一次；面板关闭时
## `save()` 写一次（拖动过程中只改内存，不然每 0.1 格写一次盘）。

const PATH := "user://settings.cfg"

const TEXT_SECTION := "text"
const TEXT_KEY := "speed_scale"
const FF_SECTION := "fast"
const FF_KEY := "speed_scale"
const DISPLAY_SECTION := "display"
const KEY_FULLSCREEN := "fullscreen"
const KEY_WIDTH := "width"
const KEY_HEIGHT := "height"

## 两条刻度尺的范围与步长。**设置面板的尺子直接读这些常量**，改范围只改这里。
const TEXT_SPEED_MIN := 0.5
const TEXT_SPEED_MAX := 3.0
const TEXT_SPEED_STEP := 0.1
const FF_SPEED_MIN := 0.1
const FF_SPEED_MAX := 3.0
const FF_SPEED_STEP := 0.1

## 分辨率选项，**和设置面板的按钮一一对应**（下标就是按钮顺序）。
## 项目是 1280×720 设计 + 整数缩放：2560×1440 是干净的 2 倍，1920×1080 只有 1 倍
## （四周黑边），1280×720 是 1 倍。
const RESOLUTIONS: Array[Vector2i] = [
	Vector2i(2560, 1440),
	Vector2i(1920, 1080),
	Vector2i(1280, 720),
]
const DEFAULT_RESOLUTION := Vector2i(2560, 1440)

## 当前倍率。1.0 = 默认。
static var text_speed_scale := 1.0
static var ff_speed_scale := 1.0
## 显示设置。全屏时分辨率**不生效**（由系统决定），但值留着，切回窗口时用。
static var display_fullscreen := false
static var resolution := DEFAULT_RESOLUTION
static var _loaded := false


## 从磁盘读一次（幂等）。读不到 / 值非法就留在 1.0。
static func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var cfg := ConfigFile.new()
	if cfg.load(PATH) != OK:
		return
	text_speed_scale = sanitize(float(cfg.get_value(TEXT_SECTION, TEXT_KEY, 1.0)),
			TEXT_SPEED_MIN, TEXT_SPEED_MAX, TEXT_SPEED_STEP)
	ff_speed_scale = sanitize(float(cfg.get_value(FF_SECTION, FF_KEY, 1.0)),
			FF_SPEED_MIN, FF_SPEED_MAX, FF_SPEED_STEP)
	display_fullscreen = bool(cfg.get_value(DISPLAY_SECTION, KEY_FULLSCREEN, false))
	var width: int = int(cfg.get_value(DISPLAY_SECTION, KEY_WIDTH, DEFAULT_RESOLUTION.x))
	var height: int = int(cfg.get_value(DISPLAY_SECTION, KEY_HEIGHT, DEFAULT_RESOLUTION.y))
	var want := Vector2i(width, height)
	resolution = want if RESOLUTIONS.has(want) else DEFAULT_RESOLUTION


## 只改内存，不写盘（拖动时每 0.1 格都会调一次）。
static func set_text_speed_scale(value: float) -> void:
	ensure_loaded()
	text_speed_scale = sanitize(value, TEXT_SPEED_MIN, TEXT_SPEED_MAX, TEXT_SPEED_STEP)


static func set_ff_speed_scale(value: float) -> void:
	ensure_loaded()
	ff_speed_scale = sanitize(value, FF_SPEED_MIN, FF_SPEED_MAX, FF_SPEED_STEP)


static func set_display_fullscreen(on: bool) -> void:
	ensure_loaded()
	display_fullscreen = on


static func set_resolution(size: Vector2i) -> void:
	ensure_loaded()
	resolution = size if RESOLUTIONS.has(size) else DEFAULT_RESOLUTION


## 把当前显示设置**套到窗口上**。
##
## * 全屏：`WINDOW_MODE_FULLSCREEN`（系统决定实际分辨率；`resolution` 只留着）。
## * 窗口：先切回窗口模式，再设成选中的尺寸。
##   ⚠️ 项目是整数缩放，1920×1080 会是 1280×720 的 1 倍 + 黑边 —— 这是设计决策。
##
## 启动时由 `main_menu._ready()` 调一次；设置面板点按钮时也会立刻调。
static func apply_display() -> void:
	ensure_loaded()
	if display_fullscreen:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		return
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(resolution)


## 写盘。面板关闭时调一次。
static func save() -> void:
	ensure_loaded()
	var cfg := ConfigFile.new()
	cfg.set_value(TEXT_SECTION, TEXT_KEY, text_speed_scale)
	cfg.set_value(FF_SECTION, FF_KEY, ff_speed_scale)
	cfg.set_value(DISPLAY_SECTION, KEY_FULLSCREEN, display_fullscreen)
	cfg.set_value(DISPLAY_SECTION, KEY_WIDTH, resolution.x)
	cfg.set_value(DISPLAY_SECTION, KEY_HEIGHT, resolution.y)
	var err: int = cfg.save(PATH)
	if err != OK:
		push_warning("设置：写不了 %s（错误 %d）" % [PATH, err])


## 贴到 `step` 的格子并夹在 [min, max]。**先 snap 再夹** —— 越界值也落回格子
## （3.07 → 3.1 → 3.0）。
static func sanitize(value: float, min_value: float, max_value: float,
		step: float) -> float:
	return clampf(snappedf(value, step), min_value, max_value)


## 显示用：0.5 / 1.0 / 2.3 …（一位小数）。
static func format_scale(value: float) -> String:
	return "%.1fx" % value
