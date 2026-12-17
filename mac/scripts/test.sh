#!/bin/zsh
# Runs the test suite. Pass --integration to also run the full speech pipeline over the audio fixture
# (downloads models on first run, takes about a minute).
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "${1:-}" == "--integration" ]]; then
    export EARSHOT_INTEGRATION=1
    shift
fi
# --benchmark: only the accuracy comparison with Apple's recognizer alone (about 11 minutes; the table is printed and
# written to build/accuracy.md).
if [[ "${1:-}" == "--benchmark" ]]; then
    export EARSHOT_BENCHMARK=1 EARSHOT_BENCHMARK_REPORT="$PWD/build/accuracy.md"
    shift
    set -- --filter AccuracyBenchmarkTests "$@"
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

# The BlackHole suite plays speech into the virtual device and records it back; with the model-loading suites
# running alongside it missed words, so in a full integration run it goes on its own afterwards (BACKLOG 10).
if [[ -n "${EARSHOT_INTEGRATION:-}" && $# -eq 0 ]]; then
    swift test "${FLAGS[@]}" --skip BlackHoleIntegrationTests
    swift test "${FLAGS[@]}" --filter BlackHoleIntegrationTests
else
    swift test "${FLAGS[@]}" "$@"
fi
