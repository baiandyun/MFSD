@tool
extends McpTestSuite
## `dialog_box.gd` 的纯函数部分：台词里的旁注标记 `{基准|旁注}`。
## 不需要场景 —— `parse_ruby()` / `strip_ruby()` 都是 static。

const DialogBox := preload("res://scripts/dialog_box.gd")


func suite_name() -> String:
	return "dialog_box"


func test_no_markup_is_unchanged() -> void:
	var r: Dictionary = DialogBox.parse_ruby("普通台词")
	assert_eq(r["text"], "普通台词")
	assert_eq((r["rubies"] as Array).size(), 0)


func test_markup_strips_to_base() -> void:
	var r: Dictionary = DialogBox.parse_ruby("{牙嘞|孩子}你是不是洋柿子小说看多了")
	assert_eq(r["text"], "牙嘞你是不是洋柿子小说看多了")
	var rubies: Array = r["rubies"]
	assert_eq(rubies.size(), 1)
	assert_eq(int(rubies[0]["start"]), 0)
	assert_eq(int(rubies[0]["len"]), 2)
	assert_eq(str(rubies[0]["text"]), "孩子")


func test_markup_in_middle_keeps_index() -> void:
	var r: Dictionary = DialogBox.parse_ruby("前面{AB|小字}后面")
	assert_eq(r["text"], "前面AB后面")
	var rubies: Array = r["rubies"]
	assert_eq(rubies.size(), 1)
	assert_eq(int(rubies[0]["start"]), 2)
	assert_eq(int(rubies[0]["len"]), 2)
	assert_eq(DialogBox.strip_ruby("前面{AB|小字}后面"), "前面AB后面")


func test_unclosed_markup_stays_literal() -> void:
	var r: Dictionary = DialogBox.parse_ruby("{牙嘞|孩子")
	assert_eq(r["text"], "{牙嘞|孩子")
	assert_eq((r["rubies"] as Array).size(), 0)


func test_multiple_markups() -> void:
	var r: Dictionary = DialogBox.parse_ruby("{A|1}和{B|2}")
	assert_eq(r["text"], "A和B")
	var rubies: Array = r["rubies"]
	assert_eq(rubies.size(), 2)
	assert_eq(int(rubies[1]["start"]), 2)
