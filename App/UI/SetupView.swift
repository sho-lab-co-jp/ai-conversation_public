import SwiftUI

/// 初回の準備画面。音声認識モデル・声モデルを取り込み、声を読み込む。
struct SetupView: View {
    let engine: ConversationEngine
    @State private var showingSettings = false

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 10) {
                    Image(systemName: "bubble.left.and.text.bubble.right.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(Theme.listening)
                    Text("AIと会話").font(.title.weight(.bold))
                    Text("声で話しかけると、AI が声で答えます。\nはじめに、耳と口のモデルを用意します。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 32)

                VStack(spacing: 0) {
                    StepRow(title: "耳：日本語の音声認識", detail: engine.earDetail,
                            state: engine.setup.speech)
                    Divider()
                    StepRow(title: "口：共通モデル（BERT・辞書）",
                            detail: engine.settings.commonVariant.label,
                            state: engine.setup.common)
                    Divider()
                    StepRow(title: "口：声モデル", detail: "JVNV F1（女性の声・約290 MB）",
                            state: engine.setup.voice)
                    Divider()
                    StepRow(title: "口：声の読み込み", detail: "Core ML で読み込んで試しに話す",
                            state: engine.setup.warmUp)
                    Divider()
                    StepRow(title: "頭：\(engine.settings.effectiveModel)",
                            detail: engine.hasAPIKey ? "APIキー：設定済み" : "APIキー：未設定（設定画面で入力できます）",
                            state: engine.hasAPIKey ? .done : .failed("APIキーがありません"))
                }
                .padding(.horizontal, 16)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.panel))

                if !engine.setup.downloadDetail.isEmpty {
                    Text(engine.setup.downloadDetail)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if let error = engine.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                }

                VStack(spacing: 10) {
                    Button {
                        Task { await engine.prepare() }
                    } label: {
                        Text(buttonTitle)
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.listening)
                    .controlSize(.large)
                    .disabled(engine.isPreparing)
                    .accessibilityIdentifier("prepare")

                    if !engine.hasModels {
                        Text(downloadNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    Button("設定") { showingSettings = true }
                        .buttonStyle(.borderless)
                }
            }
            .padding(24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .sheet(isPresented: $showingSettings) {
            SettingsView(engine: engine)
        }
    }

    private var downloadNote: String {
        if engine.recognizesOnDevice {
            return "Wi-Fi でのダウンロードをおすすめします。取得後は、声の合成と音声認識は端末内で動きます。"
        }
        return "Wi-Fi でのダウンロードをおすすめします。声の合成は端末内で動きます。音声認識はこの端末では Apple のサーバを使います。"
    }

    private var buttonTitle: String {
        if engine.isPreparing { return "準備しています…" }
        if engine.errorMessage != nil { return "もう一度試す" }
        if engine.hasModels { return "準備する" }
        let size = engine.settings.commonVariant == .float32 ? "約1.8 GB" : "約0.8 GB"
        return "モデルをダウンロードして準備（\(size)）"
    }
}

private struct StepRow: View {
    let title: String
    let detail: String
    let state: SetupStepState

    var body: some View {
        HStack(spacing: 14) {
            icon.frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
                if case .running(let fraction?) = state {
                    ProgressView(value: fraction).tint(Theme.listening)
                }
                if case .failed(let message) = state {
                    Text(message).font(.caption2).foregroundStyle(.orange).lineLimit(3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
    }

    @ViewBuilder private var icon: some View {
        switch state {
        case .waiting:
            Image(systemName: "circle").foregroundStyle(.tertiary)
        case .running:
            ProgressView().controlSize(.small)
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.listening)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
        }
    }
}
