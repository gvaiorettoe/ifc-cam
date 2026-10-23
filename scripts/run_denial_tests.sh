#!/bin/bash
# 架次 3/4 权限拒绝矩阵编排（交接文档/2026-10-22-真机验收清单.md 配套）。
# iOS 27 设置 App 自动化真机不可靠（搜索焦点/开关 tap），改为：
# 每个拒绝用例执行「devicectl 卸载（重置 TCC）→ 安装 → XCUITest 点系统弹层『不允许』」。
# 用法：zsh scripts/run_denial_tests.sh [单个用例名]
set -uo pipefail
cd "$(dirname "$0")/.."

DEVICE=00008150-00016C5836E8C01C
PROJ="ios program/IFC Cam/IFC Cam.xcodeproj"
DD="ios program/IFC Cam/DerivedData"
APP="$DD/Build/Products/Debug-iphoneos/IFC Cam.app"

TESTS=(
  testCameraDenied_chineseGuidance
  testLocationDenied_shootSucceedsWithGuidance
  testMicDenied_voiceNoteGuidance
  testPhotosDenied_exportShowsChineseGuidance
)
if [ $# -ge 1 ]; then TESTS=("$1"); fi

echo "== 构建 =="
xcodebuild build -project "$PROJ" -scheme "IFC Cam" -configuration Debug \
  -destination "id=$DEVICE" -derivedDataPath "$DD" 2>&1 | tail -1

FAILED=()
for t in "${TESTS[@]}"; do
  echo "== 重装并重置权限：$t =="
  xcrun devicectl device uninstall app --device "$DEVICE" top.ifccam.app >/dev/null 2>&1
  xcrun devicectl device install app --device "$DEVICE" "$APP" >/dev/null
  if xcodebuild test -project "$PROJ" -scheme "IFC Cam" -configuration Debug \
      -destination "id=$DEVICE" -derivedDataPath "$DD" \
      -only-testing:"IFC CamUITests/DeviceDenialTests/$t" \
      > "tmp_verify/device/denial-$t.log" 2>&1; then
    echo "PASS $t"
  else
    echo "FAIL $t（日志 tmp_verify/device/denial-$t.log）"
    FAILED+=("$t")
  fi
done

echo "== 收尾：再重装一次，把权限留在未决/可授予状态 =="
xcrun devicectl device uninstall app --device "$DEVICE" top.ifccam.app >/dev/null 2>&1
xcrun devicectl device install app --device "$DEVICE" "$APP" >/dev/null

if [ ${#FAILED[@]} -gt 0 ]; then
  echo "未通过：${FAILED[*]}"
  exit 1
fi
echo "拒绝矩阵全部通过"
