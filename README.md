<p align="center">
  <img src="assets/logo.png" alt="Street Ball 3s" width="480">
</p>

# Street Ball 3s

A 3s half-court streetball game for Linux/PC, built with **Godot 4**.
Dribble tricks, ankle-breakers, shot contests — playable offline against AI,
over LAN, or online through matchmaking.

Everything on screen is procedural: the court floor texture, the gym, the
ballers and the sound effects are all generated at runtime (no image or audio
assets).

## Screenshots

| Main menu | Lobby |
| --- | --- |
| ![Main menu](docs/menu.png) | ![Lobby](docs/lobby.png) |

<p align="center">
  <img src="docs/gameplay.png" alt="Gameplay" width="720">
</p>

## Quick start

```sh
./run.sh                 # main menu
./run.sh -- --quick      # straight into an offline 3s (debug)
```

Or open the project in the Godot 4 editor and press Play.

### Build a Linux binary

```sh
./build.sh               # -> build/streetball3s.x86_64
```

Requires Godot 4.7.2 with export templates (override the binary with
`GODOT=/path/to/godot ./build.sh`).

### Build an Android APK

```sh
# needs a JDK 17+ and the Android SDK (ANDROID_HOME set)
godot --headless --path . --export-release "Android" build/android/streetball3s.apk
```

The prebuilt APK is attached to the [latest release](https://github.com/4XW1N/street-ball-3s/releases/latest)
as `streetball3s-1.0.0.apk` (sideload it on Android 5.0+).

## Controls

| Key | Action |
| --- | --- |
| `WASD` | Move |
| `SHIFT` | Sprint (drains stamina) |
| `SPACE` | Shoot (hold to charge) / block when on defense |
| `J` | **Steal** on defense, **crossover** with the ball |
| `K` | Stepback |
| `L` | Drive (burst to the rim) |
| `J` + `L` | **Euro step** (chord the two keys; gathers out of a cross/drive) |
| `E` | Pass / call for the ball |
| `I` | Spin move |
| `U` | Behind-the-back |
| `ESC` | Pause |
| `F12` | Screenshot (debug) |

Tricks break ankles, shift the defender and build your **style meter** — a
full meter ignites your player for a window of boosted shots.

## Game rules

- First to **21**, must win by **2** (cap **28**).
- **14 s** shot clock; check the ball at the top of the key after a made basket.
- Shots are weighted by distance, contest, stamina and style; blocks and
  steals are resolved by the authoritative host.

## Online play

The matchmaker is a small zero-dependency Node.js WebSocket service:

```sh
node server/matchmaker.js --port 8080 --public-ip <your.ip.here> --verbose
```

Players pick **FIND MATCH** in the menu; the matchmaker pairs them into a
room, elects a host, and the clients connect peer-to-peer over ENet. The host
runs the authoritative simulation and streams snapshots; clients send input
and interpolate.

Test it locally with two clients:

```sh
./run.sh -- --find --name=Alice     # terminal 1
./run.sh -- --find --name=Bob       # terminal 2
```

## LAN play

**HOST LAN GAME** opens port `7777` and shows your address; friends use
**JOIN LAN GAME** with that address. Empty roster slots are filled with AI.

## Tests

```sh
cd server && node --test test.js    # matchmaker protocol tests (9 tests)
```

## Project layout

```
scripts/
  autoload/   Game (config/scenes), Sfx (procedural audio), Net (matchmaking + ENet)
  core/       Court geometry, input state
  match/      Simulation: player, ball, AI, rules, HUD
  menu/       Main menu, lobby, UI kit
  visual/     3D views: arena, player, ball, FX
scenes/       main_menu.tscn, lobby.tscn, match.tscn
server/       matchmaker.js + protocol tests
```

### Debug flags (after `--`)

`--quick` offline match · `--walk` movement self-test · `--keys` control-scheme
self-test · `--lanhost` open a LAN room · `--find [--name=X]` join matchmaking ·
`--shot=<path> [--shot_at=s]` timed screenshot
