#!/bin/sh
# Builds ZCCamcorder.exe on Linux. Needs g++-mingw-w64-x86-64-posix.
cd "$(dirname "$0")" && x86_64-w64-mingw32-g++-posix -std=c++17 -O3 -msse4.1 -Wall -Wextra -municode -mwindows -static -s \
  -o ../apps/lua/ZCCamcorder/ZCCamcorder.exe main.cpp -lmfreadwrite -lmfplat -lmfuuid -ld3d11 -ldxgi -lole32 -luuid -lwinmm
