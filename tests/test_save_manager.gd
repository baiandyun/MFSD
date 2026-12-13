@tool
extends McpTestSuite
## `save_manager.gd` 的单测：路径拼法、时长/时间格式化、缩略图裁剪、摘要、落盘往返。
##
## 这一层的错误都是**静默**的：路径拼错 = 存了但读不出来；摘要取错键 = 存档卡上
## 一片空白；`fit_image` 算错 = 缩略图变形。全都不会崩，只会「看着不太对」，
## 所以值得钉住。
##
## ⚠️ 两种调用要分清：`SM` 是**脚本**（preload 来的），只有常量和 static 函数能
## 直接点；`write` / `read` / `erase` 这些是**实例方法**，得先 `SM.new()` 造一个。
## 不用 autoload 单例是因为测试跑在编辑器里，autoload 在那边不保证存在。
##
## ⚠️ **会真的读写盘**：往返用例用 6 号槽，`suite_setup()` 先把那格备份走、
## `suite_teardown()` 再原样放回去 —— 跑测试不该吃掉玩家的存档。

const SM := preload("res://scripts/save_manager.gd")

## 往返用例专用的槽位（最后一个）。改 `SLOT_COUNT` 时记得跟着改。
const SLOT := 6

var _sm: Node = null

var _had_json := false
var _had_png := false
var _backup_json := ""
var _backup_png := PackedByteArray()


func suite_name() -> String:
	return "save_manager"


func suite_setup(_ctx: Dictionary) -> void:
	_sm = SM.new()
	_had_json = FileAccess.file_exists(SM.slot_path(SLOT))
	_had_png = FileAccess.file_exists(SM.thumb_path(SLOT))
	if _had_json:
		_backup_json = FileAccess.get_file_as_string(SM.slot_path(SLOT))
	if _had_png:
		_backup_png = FileAccess.get_file_as_bytes(SM.thumb_path(SLOT))
	_sm.erase(SLOT)


func suite_teardown() -> void:
	_sm.erase(SLOT)
	if _had_json:
		var f: FileAccess = FileAccess.open(SM.slot_path(SLOT), FileAccess.WRITE)
		if f:
			f.store_string(_backup_json)
			f.close()
	if _had_png:
		var img := Image.new()
		if img.load_png_from_buffer(_backup_png) == OK:
			img.save_png(SM.thumb_path(SLOT))
	_sm.free()
	_sm = null


# ---- 槽位与路径 ----

func test_valid_slot_range() -> void:
	assert_true(SM.valid_slot(1))
	assert_true(SM.valid_slot(SM.SLOT_COUNT))
	assert_false(SM.valid_slot(0), "0 号不存在 —— 拼出来是 save_00.json，会落到别人的文件上")
	assert_false(SM.valid_slot(SM.SLOT_COUNT + 1))


func test_paths_are_zero_padded() -> void:
	assert_eq(SM.slot_path(1), "user://saves/save_01.json")
	assert_eq(SM.slot_path(12), "user://saves/save_12.json")
	assert_eq(SM.thumb_path(3), "user://saves/save_03.png")


func test_paths_never_land_in_res() -> void:
	# 导出后的游戏里 `res://` 是只读的 —— 存档写在那儿会「点了没反应」。
	assert_false(SM.slot_path(1).begins_with("res://"))
	assert_false(SM.thumb_path(1).begins_with("res://"))


# ---- 格式化 ----

func test_format_playtime() -> void:
	assert_eq(SM.format_playtime(0.0), "00:00:00")
	assert_eq(SM.format_playtime(9.9), "00:00:09", "小数截断，不四舍五入")
	assert_eq(SM.format_playtime(60.0), "00:01:00")
	assert_eq(SM.format_playtime(3725.0), "01:02:05")


func test_format_playtime_never_goes_negative() -> void:
	assert_eq(SM.format_playtime(-5.0), "00:00:00")


func test_format_time_of_zero_is_blank() -> void:
	# 空槽 / 坏档走这里 —— 存档卡上不该出现「1970/01/01」。
	assert_eq(SM.format_time(0), "")


func test_format_time_shape() -> void:
	var s: String = SM.format_time(1793540873)
	assert_eq(s.length(), 16, "`YYYY/MM/DD HH:MM` 正好 16 个字符")
	assert_true(s.contains("/"), "日期用斜杠分隔")


# ---- 缩略图裁剪 ----

func _solid(w: int, h: int) -> Image:
	var img: Image = Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(1, 0, 0, 1))
	return img


func test_fit_image_output_size() -> void:
	var out: Image = SM.fit_image(_solid(1920, 1080), 480, 270)
	assert_eq(out.get_width(), 480)
	assert_eq(out.get_height(), 270)


func test_fit_image_crops_wide_instead_of_squashing() -> void:
	# 21:9 的图直接压成 16:9 会把人拉胖 —— 必须先裁边再缩。
	var src: Image = _solid(2100, 900)
	var out: Image = SM.fit_image(src, 480, 270)
	assert_eq(out.get_width(), 480)
	assert_eq(out.get_height(), 270)
	assert_eq(src.get_width(), 2100, "源图不许被改（fit_image 自己 duplicate）")
	assert_eq(src.get_height(), 900)


func test_fit_image_crops_tall() -> void:
	var out: Image = SM.fit_image(_solid(600, 1200), 480, 270)
	assert_eq(out.get_width(), 480, "竖图裁上下，宽度不变")
	assert_eq(out.get_height(), 270)


func test_fit_image_tolerates_null_and_degenerate() -> void:
	assert_eq(SM.fit_image(null, 480, 270), null, "没有图就返回 null，调用方自己兜底")
	var tiny: Image = Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
	assert_ne(SM.fit_image(tiny, 480, 270), null, "1×1 也能放大出来，不崩")


# ---- 摘要 ----

func test_summary_of_empty_slot() -> void:
	var s: Dictionary = SM.summary(2, {})
	assert_eq(s["slot"], 2)
	assert_true(s["empty"], "空档 = 没有字典")
	assert_eq(s["speaker"], "")
	assert_eq(s["body"], "")


func test_summary_reads_the_line() -> void:
	var s: Dictionary = SM.summary(1, {
		"saved_at": 1793540873.9,
		"playtime": 46.2,
		"line": {"speaker": "鸽子", "affil": "", "body": "走吧"},
	})
	assert_false(s["empty"])
	assert_eq(s["saved_at"], 1793540873, "秒以下截掉")
	assert_eq(s["speaker"], "鸽子")
	assert_eq(s["body"], "走吧")


func test_summary_survives_a_line_less_save() -> void:
	# 停在 `@click` 上的存档没有台词，`line` 是 `{}`。
	var s: Dictionary = SM.summary(1, {"saved_at": 1, "playtime": 0.0, "line": {}})
	assert_false(s["empty"])
	assert_eq(s["speaker"], "")
	assert_eq(s["body"], "")


# ---- 落盘往返 ----

func test_write_read_erase_round_trip() -> void:
	assert_false(_sm.has_save(SLOT), "suite_setup() 应该已经把这一格清空了")

	var ok: bool = _sm.write(SLOT, {"index": 7, "line": {"body": "测试"}})
	assert_true(ok, "写盘要返回 true —— 面板靠它决定要不要关窗")
	assert_true(_sm.has_save(SLOT))

	var d: Dictionary = _sm.read(SLOT)
	assert_eq(int(d.get("index", -1)), 7)
	assert_eq(str(d.get("line", {}).get("body", "")), "测试")
	assert_eq(int(d.get("format", -1)), SM.FORMAT, "格式号由 write() 补，不由调用方传")
	assert_gt(float(d.get("saved_at", 0.0)), 0.0, "存的那一刻由 write() 打时间戳")

	_sm.erase(SLOT)
	assert_false(_sm.has_save(SLOT))
	assert_false(FileAccess.file_exists(SM.thumb_path(SLOT)), "缩略图要跟着删")


func test_write_rejects_bad_slot() -> void:
	assert_false(_sm.write(0, {}), "越界槽位直接失败，不落盘")
	assert_false(_sm.write(SM.SLOT_COUNT + 1, {}))
	assert_false(FileAccess.file_exists(SM.slot_path(0)))
	assert_false(FileAccess.file_exists(SM.slot_path(SM.SLOT_COUNT + 1)))


func test_read_of_broken_file_returns_empty() -> void:
	var f: FileAccess = FileAccess.open(SM.slot_path(SLOT), FileAccess.WRITE)
	assert_ne(f, null)
	f.store_string("{ 这不是 JSON")
	f.close()
	assert_eq(_sm.read(SLOT), {}, "坏档当空槽，不崩")
	_sm.erase(SLOT)


func test_erase_on_empty_slot_is_safe() -> void:
	_sm.erase(SLOT)
	assert_false(_sm.has_save(SLOT))
	_sm.erase(SLOT)  # 再来一次也不该炸


func test_overwrite_without_thumb_drops_the_old_one() -> void:
	# 否则存档卡上会留着**上一张**缩略图 —— 比没有更误导。
	_sm.write(SLOT, {"index": 1}, _solid(48, 27))
	assert_true(FileAccess.file_exists(SM.thumb_path(SLOT)))
	_sm.write(SLOT, {"index": 2})
	assert_false(FileAccess.file_exists(SM.thumb_path(SLOT)))
	_sm.erase(SLOT)


# ---- 读档交接 ----

func test_pending_load_is_consumed_once() -> void:
	_sm.write(SLOT, {"index": 1})
	_sm.consume_pending_load()  # 清掉可能残留的
	_sm.request_load(SLOT)
	assert_eq(_sm.consume_pending_load(), SLOT)
	assert_eq(_sm.consume_pending_load(), 0, "取过一次就归零 —— 否则每次换场景都会重读")
	_sm.erase(SLOT)


func test_request_load_of_empty_slot_is_ignored() -> void:
	_sm.erase(SLOT)
	_sm.consume_pending_load()
	_sm.request_load(SLOT)
	assert_eq(_sm.consume_pending_load(), 0, "空槽不许立旗子，否则会读出一个空场景")
