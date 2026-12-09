#!/bin/sh
# SBV2 Core ML 0.2.0 を、メモリの少ない iPhone で起動時に落ちないよう調整する。
# パッケージの取得物は読み取り専用なので、ビルドの前にここから書き換える。
set -eu

ROOT="${SRCROOT:-$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)}"
PATCH="$ROOT/scripts/sbv2-low-memory.patch"

apply_one() {
  dir="$1"
  voice="$dir/Sources/SBV2CoreML/StyleBertVits2CoreMLVoice.swift"
  [ -f "$voice" ] || return 0
  if grep -q "keepsFewResidentModels" "$voice"; then
    return 0
  fi
  chmod -R u+w "$dir/Sources/SBV2CoreML" "$dir/Sources/SBV2Native" "$dir/Sources/SBV2Native/include"
  patch -p1 -d "$dir" < "$PATCH"
  echo "applied low-memory patch: $dir"
}

if [ -n "${BUILD_DIR:-}" ]; then
  apply_one "$BUILD_DIR/../../SourcePackages/checkouts/sbv2-coreml"
fi
apply_one "$ROOT/build/DerivedData/SourcePackages/checkouts/sbv2-coreml"
for dir in "$HOME/Library/Developer/Xcode/DerivedData"/AIConversation-*/SourcePackages/checkouts/sbv2-coreml; do
  apply_one "$dir"
done
