# net: two-player LAN game

One player hosts, the other joins by address and port (default 24860). The
host's machine runs the only battle; the host plays side one, the joiner side
two. Godot high-level multiplayer over ENet, raw packets
(`SceneMultiplayer.send_bytes`), no RPCs. Two ENet channels: 0 reliable
(control, events, results), 1 unreliable-ordered (state snapshots, so a
lost snapshot never holds up a pause or a result).

| File | What |
|---|---|
| `net_codec.gd` | `NetCodec`: the wire encoding, a small tagged binary format read with every length checked (no engine decoder, no objects) |
| `net_protocol.gd` | `NetProtocol`: packet formats and every check on them (orders, state, events, result, session, hello, token proofs) |
| `gated_command_sink.gd` | `GatedCommandSink`: the host's own orders, passed on only while the battle runs |
| `net_session.gd` | `NetSession`: host state machine: lobby, running, paused, countdown, dropped, over. Pure, takes the time |
| `host_link.gd` | `HostLink`: joiner state machine: connected, lost (reconnecting), gone. Pure, takes the time |
| `lan_peer.gd` | `LanPeer`: shared node: sending, receiving, battle scene hooks, the banner, status file for tests |
| `lan_host.gd` | `LanHost`: listens, admits one joiner, applies its orders, sends state and events, handles drops |
| `lan_client.gd` | `LanClient`: connects, sends orders, feeds received state to the display, reconnects |
| `replica_runner.gd` | `ReplicaRunner`: the joiner's `BattleRunner`. Same units from the same data, never steps; written from state packets |
| `net_command_sink.gd` | `NetCommandSink`: the joiner's `CommandSink`, sends each order to the host |
| `lan_discovery.gd` | `LanDiscovery`: host broadcasts `PMECH <protocol> <port>` on UDP 24861 once a second; the join screen lists who it hears |

## Flow

- Join: the joiner sends `hello` (game version incl. `application/config/version`,
  SHA-256 of the unit and weapon data, SHA-256 of the game's own files under
  `sim/ net/ game/ data/`, a fresh nonce). Any difference is refused with a
  reason. In the lobby the host issues a session token in the welcome; that
  is the only time it crosses the network.
- Taking a seat back: `hello` with `rejoin`; the host answers `challenge`
  with its nonce and an HMAC-SHA256 (key: the token) over both nonces; the
  joiner checks it (a host without the token learns nothing) and answers
  `prove` with its own HMAC. A seat held by a live connection is never
  handed over, whatever the proof.
- Start (host button): `start` with the seed; both load `scenes/battle.tscn`.
  The joiner builds the same eight units from the same data (`ReplicaRunner`)
  so the models, command screen, minimap and weapon effects all read it
  through the usual `BattleRunner` interface.
- Orders up: the joiner's command screen calls `NetCommandSink`, which sends
  `order` packets. The host keeps only living side-two units, checks the
  point or target, and gives it through a `BattleCommandSink` for side two.
  A unit holds a movement order and a combat order at once. Each order kind
  touches one of them only, whatever the host's state when it lands: `move`
  and `stop` the movement order, `attack` and `cease_fire` the target.
  Orders from either player count only while the battle runs (not paused,
  not counting down, not over). More than 20 orders a second are ignored.
- State down: full state 10 times a second (position, heading, speed,
  movement order and its point, combat target, aim target, torso twist and
  hold fire,
  armour, structure, parts lost, heat, reloads, shots in flight), plus each
  step's display events (fire, hits, misses, parts lost) with the shots fired
  that step. The joiner eases positions from where they are drawn to the new
  state over 0.1 s. Older snapshots and repeated event batches are dropped;
  nothing but a challenge, welcome or reject counts before the one welcome
  on a connection, and a connection with no welcome in 5 s is given up.
- Pause: P on either side; the banner shows who paused. Either side resumes;
  a 3 s countdown follows.
- Joiner drops (ENet times out in 2 to 5 s): the host pauses and both see a
  60 s countdown. Back with the same token (automatic while the joiner is
  still running; after a restart the token is remembered in `user://lan.cfg`
  for that address): full state, 3 s countdown, battle resumes. Not back:
  side two concedes, the host wins ("side two disconnected").
- Host lost: the joiner shows "connection to the host lost" and retries every
  2 s with its token for 60 s. If the host quit on purpose (Esc) it says the
  battle is gone at once; if the window runs out, the battle is over with no
  result. After a result there is nothing to reconnect to; a joiner that
  lost the line before the result arrived gets it when it proves its seat.
- Deadlines count at the moment of a rejoin, not at the next frame: a
  joiner back after 60 s concedes even if the host had not ticked yet.

## Safety

Everything from the network is untrusted.

- Before decoding: a peer is read only while pending (at most 4 packets of
  512 bytes, 2 s to say hello, at most 3 pending at once, the oldest pushed
  out) or seated (1 KiB packets, 60 a second; 180 a second or 10 malformed
  a second cuts it off). Anything else is dropped unread. Oversized packets
  cut the sender off. The joiner reads at most 400 packets a second of at
  most 64 KiB, from the host only.
- Decoding (`NetCodec`) checks every length, nesting depth (4) and value
  count (20000), accepts printable ASCII text only, and never builds objects
  or calls the engine's decoder, so hostile bytes cannot make it log.
- After decoding every field is type-, range- and finiteness-checked and a
  packet with any bad field is dropped whole; impossible session states and
  clocks are refused; the joiner keeps at most 512 shots in flight.
- ENet: 8 peer slots, 2 channels (traffic on others is refused by ENet), no
  relay between peers, and while the seat is taken no new connection is
  accepted at all. Godot does not expose ENet's maximum packet size or
  waiting-data limit, so ENet itself still reassembles up to 32 MiB for one
  packet from a connected peer before Godot sees it.
- The token: never in a hello, a status file, a log or a command line
  option; kept in `user://lan.cfg` (owner read/write only where the system
  allows) so a restarted joiner can return. The first welcome carries it in
  clear: anyone capturing LAN traffic at that moment could take the seat
  once the real joiner is gone (no encryption on the LAN link).
- No text from the network is evaluated; the only text shown (a refusal
  reason) is cut to 64 printable ASCII characters. LAN only: no relay
  server, no internet service, no accounts.

## Running and testing

    tools/test.sh net        # unit tests: orders, state round trip, state machines
    tools/lan_test.sh        # two real processes on localhost

Lobby options for scripts (`godot --path . res://scenes/lan_lobby.tscn -- ...`)
are listed at the top of `game/lan_lobby.gd`.
