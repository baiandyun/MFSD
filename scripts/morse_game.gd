extends Control
## 摩斯密码小游戏（`@morse`）—— 放在终端窗口的灰黑面板上。
##
## 一屏的内容（全部由本脚本自己画，剧本只管「什么时候开」）：
##   · 上面四个白框，玩家输入的 0~9 依次填进去
##   · 每个框下面是它对应的摩斯密码（随机 4 位，每轮重抽）
##   · 中下部是 0~9 的对照表
##   · 最下面是倒计时 `you have  X.Xs / 5.0s left`
##
## 一轮 5 秒：输对 → 全部变浅绿、停 2 秒、游戏结束；
## 没输对 → 0.0s 时停 1 秒（没有输入，所有字符变浅红），然后立刻换一批密码重开。
## **会一直重开直到玩家解开** —— 它是剧情里的关卡，不是可以跳过的小游戏。
##
## ⚠️ 键盘输入走 `_unhandled_input`：只吃 0~9 / 小键盘 0~9 / Backspace，
##    别的键（包括选项里的 K/O/L）照常交给导演。
## ⚠️ 计时用 `_process(delta)`：Esc 侧边栏把 `get_tree().paused` 一开，
##    这里的时钟跟着停（默认 process_mode 就是继承暂停）。

signal finished

## 一轮给多久（秒）。到 0 后停 `FAIL_PAUSE_SEC` 再换新密码。
const ROUND_SEC := 5.0
## 失败后那 1 秒：不接受输入，所有字符变浅红。
const FAIL_PAUSE_SEC := 1.0
## 解开后变绿停多久（秒），然后自己收起来。
const SUCCESS_PAUSE_SEC := 2.0

## 0~9 的摩斯密码，**下标就是数字**。对照表也由它生成，别在两处各写一遍。
const DIGIT_MORSE: Array[String] = [
	"-----", ".----", "..---", "...--", "....-",
	".....", "-....", "--...", "---..", "----.",
]

const COLOR_NORMAL := Color(0.84, 0.86, 0.85, 1.0)
const COLOR_OK := Color(0.62, 0.95, 0.66, 1.0)
const COLOR_BAD := Color(1.0, 0.55, 0.55, 1.0)

enum State { IDLE, PLAYING, FAIL_PAUSE, SUCCESS, DONE }

## 四个框里显示输入数字的 Label（`Box1/Digit` …）。
@onready var _boxes: Array[Label] = [
	$Box1/Digit, $Box2/Digit, $Box3/Digit, $Box4/Digit,
]
## 四个框下面的摩斯密码。
@onready var _codes: Array[Label] = [$Code1, $Code2, $Code3, $Code4]
@onready var _table: Label = $Table
@onready var _countdown: Label = $Countdown

## 这一轮的正确答案（4 位数字）。
var _answer: Array[int] = []
## 玩家已经敲进去的数字。
var _typed: Array[int] = []
var _time_left := 0.0
var _pause_left := 0.0
var _state: State = State.IDLE


func _ready() -> void:
	visible = false
	set_process(false)
	# 对照表是死的，摆一次就够（0~9 永远一样）。
	_table.text = table_text()
	_paint(COLOR_NORMAL)


# ===========================================================================
#  开局 / 收局
# ===========================================================================

## 打开游戏，**一直运行到玩家解开**才返回。导演 `await` 它。
func play() -> void:
	visible = true
	_start_round()
	await finished


func _start_round() -> void:
	_state = State.PLAYING
	_time_left = ROUND_SEC
	_typed.clear()
	_answer.clear()
	for i in 4:
		_answer.append(randi_range(0, 9))
	for i in 4:
		_codes[i].text = DIGIT_MORSE[_answer[i]]
		_boxes[i].text = ""
	_paint(COLOR_NORMAL)
	_update_countdown()
	set_process(true)


## 成功那一刻：整体变绿、停 `SUCCESS_PAUSE_SEC` 秒（`_process` 里数完才收）。
func _success() -> void:
	_state = State.SUCCESS
	_pause_left = SUCCESS_PAUSE_SEC
	_paint(COLOR_OK)


## 时间到还没输对：停 1 秒让人看见红色，然后 `_start_round()` 换密码。
func _fail() -> void:
	_state = State.FAIL_PAUSE
	_pause_left = FAIL_PAUSE_SEC
	_update_countdown()
	_paint(COLOR_BAD)


func _finish() -> void:
	_state = State.DONE
	set_process(false)
	visible = false
	finished.emit()


# ===========================================================================
#  计时
# ===========================================================================

func _process(delta: float) -> void:
	match _state:
		State.PLAYING:
			_time_left = maxf(_time_left - delta, 0.0)
			_update_countdown()
			if _time_left <= 0.0:
				_fail()
		State.FAIL_PAUSE:
			_pause_left -= delta
			if _pause_left <= 0.0:
				_start_round()
		State.SUCCESS:
			_pause_left -= delta
			if _pause_left <= 0.0:
				_finish()


# ===========================================================================
#  输入
# ===========================================================================

## 只认数字和退格。`FAIL_PAUSE`（停的那一秒）和 `SUCCESS` 都直接不收。
func _unhandled_input(event: InputEvent) -> void:
	if _state != State.PLAYING:
		return
	if not (event is InputEventKey):
		return
	var key: InputEventKey = event
	if not key.pressed or key.echo:
		return

	var d: int = -1
	if key.keycode >= KEY_0 and key.keycode <= KEY_9:
		d = key.keycode - KEY_0
	elif key.keycode >= KEY_KP_0 and key.keycode <= KEY_KP_9:
		d = key.keycode - KEY_KP_0

	if d >= 0:
		_type(d)
		get_viewport().set_input_as_handled()
	elif key.keycode == KEY_BACKSPACE:
		_backspace()
		get_viewport().set_input_as_handled()


func _type(d: int) -> void:
	if _typed.size() >= 4:
		return
	_typed.append(d)
	_refresh_boxes()
	if is_solved(_answer, _typed):
		_success()


func _backspace() -> void:
	if _typed.is_empty():
		return
	_typed.pop_back()
	_refresh_boxes()


func _refresh_boxes() -> void:
	for i in _boxes.size():
		_boxes[i].text = "" if i >= _typed.size() else str(_typed[i])


# ===========================================================================
#  画
# ===========================================================================

func _update_countdown() -> void:
	_countdown.text = countdown_text(_time_left, ROUND_SEC)


## 所有字符（四个数字、摩斯码、对照表、倒计时）一起换色。
## 白框的边框**不跟着变** —— 用户说的是「所有字符」。
func _paint(c: Color) -> void:
	for lb: Label in _boxes:
		lb.add_theme_color_override("font_color", c)
	for lb: Label in _codes:
		lb.add_theme_color_override("font_color", c)
	_table.add_theme_color_override("font_color", c)
	_countdown.add_theme_color_override("font_color", c)


# ===========================================================================
#  纯函数（单测直接对拍）
# ===========================================================================

static func morse_of(digit: int) -> String:
	return DIGIT_MORSE[clampi(digit, 0, 9)]


## `you have  3.2s / 5.0s left` —— **`you have` 后面是两个空格**（用户给的格式）。
## 左边夹到 0，别显示负时间。
static func countdown_text(left: float, total: float) -> String:
	return "you have  %.1fs / %.1fs left" % [maxf(left, 0.0), total]


## 中下部那张两列的对照表。⚠️ 行尾不要有空格，Label 是居中对齐的。
static func table_text() -> String:
	var rows: PackedStringArray = []
	for i in 5:
		var right: int = (i + 6) % 10
		rows.append("%d %s    %d %s" % [i + 1, DIGIT_MORSE[i + 1], right, DIGIT_MORSE[right]])
	return "\n".join(rows)


## 四个框都填满、且和答案逐位相同才算解开。
static func is_solved(answer: Array, typed: Array) -> bool:
	return not answer.is_empty() and typed.size() == answer.size() and typed == answer
