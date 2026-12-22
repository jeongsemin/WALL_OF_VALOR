#!/usr/bin/env bash
# Builds the Windows and Linux executables into ../build (from the game folder).
# Needs Godot 4.6 and its export templates (Editor > Manage Export Templates, or
# Godot_v4.6-stable_export_templates.tpz from the Godot GitHub releases).
set -euo pipefail
cd "$(dirname "$0")"
GODOT="${GODOT:-godot}"
mkdir -p ../build/windows ../build/linux
"$GODOT" --headless --path . --import
"$GODOT" --headless --path . --export-release "Windows" ../build/windows/ThirtyWinters.exe
"$GODOT" --headless --path . --export-release "Linux" ../build/linux/ThirtyWinters.x86_64
cp fonts/OFL.txt ../build/windows/FONT_LICENSE_OFL.txt
cp fonts/OFL.txt ../build/linux/FONT_LICENSE_OFL.txt
echo "Built: ../build/windows/ThirtyWinters.exe, ../build/linux/ThirtyWinters.x86_64"
