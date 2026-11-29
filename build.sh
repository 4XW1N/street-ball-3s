#!/usr/bin/env sh
# Export the game for both platforms:
#   build/linux/   streetball3v3.x86_64 + .pck
#   build/windows/ streetball3v3.exe + .pck (exe gets the SB3 icon; the
#                  engine's Windows template ships with its own branding)
set -e
GODOT="${GODOT:-$HOME/tools/godot/Godot_v4.7.2-stable_linux.x86_64}"
cd "$(dirname "$0")"
rm -f build/streetball3v3.pck build/streetball3v3.exe build/streetball3v3.x86_64
mkdir -p build/linux build/windows

"$GODOT" --headless --path . --export-release "Linux" build/linux/streetball3v3.x86_64
echo "built: $(pwd)/build/linux/streetball3v3.x86_64"

"$GODOT" --headless --path . --export-release "Windows" build/windows/streetball3v3.exe
python3 tools/patch_exe_icon.py
echo "built: $(pwd)/build/windows/streetball3v3.exe"
