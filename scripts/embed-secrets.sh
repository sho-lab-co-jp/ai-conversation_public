#!/bin/sh
# ビルド時に Gemini の API キーをアプリへ埋め込む。
# 優先順位: プロジェクト直下の .env の GEMINI_API_KEY → ビルド環境の環境変数 GEMINI_API_KEY。
# キーはリポジトリに含めず、ビルド成果物（.app 内の Secrets.plist）にだけ書き出す。
set -eu

ENV_FILE="${SRCROOT}/.env"

read_env() {
  # KEY=value / export KEY=value / 引用符付きに対応。最後に書かれた値を使う。
  name="$1"
  [ -f "$ENV_FILE" ] || return 0
  grep -E "^[[:space:]]*(export[[:space:]]+)?${name}[[:space:]]*=" "$ENV_FILE" | tail -n 1 |
    sed -E 's/^[^=]*=[[:space:]]*//; s/[[:space:]]+#.*$//; s/[[:space:]]*$//; s/^"(.*)"$/\1/; s/^'"'"'(.*)'"'"'$/\1/' | tr -d '\r'
}

KEY="$(read_env GEMINI_API_KEY)"
SOURCE=".env"
if [ -z "$KEY" ]; then
  KEY="${GEMINI_API_KEY:-}"
  SOURCE="環境変数"
fi
MODEL="$(read_env GEMINI_MODEL)"

OUT_DIR="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}"
OUT="${OUT_DIR}/Secrets.plist"
mkdir -p "$OUT_DIR"
rm -f "$OUT"
plutil -create xml1 "$OUT"
plutil -insert GeminiAPIKey -string "$KEY" "$OUT"
plutil -insert GeminiModel -string "$MODEL" "$OUT"

if [ -z "$KEY" ]; then
  echo "warning: GEMINI_API_KEY が見つかりません。${ENV_FILE} に GEMINI_API_KEY=... を書くか、アプリの設定画面で入力してください。"
else
  echo "Gemini APIキーを埋め込みました（取得元: ${SOURCE}）"
fi
