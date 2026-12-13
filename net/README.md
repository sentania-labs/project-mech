# net: two-player LAN game

One player hosts, the other joins by address and port (default 24860). The
host's machine runs the only battle; the host plays side one, the joiner side
two. Godot high-level multiplayer over ENet, raw packets
(`SceneMultiplayer.send_bytes`), no RPCs.

| File | What |
|---|---|
| `net_protocol.gd` | `NetProtocol`: packet formats and every check on them (orders, state, events, result, session, hello) |
| `net_session.gd` | `NetSession`: host state machine: lobby, running, paused, countdown, dropped, over. Pure, takes the time |
| `host_link.gd` | `HostLink`: joiner state machine: connected, lost (reconnecting), gone. Pure, takes the time |
| `lan_peer.gd` | `LanPeer`: shared node: sending, receiving, battle scene hooks, the banner, status file for tests |
| `lan_host.gd` | `LanHost`: listens, admits one joiner, applies its orders, sends state and events, handles drops |
| `lan_client.gd` | `LanClient`: connects, sends orders, feeds received state to the display, reconnects |
| `replica_runner.gd` | `ReplicaRunner`: the joiner's `BattleRunner`. Same units from the same data, never steps; written from state packets |
| `net_command_sink.gd` | `NetCommandSink`: the joiner's `CommandSink`, sends each order to the host |
| `lan_discovery.gd` | `LanDiscovery`: host broadcasts `PMECH <protocol> <port>` on UDP 24861 once a second; the join screen lists who it hears |

## Flow

- Join: the joiner sends `hello` (game version, SHA-256 of the unit and
  weapon data files, token or ""). A different version or data hash is
  refused with a reason. In the lobby the host issues a new session token.
- Start (host button): `start` with the seed; both load `scenes/battle.tscn`.
  The joiner builds the same eight units from the same data (`ReplicaRunner`)
  so the models, command screen, minimap and weapon effects all read it
  through the usual `BattleRunner` interface.
- Orders up: the joiner's command screen calls `NetCommandSink`, which sends
  `order` packets. The host keeps only living side-two units, checks the
  point or target, and gives it through a `BattleCommandSink` for side two.
  More than 20 orders a second are ignored.
- State down: full state 10 times a second (position, heading, speed, order,
  armour, structure, parts lost, heat, reloads, shots in flight), plus each
  step's display events (fire, hits, misses, parts lost) with the shots fired
  that step. The joiner eases positions from where they are drawn to the new
  state over 0.1 s.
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
  result.

## Safety

Everything from the network is untrusted. Packets over 64 KiB are dropped
before decoding; decoding never builds objects; every field is type-, range-
and finiteness-checked and a packet with any bad field is dropped whole.
Orders for units the sender does not own are ignored. Only peers that said a
valid hello are listened to, a silent peer is cut after 5 s, and only one
joiner is ever admitted. No relay between peers, no text is ever evaluated;
the only text shown from the other side (a refusal reason) is cut to 64
printable ASCII characters. LAN only: no relay server, no internet service,
no accounts.

## Running and testing

    tools/test.sh net        # unit tests: orders, state round trip, state machines
    tools/lan_test.sh        # two real processes on localhost

Lobby options for scripts (`godot --path . res://scenes/lan_lobby.tscn -- ...`)
are listed at the top of `game/lan_lobby.gd`.
