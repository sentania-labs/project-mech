extends TestCase
func test_awaited_signal() -> void:
	await Engine.get_main_loop().create_timer(0.05).timeout
	check(true)
