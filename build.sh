#!/bin/bash
set -eu
cd "$(dirname "$0")"
APP="${APP:-$HOME/Applications/Lik.app}"
D="$APP/Contents"
O=/opt/homebrew/opt/opencv
mkdir -p "$D/MacOS" "$D/Resources"
cp Models/*LICENSE Models/*2022mar.onnx Models/*2021dec.onnx "$D/Resources/"
cp Info.plist "$D/"
clang++ -std=c++17 -O2 -I"$O/include/opencv4" -c face.cpp -o face.o
swiftc -O main.swift Checks.swift Screen.swift face.o -L"$O/lib" -lopencv_objdetect -lopencv_imgproc -lopencv_core -lc++ -Xlinker -rpath -Xlinker "$O/lib" -o "$D/MacOS/Lik"
codesign --force --sign - "$APP"
"$D/MacOS/Lik" --test
