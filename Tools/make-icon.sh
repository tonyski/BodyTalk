#!/bin/sh
# 渲染 1024×1024 的 App 图标（墨蓝底偶人大头特写，扁平画法见 Tools/icon/main.swift）。
set -e
cd "$(dirname "$0")/.."
BIN="$(mktemp -d)/icongen"
swiftc -O -o "$BIN" Tools/icon/main.swift
"$BIN" BodyTalk/Assets.xcassets/AppIcon.appiconset/AppIcon.png
# App Store 不接受带透明通道的图标：转一次 JPEG 去掉 alpha
ICON=BodyTalk/Assets.xcassets/AppIcon.appiconset/AppIcon.png
TMP="$(mktemp -d)/icon.jpg"
sips -s format jpeg -s formatOptions best "$ICON" --out "$TMP" >/dev/null
sips -s format png "$TMP" --out "$ICON" >/dev/null
