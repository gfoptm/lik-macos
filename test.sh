#!/bin/bash
set -eu
cd "$(dirname "$0")"
export APP="$PWD/.stage/Lik.app"
bash build.sh
"$APP/Contents/MacOS/Lik" --layout
# Exercise the same state transitions without showing windows, camera or Keychain access.
mkdir -p .stage/simulation
sed -e 's/if CommandLine.arguments.contains("--layout") {/if false {/' \
 -e 's/profile = loadProfile()$/profile = Array(repeating:0,count:128)/' \
 -e 's/pin = PIN.load()$/pin = PIN("731954")/' \
 -e 's/var armed: Bool .*/var armed: Bool {ready}/' \
 -e 's/w.orderFrontRegardless()/w.contentView?.layoutSubtreeIfNeeded()/' \
 -e '/func focus() {/a\
    return
' -e '/func scan() {/a\
    fatalError("test must not activate a camera")
' -e '/if !armed || CommandLine.arguments.contains("--setup")/r simulation.inc' main.swift >.stage/simulation/main.swift
O=/opt/homebrew/opt/opencv
swiftc .stage/simulation/main.swift Checks.swift Screen.swift face.o -L"$O/lib" -lopencv_objdetect -lopencv_imgproc -lopencv_core -lc++ -Xlinker -rpath -Xlinker "$O/lib" -o .stage/simulation/check
.stage/simulation/check
