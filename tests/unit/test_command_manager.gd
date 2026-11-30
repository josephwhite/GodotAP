extends "res://addons/gut/test.gd"
## Tests for CommandManager debug command disabling.

class FakeCommand:
	var text = "/db_fake"
	var call_target = null
	var call_method = ""
	var calls = 0


	func is_debug():
		return true


	func is_disabled():
		return false


var _mgr


func before_each():
	_mgr = CommandManager.new()


func after_each():
	_mgr = null


func _on_fake(_manager, cmd, _msg):
	cmd.calls += 1


## Debug status alone must not mark a command as disabled.
func test_cmd_is_enabled_uses_only_is_disabled():
	var fake = FakeCommand.new()
	assert_true(_mgr._cmd_is_enabled(fake))


## `call_cmd` must not add its own debug-hidden check on top of `is_disabled()`.
func test_call_cmd_invokes_enabled_debug_command():
	var fake = FakeCommand.new()
	fake.call_target = self
	fake.call_method = "_on_fake"
	_mgr._commands_by_name[fake.text] = fake
	_mgr.call_cmd(fake.text)
	assert_eq(fake.calls, 1)
