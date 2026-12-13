@tool
extends McpTestSuite
## `morse_game.gd` 的单测。
##
## 只钉**能一眼看错**的纯数据：0~9 的摩斯码、对照表的排版、倒计时文案。
## 计时/变色/输入这些要在游戏里看，单测里没有渲染和键盘。

const Morse := preload("res://scripts/morse_game.gd")


func suite_name() -> String:
	return "morse_game"


func test_morse_table_of_digits() -> void:
	# 用户给的原文：0~9 = ----- .---- ..--- ...-- ....- ..... -.... --... ---.. ----.
	var want: Array[String] = [
		"-----", ".----", "..---", "...--", "....-",
		".....", "-....", "--...", "---..", "----.",
	]
	for d in 10:
		assert_eq(Morse.morse_of(d), want[d], "数字 %d 的摩斯码" % d)


func test_morse_of_clamps() -> void:
	# 越界不该崩（randi_range 已经保证 0~9，但静态函数留个护栏）。
	assert_eq(Morse.morse_of(-1), "-----")
	assert_eq(Morse.morse_of(10), "----.")


func test_table_text_is_two_columns() -> void:
	var want: String = (
		"1 .----    6 -....\n"
		+ "2 ..---    7 --...\n"
		+ "3 ...--    8 ---..\n"
		+ "4 ....-    9 ----.\n"
		+ "5 .....    0 -----"
	)
	assert_eq(Morse.table_text(), want)


func test_table_rows_have_same_length() -> void:
	# 居中对齐的 Label 靠「每行等长」才对得齐，多一个空格整列就歪。
	var rows: PackedStringArray = Morse.table_text().split("\n")
	assert_eq(rows.size(), 5)
	for r in rows:
		assert_eq(r.length(), rows[0].length(), "行 `%s` 的长度和第一行不一致" % r)


func test_countdown_text_format() -> void:
	assert_eq(Morse.countdown_text(5.0, 5.0), "you have  5.0s / 5.0s left")
	assert_eq(Morse.countdown_text(3.24, 5.0), "you have  3.2s / 5.0s left")
	assert_eq(Morse.countdown_text(0.0, 5.0), "you have  0.0s / 5.0s left")


func test_countdown_never_negative() -> void:
	# `_time_left` 会夹到 0，但静态函数自己也要夹 —— 别出现 `-0.1s`。
	assert_eq(Morse.countdown_text(-0.4, 5.0), "you have  0.0s / 5.0s left")


func test_is_solved() -> void:
	assert_true(Morse.is_solved([1, 2, 3, 4], [1, 2, 3, 4]))
	assert_false(Morse.is_solved([1, 2, 3, 4], [1, 2, 3, 5]))
	assert_false(Morse.is_solved([1, 2, 3, 4], [1, 2, 3]))
	assert_false(Morse.is_solved([], []), "空答案不算解开")
	assert_true(Morse.is_solved([0, 0, 0, 0], [0, 0, 0, 0]), "重复数字也合法")
