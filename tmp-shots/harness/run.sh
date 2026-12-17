#!/bin/zsh
# 截改前 / 改后对照图。用法（在仓库根目录）：
#   tmp-shots/harness/run.sh <输出目录，如 tmp-shots/after> [模拟器名，默认「BT Shots iPhone 17」]
# 做的事：临时把两个截图 target 插进 project.yml → xcodegen → 构建（ad-hoc 签名，否则 CloudKit 闪退）
# → 中文、英文各跑一遍 UITest（每种语言前先删掉 App）和付费墙宿主测试 → 缩到宽 600 → 还原 project.yml。
# App 只做浅色（Info.plist 里 UIUserInterfaceStyle = Light），不用截深色。
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
OUT="${1:?输出目录}"
SIM_NAME="${2:-BT Shots iPhone 17}"
UDID=$(xcrun simctl list devices | grep -F "$SIM_NAME (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
RAW="$OUT/raw"
DD=/tmp/bt-shots-dd
mkdir -p "$RAW"

cp project.yml /tmp/bt-shots-project.yml.bak
trap 'cp /tmp/bt-shots-project.yml.bak project.yml; xcodegen generate >/dev/null' EXIT
python3 - <<'EOF'
p = open('project.yml').read()
targets = open('tmp-shots/harness/project-shots.yml').read().split('\n', 1)[1]
scheme = open('tmp-shots/harness/scheme-shots.yml').read()
p = p.replace('\nschemes:\n', '\n' + targets + 'schemes:\n' + scheme, 1)
open('project.yml', 'w').write(p)
EOF
xcodegen generate >/dev/null
xcrun simctl boot "$UDID" 2>/dev/null || true

xcodebuild -project BodyTalk.xcodeproj -scheme BodyTalkShots -destination "id=$UDID" -derivedDataPath "$DD" \
  CODE_SIGN_IDENTITY=- build-for-testing | grep -E "error:|\*\* .*BUILD" || true

for L in zh en; do
  [[ $L == zh ]] && TL=zh-Hans || TL=en
  xcrun simctl uninstall "$UDID" com.bodytalk.app || true
  TEST_RUNNER_SHOTS_LANG=$L TEST_RUNNER_SHOTS_OUT="$PWD/$RAW" \
  xcodebuild -project BodyTalk.xcodeproj -scheme BodyTalkShots -destination "id=$UDID" -derivedDataPath "$DD" \
    -parallel-testing-enabled NO -testLanguage "$TL" CODE_SIGN_IDENTITY=- test-without-building \
    | grep -E "error|failed|passed|找不到" || true
done

for f in "$RAW"/*.png; do
  sips --resampleWidth 600 "$f" --out "$OUT/$(basename "$f")" >/dev/null
done
rm -rf "$RAW"
# 比赛计划不能滚时 b2、b3 和 b 一样，删掉
for L in zh en; do
  for n in b2 b3; do
    f="$OUT/$n-$L-light.png"
    if [[ -f $f ]] && cmp -s "$f" "$OUT/b-$L-light.png"; then rm "$f"; fi
  done
done
ls "$OUT"
