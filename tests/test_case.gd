class_name TestCase
extends RefCounted
## Base class for tests. Extend it, write `func test_something():` methods,
## and call the check helpers. Failures are collected by the runner.

var failures: Array = []

func check(cond: bool, msg: String = "check failed") -> void:
	if not cond:
		failures.append(msg)

func check_eq(actual, expected, msg: String = "") -> void:
	if actual != expected:
		failures.append("%s expected %s, got %s" % [msg, str(expected), str(actual)])
