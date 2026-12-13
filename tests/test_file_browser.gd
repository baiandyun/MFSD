@tool
extends McpTestSuite
## `file_browser.gd` 的单测。
##
## 钉住三件「肉眼扫一眼不会注意、改坏了才发现」的事：
## 路径拼法、`go back` 的格式、以及**列表里不能出现 `.import`**。
## 打开文件夹 / 点按钮这些靠实际跑一遍看。

const FB := preload("res://scripts/file_browser.gd")


func suite_name() -> String:
	return "file_browser"


# ---- 顶部路径 ----

func test_path_text_root_is_system() -> void:
	assert_eq(FB.path_text(""), "System")


func test_path_text_nested() -> void:
	assert_eq(FB.path_text("con_files"), "System / con_files")
	assert_eq(FB.path_text("con_files/final_record"), "System / con_files / final_record")


# ---- go back 倒计时 ----

func test_go_back_text_format() -> void:
	assert_eq(FB.go_back_text(3.0, 3.0), "go back in 3.0s / 3.0s")


func test_go_back_text_never_negative() -> void:
	assert_eq(FB.go_back_text(-0.1, 3.0), "go back in 0.0s / 3.0s")


# ---- 60s 后的 quit ----

func test_quit_hidden_before_sixty_seconds() -> void:
	# 差一点点都不露脸（浮点累加会到 59.9999…，所以比的是 >=）。
	assert_false(FB.should_show_quit(0.0))
	assert_false(FB.should_show_quit(59.9))


func test_quit_shown_at_sixty_seconds() -> void:
	assert_eq(FB.QUIT_AFTER_SEC, 60.0)
	assert_true(FB.should_show_quit(60.0))
	assert_true(FB.should_show_quit(61.5))


# ---- 目录列表 ----

func test_root_lists_only_two_folders() -> void:
	# 虚拟根只露 con_files / ex_files，其余目录（audio/cg/…）不进界面。
	var e: Array[Dictionary] = FB.entres_for("")
	assert_eq(e.size(), 2)
	assert_eq(str(e[0]["name"]), "con_files")
	assert_eq(str(e[1]["name"]), "ex_files")
	assert_true(bool(e[0]["dir"]))


func test_import_files_are_hidden() -> void:
	# `.jpg.import` 这类是 Godot 的导入侧文件，玩家不该看见。
	var e: Array[Dictionary] = FB.entres_for("con_files/final_record")
	assert_gt(e.size(), 0)
	for x: Dictionary in e:
		assert_false(str(x["name"]).ends_with(".import"), "列表里不该有 %s" % x["name"])


func test_directories_come_first() -> void:
	var e: Array[Dictionary] = FB.entres_for("con_files")
	assert_true(bool(e[0]["dir"]), "目录要排在文件前面（第一项是 final_record）")
	assert_eq(str(e[0]["name"]), "final_record")
