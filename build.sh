#!/usr/bin/env sh
# Export the game for both platforms:
#   build/linux/   streetball3s.x86_64 + .pck
#   build/windows/ streetball3s.exe + .pck (exe gets the SB3 icon; the
#                  engine's Windows template ships with its own branding)
set -e
GODOT="${GODOT:-$HOME/tools/godot/Godot_v4.7.2-stable_linux.x86_64}"
cd "$(dirname "$0")"
rm -f build/streetball3s.pck build/streetball3s.exe build/streetball3s.x86_64
mkdir -p build/linux build/windows

"$GODOT" --headless --path . --export-release "Linux" build/linux/streetball3s.x86_64
echo "built: $(pwd)/build/linux/streetball3s.x86_64"

"$GODOT" --headless --path . --export-release "Windows" build/windows/streetball3s.exe
python3 tools/patch_exe_icon.py
echo "built: $(pwd)/build/windows/streetball3s.exe"
