extends "res://addons/gut/test.gd"
## Tests for the Archipelago `creds_updated` signal.

var _ap
var _old_creds
var _events = []


func _on_creds_updated(creds):
	_events.append(creds)


func before_each():
	_ap = Engine.get_main_loop().get_root().get_node("Archipelago")
	_old_creds = _ap.creds
	_events = []
	_ap.connect("creds_updated", self, "_on_creds_updated")


func after_each():
	if _ap.is_connected("creds_updated", self, "_on_creds_updated"):
		_ap.disconnect("creds_updated", self, "_on_creds_updated")
	_ap.creds = _old_creds
	_events = []


## Replacing the credentials emits the signal with the new object.
func test_replacing_creds_emits_once():
	var new_creds = APCredentials.new()
	_ap.creds = new_creds
	assert_eq(_events.size(), 1)
	assert_eq(_events[0], new_creds)


## Updates on the current credentials are forwarded as `creds_updated`.
func test_creds_update_is_forwarded():
	var new_creds = APCredentials.new()
	_ap.creds = new_creds
	_events = []
	new_creds.update("host", "38281", "slot", "")
	assert_eq(_events.size(), 1)
	assert_eq(_events[0], new_creds)


## Once credentials are replaced, the old object must not forward updates.
func test_old_creds_no_longer_forwards():
	var old_creds = _ap.creds
	_ap.creds = APCredentials.new()
	_events = []
	old_creds.update("old", "38281", "old", "")
	assert_eq(_events.size(), 0)
