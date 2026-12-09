# AIと会話

声で話しかけると、AI が声で答える会話アプリです（iPhone・iPad・Mac）。

| 役割 | 使うもの | 動く場所 |
|---|---|---|
| 耳（聞き取り） | Apple の `SpeechTranscriber`（iOS 26 / macOS 26 のリアルタイム認識）。使えない端末では従来の `SFSpeechRecognizer` | 端末内。従来方式で端末内のモデルが無いときだけ Apple のサーバ |
| 頭（返事を考える） | **Gemini 3.5 Flash-Lite**（`gemini-3.5-flash-lite`、思考レベル `minimal`、ストリーミング）。設定で別のモデル名も指定できる | Google のサーバ |
| 口（話す） | **SBV2 Core ML**（Style-Bert-VITS2 JP-Extra、声は JVNV F1） | 端末内 |

## しくみ

```
マイク ─▶ SpeechTranscriber（途中結果を逐次表示）
            │ 認識結果が 0.9 秒止まり、声も止んだら「話し終わり」
            ▼
        結果を確定 ─▶ Gemini（返答を少しずつ受信）
                          │ 1 文届くたびに
                          ▼
                     SBV2 で合成 ─▶ 順に再生 ─▶ また聞く
```

- 返事は **1 文ずつ合成して再生**するので、全文を待たずに話し始めます。
- AI が話している間はマイクを止めます（自分の声を聞き取らないため）。丸いボタンか「割り込む」で止められます。
  設定で「割り込めるようにする」をオンにすると、エコーキャンセルを使って話している途中でも声で割り込めます。
  - 雑音を「あ」などと拾っただけのときや、AI 自身の声を聞き返しただけのときは、割り込みとして扱いません。
  - エコーキャンセルを使えない機器では、自動で割り込みなしの会話になります。
  - 割り込みモードを録音済みの音声で試すときは、その音声を Mac 本体とは別のスピーカーから流してください。
    Mac 本体から出た音は、AI の声と同じ「消すべき音」として扱われ、聞き取られません。
- 会話の履歴は Gemini に毎回渡すので、前の話の続きができます（直近 40 発話まで）。
- 話した内容は端末内に残ります。時計のボタンから過去の会話を開くと、その続きから話せます。記録が残っているときに「会話をはじめる」を押すと、続きから話すか、新しい会話にするかを選べます。「新しい会話」にしても、過去の会話は一覧に残ります。
- 会話を終えると、その会話の Gemini 利用料の概算（円）を、使ったモデル名と一緒に、本文の下と履歴の一覧に小さい文字で残します。1ドル160.55円で、コードに書いた料金表（Gemini 3.1 Flash-Lite と Gemini 3.5 Flash-Lite）から計算しています。
- 自分の APIキーを設定していないときは、会話している時間を1日15分までとします。日付が変わると戻ります。設定で自分の APIキーを入れると、その端末では上限が外れます。自分のキーの料金は、そのキーのアカウントにかかります。
- iPhone では、スピーカーのボタンで、外側のスピーカーと電話の受話器スピーカーを切り替えられます。イヤホンを付けているときはイヤホンから聞こえます。

## 必要なもの

- iPhone / iPad：**iOS 26 以上**。SpeechTranscriber を使えない端末では、従来の音声認識（`SFSpeechRecognizer`）を使います
- Mac：**macOS 26 以上**の Apple シリコン Mac
- Xcode（このリポジトリは Xcode 27.2 で確認）、[XcodeGen](https://github.com/yonaskolb/XcodeGen)
- Gemini の APIキー
- 初回だけモデルのダウンロード：声の共通モデル FP32 約 1.5 GB＋声モデル約 0.3 GB（INT8 版なら合計約 0.8 GB）、日本語の音声認識モデル

## はじめかた

1. `.env.example` を `.env` にコピーし、`GEMINI_API_KEY=` にキーを書く（`.env` は git に入りません）。
2. プロジェクトを作る（`project.yml` から生成します）。自分の Apple ID でビルドするときは、先に `project.yml` の `DEVELOPMENT_TEAM` を自分のチーム ID に書き換え、必要ならバンドル ID（`jp.co.sholab.aiconversation`）も変えてください。

   ```bash
   xcodegen generate
   ```

3. `AIConversation.xcodeproj` を開き、スキーム `AIConversation-iOS` か `AIConversation-macOS` を選んで実行。
4. 初回は「モデルをダウンロードして準備」を押す。終わると会話画面になります。
5. 「会話をはじめる」を押して話しかける。

APIキーはビルド時に `scripts/embed-secrets.sh` が `.env`（なければ環境変数 `GEMINI_API_KEY`）から読み、
アプリ内の `Secrets.plist` に書き込みます。キーを変えたらビルドし直してください。
アプリの設定画面で入力したキー（キーチェーンに保存）があれば、そちらを優先します。

> アプリに埋め込んだキーは、アプリを配布すると取り出せてしまいます。社内・個人での利用を前提にしています。
> 配布する場合は、キーを持つ中継サーバを用意してください。

## 設定できること

- 話し終わりを待つ時間（0.5〜2.5 秒、既定 0.9 秒）
- AI の話に声で割り込めるようにする（エコーキャンセル）
- 声の話し方（ふつう・うれしい・かなしい など 7 種）と速さ（0.7〜3.0 倍）。会話画面のスライダーでも変えられ、次の文から反映される
- AI のキャラクター（Gemini への指示文）
- Gemini の APIキー・モデル名
- 共通モデルの版（FP32：準備が速い／INT8：容量が小さい）

## 動作確認（自己テスト）

人がいなくても「耳 → 頭 → 口」を通しで確かめられます。質問文を SBV2 で音声にし、
マイクの代わりに音声認識へ流し込み、あとは通常の会話と同じ経路で 3 往復します。

```bash
# Mac（終わるとアプリが閉じ、合格なら終了コード 0）
build/DerivedData/Build/Products/Debug/AIConversation.app/Contents/MacOS/AIConversation --self-test --exit-after-test
```

```bash
# iPhone（インストール済みのアプリを自己テストで起動）
xcrun devicectl device process launch --device <UDID> --terminate-existing jp.co.sholab.aiconversation --self-test
```

結果と、各往復の所要時間（話し終わりの判定・認識の確定・Gemini の最初の文字・最初の音が出るまで）は
次の JSON に書き出します。

| | 場所 |
|---|---|
| Mac | `~/Library/Application Support/jp.co.sholab.aiconversation/Logs/` |
| iPhone | アプリの Documents/Logs（「ファイル」アプリ → このiPhone内 → AIと会話） |

- `self-test.json`：自己テストの結果
- `conversation-log.json`：会話ごとの所要時間の記録

そのほかの起動引数：`--auto-start`（準備後すぐ会話を始める）、`--prepare`（確認なしでモデルを取得）、
`--barge-in`（その起動のあいだだけ割り込みをオンにする）。

単体テスト（文の切り出し・読み上げ用の整形・話し終わりの判定・Gemini の要求と応答・ヘッジ要求・聞き取りの選別・自分の声の聞き返しの判定・会話履歴）：

```bash
xcodebuild -project AIConversation.xcodeproj -scheme AIConversation-macOS -destination 'platform=macOS,arch=arm64' test
```

## フォルダ構成

```
App/
  Core/          画面や機器に依存しない処理（単体テストの対象）
  Ear/           マイクと音声認識（AudioIO, SpeechListener）
  Brain/         Gemini API（GeminiClient）
  Mouth/         SBV2 のモデル取得と音声合成（ModelStore, VoiceEngine）
  Conversation/  会話の進行（ConversationEngine）、設定、記録、自己テスト
  UI/            画面（SwiftUI）
Tests/           単体テスト（Swift Testing）
scripts/         APIキーの埋め込み、アイコン生成
project.yml      XcodeGen の設定
```

## ライセンス上の注意

音声合成まわりの OSS に利用料はない。外部へ配るときは、下表の条件がかかる。耳（SpeechTranscriber）は Apple の機能、頭（Gemini API）は Google の API で、いずれも OSS ではない。

確認日は 2026-12-08。根拠は SBV2 Core ML 0.2.0 の `LICENSE`（AGPL-3.0）と [ライセンスガイド](https://github.com/Corvelis/sbv2-coreml/blob/main/docs/licenses.ja.md)。

| 対象 | ライセンス | 商用 | 外へ配るときの条件 |
|---|---|---|---|
| SBV2 Core ML 0.2.0（中の Style-Bert-VITS2 も含む） | AGPL-3.0 | 可 | このアプリの対応ソースを AGPL-3.0 で渡せるようにする |
| 声 JVNV F1 と共通の日本語 DeBERTa | CC BY-SA 4.0 | 可 | 作者・ライセンスの表示。改変したモデルは同じ CC BY-SA で渡す |
| Open JTalk 辞書 | 修正 BSD | 可 | 著作権表示とライセンス文を残す |

- 社内や個人の端末だけで使う場合は、追加の利用料なしで使える。
- App Store や顧客へバイナリを渡す場合、AGPL-3.0 のライブラリを結合したアプリになる。このアプリの対応ソースも AGPL-3.0 で公開する。ソースを閉じた有料アプリとしては条件を満たせない。サーバに載せて合成結果だけ返す場合も、AGPL のソース提供の対象になる。
- 声と BERT はコードとは別条件である。端末へ渡すときは表示を付け、改変したモデルは CC BY-SA 4.0 のまま渡す。アプリの Swift コードまで CC BY-SA にする義務はない。
- Open JTalk 辞書は、表示を残せば改変物を同じライセンスにする義務はない。

### このアプリのソースコード

このアプリのソースは AGPL-3.0 で <https://github.com/sho-lab-co-jp/ai-conversation_public> に公開する。アプリ内（設定 → ライセンス）と LP からもここへリンクしている。

- 公開するのはアプリのビルドに要るもの（`App/`・`Tests/`・`Config/`・`scripts/`・`project.yml`・`AIConversation.xcodeproj`・`LICENSE`・`README.md`・`.env.example`）。
- 社内向けの文書（`CLAUDE.md`・`AGENTS.md`）、`.env`、`.specstory/`、紹介用の素材（`promo/`）、検証用アプリ（`mini-programs/`）は出さない。
- 開発用の非公開リポジトリの履歴は持ち込まず、公開する版の写しだけを公開用リポジトリにコミットする。リリースした版にはタグ（例：`v0.1.0`）を付け、配った版とソースを対応させる。
