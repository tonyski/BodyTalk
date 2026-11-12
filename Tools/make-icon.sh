#!/bin/sh
# 用 App 里同一份 DollView 代码渲染 1024×1024 的 App 图标。
set -e
cd "$(dirname "$0")/.."
BIN="$(mktemp -d)/icongen"
swiftc -O -o "$BIN" \
  Shared/Models.swift Shared/WeatherEngine.swift \
  Shared/DollView.swift Shared/WeatherStyle.swift Tools/icon/main.swift
"$BIN" BodyTalk/Assets.xcassets/AppIcon.appiconset/AppIcon.png
# App Store 不接受带透明通道的图标：转一次 JPEG 去掉 alpha
ICON=BodyTalk/Assets.xcassets/AppIcon.appiconset/AppIcon.png
TMP="$(mktemp -d)/icon.jpg"
sips -s format jpeg -s formatOptions best "$ICON" --out "$TMP" >/dev/null
sips -s format png "$TMP" --out "$ICON" >/dev/null
