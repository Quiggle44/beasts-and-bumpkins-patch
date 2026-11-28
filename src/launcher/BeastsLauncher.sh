#!/bin/sh
# BeastsLauncher.sh - Linux counterpart of BeastsLauncher.exe.
# Starts data/bb_launcher.py (next to this script), which runs the game with Wine.
#   ./BeastsLauncher.sh           open the launcher window
#   ./BeastsLauncher.sh --play    start the game with the saved settings
# MIT License - see data/licenses/LICENSE-bb-patch.txt
here=$(dirname "$(readlink -f "$0")")
script="$here/data/bb_launcher.py"
if [ ! -f "$script" ]; then
    echo "Could not find data/bb_launcher.py next to BeastsLauncher.sh." >&2
    echo "Keep BeastsLauncher.sh and the data folder together." >&2
    exit 1
fi
if ! command -v python3 >/dev/null 2>&1; then
    echo "python3 is required (install it with your package manager)." >&2
    exit 1
fi
exec python3 "$script" "$@"
