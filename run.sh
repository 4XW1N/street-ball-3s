#!/usr/bin/env sh
# Run Streetball 3v3 straight from source.
#   ./run.sh                 start at the main menu
#   ./run.sh -- --quick      jump into an offline game (debug)
set -e
GODOT="${GODOT:-$HOME/tools/godot/Godot_v4.7.2-stable_linux.x86_64}"
exec "$GODOT" --path "$(dirname "$0")" "$@"
