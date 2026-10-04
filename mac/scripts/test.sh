#!/bin/zsh
# Runs the test suite. Pass --integration to also run the full speech pipeline over the audio fixture
# (downloads models on first run, takes about a minute).
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "${1:-}" == "--integration" ]]; then
    export EARSHOT_INTEGRATION=1
    shift
fi

# Without Xcode, Swift Testing lives inside the Command Line Tools and must be put on the search paths.
FLAGS=()
if ! xcode-select -p | grep -q Xcode.app; then
    CLT=/Library/Developer/CommandLineTools/Library/Developer
    FLAGS=(-Xswiftc -F -Xswiftc $CLT/Frameworks
           -Xlinker -F -Xlinker $CLT/Frameworks
           -Xlinker -rpath -Xlinker $CLT/Frameworks
           -Xlinker -rpath -Xlinker $CLT/usr/lib)
fi

swift test "${FLAGS[@]}" "$@"
