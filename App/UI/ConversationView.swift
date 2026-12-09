import SwiftUI

struct ConversationView: View {
    let engine: ConversationEngine
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingSettings = false
    @State private var showingHistory = false
    @State private var showingStartChoice = false
    @State private var showingGeminiConsent = false
    /// 通知から来た電話を、同意のあとに始める。
    @State private var incomingCallWaitsForConsent = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.4)
            transcript
            controls
        }
        .background(Theme.background)
        .onAppear { engine.refreshDailyAllowance() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { engine.refreshDailyAllowance() }
        }
        .onChange(of: showingSettings) { _, showing in
            if !showing { engine.refreshDailyAllowance() }
        }
        .onReceive(NotificationCenter.default.publisher(for: IncomingCallCenter.notification)) { _ in
            handleIncomingCall()
        }
        .task { handleIncomingCall() }
        .sheet(isPresented: $showingSettings) {
            SettingsView(engine: engine)
        }
        .sheet(isPresented: $showingHistory) {
            HistoryView(engine: engine)
        }
        .sheet(isPresented: $showingGeminiConsent, onDismiss: {
            if incomingCallWaitsForConsent, !engine.settings.allowsGeminiSharing {
                incomingCallWaitsForConsent = false
                IncomingCallCenter.shared.consume()
            }
        }) {
            GeminiConsentSheet(engine: engine) {
                showingGeminiConsent = false
                if incomingCallWaitsForConsent {
                    incomingCallWaitsForConsent = false
                    IncomingCallCenter.shared.consume()
                    Task { await engine.startIncomingCall() }
                } else {
                    beginAfterConsent()
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("AIと会話").font(.headline)
                Text("耳：Apple 音声認識　頭：Gemini　口：SBV2")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if engine.canUseReceiver {
                Button {
                    engine.setPlayThroughReceiver(!engine.settings.playThroughReceiver)
                } label: {
                    Image(systemName: engine.settings.playThroughReceiver ? "phone.fill" : "speaker.wave.2.fill")
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(engine.settings.playThroughReceiver ? "受話器から聞いています" : "スピーカーから聞いています")
                .accessibilityHint("電話の受話器と、外側のスピーカーを切り替えます")
                .accessibilityIdentifier("receiver")
            }
            Button {
                showingHistory = true
            } label: {
                Image(systemName: "clock").font(.title3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("会話の履歴")
            .accessibilityIdentifier("history")
            Menu {
                Button("新しい会話", systemImage: "plus") {
                    Task { await engine.beginNewConversation() }
                }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3)
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("その他")
            Button {
                showingSettings = true
            } label: {
                Image(systemName: "gearshape").font(.title3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("設定")
            .accessibilityIdentifier("settings")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if engine.messages.isEmpty && engine.liveTranscript.isEmpty {
                        emptyState
                    }
                    ForEach(engine.messages) { message in
                        MessageBubble(message: message)
                            .id(message.id)
                    }
                    if !engine.liveTranscript.isEmpty {
                        MessageBubble(message: ChatMessage(role: .user, text: engine.liveTranscript, isLive: true))
                            .id("live")
                    }
                    if let cost = engine.estimatedCostLabel {
                        Text(cost)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 6)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: engine.messages) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: engine.liveTranscript) { _, _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .onChange(of: engine.estimatedCostLabel) { _, _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 34))
                .foregroundStyle(.tertiary)
            Text("「会話をはじめる」を押して、\nふだんどおりに話しかけてください。")
                .multilineTextAlignment(.center)
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("話し終えて少し間があくと、AI が返事をします。")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.top, 60)
    }

    private var controls: some View {
        @Bindable var settings = engine.settings
        return VStack(spacing: 14) {
            Button {
                engine.interrupt()
            } label: {
                OrbView(phase: engine.phase, level: engine.micLevel)
            }
            .buttonStyle(.plain)
            .disabled(!(engine.phase == .thinking || engine.phase == .speaking))
            .accessibilityHint("話している途中で押すと、AI の話を止めてあなたの番になります")

            Text(statusText)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.color(for: engine.phase))
                .accessibilityIdentifier("phase")

            if let allowance = engine.dailyAllowanceLabel {
                Text(allowance)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("dailyAllowance")
            }

            if let error = engine.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .textSelection(.enabled)
            }

            HStack(spacing: 10) {
                Image(systemName: "tortoise.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Slider(value: $settings.speechSpeed, in: 0.7...3.0, step: 0.05)
                    .accessibilityLabel("話す速さ")
                    .accessibilityIdentifier("speechSpeed")
                Image(systemName: "hare.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("\(settings.speechSpeed, specifier: "%.2f")倍")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 52, alignment: .trailing)
            }
            .frame(maxWidth: 480)
            .onChange(of: settings.speechSpeed) { _, _ in
                engine.applyVoiceSettings()
            }

            HStack(spacing: 12) {
                if engine.isActive && (engine.phase == .thinking || engine.phase == .speaking) {
                    Button {
                        engine.interrupt()
                    } label: {
                        Label("割り込む", systemImage: "hand.raised.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                Button {
                    handleConversationButton()
                } label: {
                    Label(engine.isActive ? "おわる" : "会話をはじめる",
                          systemImage: engine.isActive ? "stop.fill" : "mic.fill")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(engine.isActive ? .secondary : Theme.listening)
                .controlSize(.large)
                .accessibilityIdentifier("toggleConversation")
                .confirmationDialog("記録が残っています", isPresented: $showingStartChoice, titleVisibility: .visible) {
                    Button("この会話を続ける") {
                        Task { await engine.startConversation() }
                    }
                    .accessibilityIdentifier("continueConversation")
                    Button("新しい会話をはじめる") {
                        Task { await engine.startFreshConversation() }
                    }
                    .accessibilityIdentifier("startFreshConversation")
                    Button("キャンセル", role: .cancel) {}
                } message: {
                    Text("続きから話すか、新しく始めるかを選べます。新しい会話にしても、いまの記録は履歴に残ります。")
                }
            }
            .frame(maxWidth: 480)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    /// 通知のタップ。準備ができていなければ、印を残してあとでやり直す。
    private func handleIncomingCall() {
        guard IncomingCallCenter.shared.pending, engine.isReady else { return }
        showingSettings = false
        showingHistory = false
        showingStartChoice = false
        if !engine.settings.allowsGeminiSharing {
            incomingCallWaitsForConsent = true
            showingGeminiConsent = true
            return
        }
        IncomingCallCenter.shared.consume()
        Task { await engine.startIncomingCall() }
    }

    /// 会話中は止める。まだ同意がなければ確認する。記録が残っていれば、続けるか新しく始めるかを選ぶ。
    private func handleConversationButton() {
        if engine.isActive {
            Task { await engine.stopConversation() }
        } else if !engine.settings.allowsGeminiSharing {
            showingGeminiConsent = true
        } else if engine.hasConversationRecord {
            showingStartChoice = true
        } else {
            Task { await engine.startConversation() }
        }
    }

    /// 同意のあと、記録の有無で開始のしかたを分ける。
    private func beginAfterConsent() {
        if engine.hasConversationRecord {
            showingStartChoice = true
        } else {
            Task { await engine.startConversation() }
        }
    }

    private var statusText: String {
        guard engine.isActive else { return "マイクはオフです" }
        switch engine.phase {
        case .listening: return "聞いています…どうぞ話してください"
        case .thinking: return "考えています…"
        case .speaking: return "話しています（丸を押すと止まります）"
        case .idle: return "待機中"
        }
    }
}

struct MessageBubble: View {
    let message: ChatMessage

    var body: some View {
        switch message.role {
        case .notice:
            Label(message.text, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity)
        case .user, .assistant:
            let isUser = message.role == .user
            HStack(alignment: .bottom) {
                if isUser { Spacer(minLength: 48) }
                Text(message.text.isEmpty ? "…" : message.text)
                    .font(.body)
                    .foregroundStyle(isUser ? Color.white : Color.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(isUser ? Theme.userBubble.opacity(message.isLive ? 0.6 : 1) : Theme.panel)
                    )
                    .textSelection(.enabled)
                if !isUser { Spacer(minLength: 48) }
            }
            .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
            .accessibilityLabel((isUser ? "あなた：" : "AI：") + message.text)
        }
    }
}

/// 会話を始める前に、文字を Google の Gemini へ送ることを確認する。
private struct GeminiConsentSheet: View {
    let engine: ConversationEngine
    let onAgree: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("声そのものは、端末の外に出ません。話した言葉は端末の中で文字になります。")
                Text("会話を始めると、その文字、直近の会話、キャラクターの指示、いまの日時を、Google の Gemini に送ります。")
                Link("プライバシーポリシー", destination: AppSettings.privacyPolicyURL)
                Spacer()
                Button("同意してはじめる") {
                    engine.settings.allowsGeminiSharing = true
                    onAgree()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                Button("いまは送らない") { dismiss() }
                    .frame(maxWidth: .infinity)
            }
            .padding(24)
            .navigationTitle("Gemini への送信")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
        .presentationDetents([.medium, .large])
    }
}
