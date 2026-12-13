extends TestCase
## The host's drop / rejoin / timeout state machine and the joiner's link,
## driven by a fake clock.


func _running(timeout: float = 60.0) -> NetSession:
	var s := NetSession.new(timeout)
	s.joiner_joined(0.0)
	check(s.start(0.0), "starts")
	return s


func test_cannot_start_alone() -> void:
	var s := NetSession.new()
	check(not s.start(0.0), "no joiner, no start")
	s.joiner_joined(1.0)
	check(s.start(1.0), "starts with a joiner")
	check(s.sim_running(), "running")


func test_drop_pauses_and_rejoin_resumes_after_countdown() -> void:
	var s := _running()
	s.joiner_left(10.0)
	check_eq(s.state, "dropped", "dropped")
	check(not s.sim_running(), "paused")
	check_eq(s.by, 2, "side two dropped")
	check_eq(s.seconds_left(10.0), 60.0, "60 s to come back")
	check_eq(s.tick(50.0), "", "still waiting at 40 s")
	check_eq(s.seconds_left(50.0), 20.0, "20 s left")
	s.joiner_joined(50.0)
	check_eq(s.state, "countdown", "counting down")
	check(not s.sim_running(), "still paused in countdown")
	check_eq(s.tick(52.9), "", "not yet")
	check_eq(s.tick(53.0), "resumed", "3 s later")
	check(s.sim_running(), "running again")
	check(not s.conceded, "no concede")


func test_timeout_concedes() -> void:
	var s := _running(60.0)
	s.joiner_left(5.0)
	check_eq(s.tick(64.9), "", "not yet")
	check_eq(s.tick(65.0), "concede", "60 s passed")
	check_eq(s.state, "over", "over")
	check(s.conceded, "side two conceded")
	s.joiner_joined(66.0)
	check_eq(s.state, "over", "too late to come back")


func test_drop_during_countdown_and_pause() -> void:
	var s := _running()
	s.joiner_left(1.0)
	s.joiner_joined(2.0)
	s.joiner_left(3.0)
	check_eq(s.state, "dropped", "dropped again during the countdown")
	check_eq(s.seconds_left(3.0), 60.0, "a fresh minute")
	var p := _running()
	check(p.pause(1, 1.0), "host pauses")
	p.joiner_left(2.0)
	check_eq(p.state, "dropped", "a drop overrides a pause")


func test_pause_shows_who_and_either_resumes() -> void:
	var s := _running()
	check(s.pause(2, 1.0), "joiner pauses")
	check_eq(s.status(1.0), {"state": "paused", "by": 2, "left": 0.0}, "status")
	check(not s.sim_running(), "stopped")
	check(not s.pause(1, 2.0), "already paused")
	check(s.resume(1, 2.0), "host resumes")
	check_eq(s.state, "countdown", "countdown")
	check_eq(s.tick(5.0), "resumed", "running after 3 s")
	check(not s.pause(3, 6.0), "no side three")


func test_lobby_drop_is_not_a_concede() -> void:
	var s := NetSession.new()
	s.joiner_joined(0.0)
	s.joiner_left(1.0)
	check_eq(s.state, "lobby", "still in the lobby")
	check_eq(s.tick(1000.0), "", "nothing happens")


func test_host_link_reconnects_or_gives_up() -> void:
	var l := HostLink.new(60.0)
	l.connected(0.0)
	l.lost(10.0)
	check(l.reconnecting(), "reconnecting")
	check_eq(l.seconds_left(40.0), 30.0, "30 s left")
	l.connected(40.0)
	check_eq(l.state, "connected", "back")
	l.lost(100.0)
	check_eq(l.tick(159.0), "", "not yet")
	check_eq(l.tick(160.0), "gone", "gave up")
	check_eq(l.reason, "timeout", "no result")
	l.connected(161.0)
	check_eq(l.state, "gone", "stays gone")
	var c := HostLink.new()
	c.connected(0.0)
	c.host_closed()
	check_eq([c.state, c.reason], ["gone", "closed"], "host closed")


func test_banner_text() -> void:
	check(LanHost.banner_text({"state": "paused", "by": 2, "left": 0.0}, 1).contains("side two"), "who paused")
	check(LanHost.banner_text({"state": "paused", "by": 1, "left": 0.0}, 1).contains("you"), "you paused")
	check(LanHost.banner_text({"state": "dropped", "by": 2, "left": 41.2}, 1).contains("42 s"), "countdown")
	check_eq(LanHost.banner_text({"state": "running", "by": 0, "left": 0.0}, 1), "", "nothing while running")
