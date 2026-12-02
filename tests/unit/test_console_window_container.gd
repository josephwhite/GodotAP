extends "res://addons/gut/test.gd"
## Tests for ConsoleWindowContainer tab hiding.


## The guard used to call Node.is_node_ready(), which is 3.6-only. On 3.5 the
## missing method returned null, so refresh_hidden() returned early and tabs
## never hid. These tests fail against that guard.

const SCENE = "res://godot_ap/ui/base_client.tscn"


func _make_container():
	return add_child_autofree(load(SCENE).instance())


func _tab_idx(wc, node):
	return wc._get_tab_idx(wc.tabs, node)


## The guard must not touch onready vars before the node is in the tree.
func test_refresh_hidden_is_safe_before_ready():
	var wc = load(SCENE).instance()
	wc.refresh_hidden()
	assert_null(wc.tabs)
	wc.free()


func test_hide_console_tab_hides_only_that_tab():
	var wc = _make_container()
	wc.hide_console_tab = true
	assert_true(wc.tabs.get_tab_hidden(_tab_idx(wc, wc.console_tab)))
	assert_false(wc.tabs.get_tab_hidden(_tab_idx(wc, wc.hints_tab)))


func test_hide_hints_tab_hides_only_that_tab():
	var wc = _make_container()
	wc.hide_hints_tab = true
	assert_false(wc.tabs.get_tab_hidden(_tab_idx(wc, wc.console_tab)))
	assert_true(wc.tabs.get_tab_hidden(_tab_idx(wc, wc.hints_tab)))


func test_tabbar_hides_only_when_one_tab_remains():
	var wc = _make_container()
	assert_true(wc.tabs.tabs_visible, "two visible tabs keep the bar")
	wc.hide_hints_tab = true
	assert_false(wc.tabs.tabs_visible, "one visible tab hides the bar")
	wc.hide_hints_tab = false
	assert_true(wc.tabs.tabs_visible, "unhiding restores the bar")


func test_hiding_selected_tab_selects_a_visible_one():
	var wc = _make_container()
	var hints_idx = _tab_idx(wc, wc.hints_tab)
	wc.tabs.set_current_tab(hints_idx)
	wc.hide_hints_tab = true
	assert_ne(wc.tabs.get_current_tab(), hints_idx)
	assert_false(wc.tabs.get_tab_hidden(wc.tabs.get_current_tab()))


func test_unhiding_restores_the_previous_tab():
	var wc = _make_container()
	var console_idx = _tab_idx(wc, wc.console_tab)
	wc.tabs.set_current_tab(console_idx)
	wc.hide_hints_tab = true
	wc.hide_hints_tab = false
	assert_eq(wc.tabs.get_current_tab(), console_idx)
