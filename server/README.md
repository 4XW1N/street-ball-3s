# Street Ball 3s — Matchmaker

A dependency-free WebSocket matchmaking server for the **Street Ball 3s**
Godot 4 online basketball game.

* **Zero npm dependencies** — the RFC 6455 WebSocket server is implemented
  from scratch on top of `node:http`, `node:crypto` and `node:net`.
* **Single file** — `matchmaker.js`, plain `node`, no build step.
* **Peer-to-peer gameplay** — the matchmaker only forms rooms and tells
  every player where the host's ENet server is; the game itself runs over
  ENet (Godot's `ENetMultiplayerPeer`).

## Requirements

* Node.js **>= 22** (the tests use the built-in `WebSocket` client and
  `node:test`; the server itself has no runtime requirements beyond Node).

## Running

```bash
node matchmaker.js --port 8080 --public-ip 203.0.113.10
```

or, equivalently:

```bash
npm start                                    # node matchmaker.js
node matchmaker.js --port 8080 --verbose
```

On startup the server prints one line, e.g.

```
[matchmaker] listening on 0.0.0.0:8080 | target=6 min_players=2 roster_timeout=15000ms | public ip: auto-detected per peer
```

`SIGINT` / `SIGTERM` shut it down gracefully.

### CLI flags

| Flag | Default | Description |
| --- | --- | --- |
| `--port <n>` | `8080` | TCP port to listen on. `0` picks an ephemeral port. |
| `--host <addr>` | `0.0.0.0` | Address to bind. |
| `--public-ip <addr>` | *(auto)* | Public IP handed to clients in `match.host` instead of the host's WebSocket peer address. Must be a valid IPv4/IPv6 address. |
| `--target <n>` | `6` | Players per room. Must be `>= 2`. |
| `--min-players <n>` | `2` | Minimum players needed to start a match. Must be `>= 2` and `<= --target`. |
| `--roster-timeout <ms>` | `15000` | Once at least `--min-players` are queued but fewer than `--target`, start the match anyway after this long. |
| `--verbose` | off | Log lifecycle events (connect, hello, queue, room, errors). |
| `-h`, `--help` | — | Print usage and exit. |

Bad flags exit with code `2` and a usage message; a bind failure exits with
code `1`.

### Health endpoint

`GET /health` (or `GET /`) returns live counters:

```json
{"ok":true,"clients":3,"queue":2,"rooms":1}
```

## Protocol

Every message is **one UTF-8 JSON object per WebSocket text frame**.
Binary frames are rejected with an error.

### Connection lifecycle

1. Open a WebSocket to `ws://<server>:<port>/`.
2. The **first** message must be `hello`; anything else returns an error.
3. Enter the queue with `queue`.
4. When your room is formed you either become the host (`you_are_host`) or
   are told you were placed in a room (`queued` with `position: 0`).
5. The host opens an ENet server and sends `host_ready`.
6. Everyone receives `match` and leaves the matchmaking flow — from here on
   the game is pure peer-to-peer ENet.

### Client → server

| Message | Description |
| --- | --- |
| `{"type":"hello","name":"PlayerName","version":"1.0"}` | Must be first. `name` is optional (defaults to `Player_<sid>`); control characters are stripped and the name is capped at 24 characters. `version` is informational. |
| `{"type":"queue","count":6,"min":2}` | Enter matchmaking. `count` (desired room size) and `min` (smallest acceptable room size) are optional and clamped into `[--min-players, --target]`; `min` is further clamped to `count`. |
| `{"type":"cancel"}` | Leave the queue. Only valid while queued (not while a room is forming). |
| `{"type":"host_ready","port":7777}` | Sent **only by the designated host** after its ENet socket is listening. `port` is optional; if omitted or invalid the designated port (7777) is used. |
| `{"type":"ping","t":<ms>}` | Application-level keepalive. `t` is echoed back. |

### Server → client

| Message | Description |
| --- | --- |
| `{"type":"welcome","sid":"<8 hex>","server_time":<ms>,"target":6,"min_players":2}` | Reply to `hello`. `sid` is your short, unique session id. |
| `{"type":"queued","position":<n>,"players":<n>,"target":6}` | Sent on `queue` and whenever the queue changes. `position` is your **1-based** place in the global FIFO queue, `players` is the queue length, `target` is the size of the room at the head of the queue. **`position: 0` means you were assigned to a room** — `players`/`target` then describe that room and you are waiting for `match`. |
| `{"type":"you_are_host","room":"<id>","port":7777}` | Sent to the **first** queued player of a formed room. Open an ENet server on `port`, then send `host_ready`. |
| `{"type":"match","room":"<id>","host_id":"<sid>","host":"<ip>","port":7777,"players":[{"id":"<sid>","name":"..."}]}` | Sent to **every** player in the room (host included) once the host sent `host_ready`. `host` is `--public-ip` if given, otherwise the host's WebSocket peer address. `players` is in queue order. |
| `{"type":"match_cancelled","reason":"..."}` | The room was torn down before `host_ready`. Everyone is dropped from matchmaking and must send `queue` again. Reasons: `host_disconnected`, `player_disconnected`. |
| `{"type":"error","code":"...","reason":"..."}` | Something was wrong with your message; the connection stays open (except for protocol/size violations, see below). |
| `{"type":"pong","t":<echo of your t>}` | Reply to `ping`. |

### Error codes

| `code` | Meaning |
| --- | --- |
| `expected_hello` | The first message was not `hello`. |
| `already_welcomed` | `hello` was sent twice. |
| `bad_json` | Frame was not valid JSON, or not a JSON object. |
| `bad_message` | Object without a string `type` field. |
| `bad_encoding` | Text frame was not valid UTF-8. |
| `unknown_type` | Unknown `type`. |
| `not_queued` | `cancel` while not in the queue. |
| `in_room` | `queue` while a room is already forming for you. |
| `no_room` | `host_ready` while you are not in a pending room. |
| `not_host` | `host_ready` from someone who is not the room's host. |
| `binary_unsupported` | A binary frame was sent. |
| `protocol` | RFC 6455 violation (unmasked client frame, reserved bits, malformed control frame, …). The connection is then closed with code **1002**. |
| `too_large` | Message exceeds the 64 KB payload limit. The connection is then closed with code **1009**. |

### Matchmaking semantics

* **One global FIFO queue.**
* The player at the head of the queue decides the next room's size
  (`count`), so mixed requests are resolved in arrival order.
* A room forms **immediately** when `queue.length >= count` of the head.
* Otherwise, once the queue holds at least `min` players (and still fewer
  than `count`), a `--roster-timeout` countdown starts; when it expires the
  room forms with whatever is there — at least `min`, never fewer.
* Every selected member's `min` must be satisfiable; if a member asked for a
  larger minimum than the head's `count`, the room grows to accommodate them
  (never past `--target`), and formation waits until enough players join.
* The **first** player of the room is the host (`you_are_host`); the others
  only receive `queued` updates.
* The room is *pending* until the host sends `host_ready`; only then is
  `match` delivered to everyone.
* If the host (or any other member) disconnects while the room is pending,
  the room is cancelled and the survivors get `match_cancelled`.
* After `match` is delivered the group leaves matchmaking entirely.
* Disconnects clean up the queue, pending rooms and the client registry —
  nothing is ever left behind.

### WebSocket details

* Handshake validated (`Sec-WebSocket-Version: 13`), correct
  `Sec-WebSocket-Accept` computed with SHA-1.
* Text, continuation (fragmented), close, ping and pong frames are supported;
  client frames are unmasked-checked (they **must** be masked), server frames
  are never masked.
* Payload limit is **64 KB** per message, counting all fragments.
* Control frames must be unfragmented and ≤ 125 bytes.
* The server never fragments outbound frames.

## Testing

```bash
cd server
npm test          # node --test test.js
```

The suite boots a real server on an ephemeral `127.0.0.1` port for every
test and covers:

1. `hello`/`welcome` handshake and the HTTP health endpoint
2. queue position broadcasts and clamping of `count`
3. the full six-player flow: `you_are_host` → `host_ready` → `match`
   delivered to all six with the right host IP, port and player list
4. the `--roster-timeout` flow with only two players
5. host disconnect before `host_ready` → `match_cancelled` (+ requeue)
6. non-host disconnect before `host_ready` → `match_cancelled`
7. malformed / oversized / binary messages → graceful `error` replies
8. application-level `ping`/`pong`
9. the RFC 6455 codec itself over a raw socket: handshake accept key,
   frame-level ping/pong, fragmented message reassembly, rejection of
   unmasked frames with close code 1002.

## Files

| File | Purpose |
| --- | --- |
| `matchmaker.js` | The server (WebSocket + matchmaking + CLI). |
| `test.js` | Automated tests (`node:test` + `assert`). |
| `package.json` | `npm start` / `npm test` scripts. |
| `README.md` | This document. |
