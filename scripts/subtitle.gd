extends CanvasLayer
## 3D 关底部的字幕：一句一行，**整句直接出现**（没有打字机、没有音效）。
##
## 只管画和按秒往下走；**内容归场景决定**（见 `scripts/test_3d_intro.gd`）。
## 位置在画面 3/4 高处（下 1/4 的顶线）居中，字体比 gal 正文小一圈。
##
## 用法：
##     _subtitle.play([{"text": "鸽子：…", "sec": 3.0}, …])
##     _subtitle.show_line("…")   # 单句，一直留着
##     _subtitle.hide_now()
##
## 再调一次 `play()` 会让**上一轮播放立刻作废**（靠 `_token` 认领）——
## 同屏永远只跑一条时间线，不会出现两轮抢着改文字。
## 被作废的那一轮如果正被 `await`，会提前返回，调用方可以接着等它。

@onready var _root: Control = $Root
@onready var _label: Label = $Root/Text

var _token := 0


func _ready() -> void:
	hide_now()


func show_line(text: String) -> void:
	_label.text = text
	_root.visible = not text.is_empty()


func hide_now() -> void:
	_label.text = ""
	_root.visible = false


## 按顺序播 `[{text, sec}, …]`，每句停留 `sec` 秒（不写默认 3），播完自动收起。
func play(lines: Array) -> void:
	_token += 1
	var my_token: int = _token
	for line: Dictionary in lines:
		if my_token != _token:
			return
		show_line(str(line.get("text", "")))
		await get_tree().create_timer(float(line.get("sec", 3.0)), false).timeout
	if my_token == _token:
		hide_now()
