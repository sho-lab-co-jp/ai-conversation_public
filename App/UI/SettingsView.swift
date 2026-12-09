import SwiftUI

struct SettingsView: View {
    let engine: ConversationEngine
    @Environment(\.dismiss) private var dismiss
    @State private var variant: CommonModelVariant = .float32
    /// 完了を押す前に、入力中のキーを捨てないための控え。
    @State private var apiKeyDraft = ""
    @State private var apiKeyDraftReady = false
    #if os(iOS)
    @State private var callReminders: [CallReminder] = []
    @State private var reminderDraft = Date()
    @State private var reminderMessage: String?
    @State private var editingReminderID: UUID?
    @State private var editDraft = Date()
    #endif

    private static let styleNames = ["Neutral": "ふつう", "Happy": "うれしい", "Sad": "かなしい", "Angry": "おこっている",
                                     "Fear": "こわがっている", "Disgust": "いやがっている", "Surprise": "おどろいている"]

    var body: some View {
        @Bindable var settings = engine.settings
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading) {
                        Text("話し終わりを待つ時間：\(settings.silenceTimeout, specifier: "%.1f")秒")
                        Slider(value: $settings.silenceTimeout, in: 0.5...2.5, step: 0.1)
                    }
                    Toggle("AI の話に割り込めるようにする", isOn: $settings.bargeIn)
                    if engine.canUseReceiver {
                        Toggle("受話器から聞く", isOn: Binding(
                            get: { settings.playThroughReceiver },
                            set: { engine.setPlayThroughReceiver($0) }
                        ))
                    }
                } header: {
                    Text("会話")
                } footer: {
                    Text(engine.canUseReceiver
                         ? "待つ時間を短くすると返事が早くなりますが、考えながら話すと途中で区切られやすくなります。割り込みをオンにすると、エコーキャンセルを使い、AI が話している間もマイクで聞き続けます（次に会話を始めたときから有効）。受話器をオンにすると、電話のように耳元のスピーカーから聞こえます。イヤホンを付けているときはイヤホンのままです。"
                         : "待つ時間を短くすると返事が早くなりますが、考えながら話すと途中で区切られやすくなります。割り込みをオンにすると、エコーキャンセルを使い、AI が話している間もマイクで聞き続けます（次に会話を始めたときから有効）。")
                }

                #if os(iOS)
                Section {
                    if callReminders.isEmpty {
                        Text("まだありません").foregroundStyle(.secondary)
                    }
                    ForEach(callReminders) { reminder in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(reminder.label).monospacedDigit()
                                Spacer()
                                Button(editingReminderID == reminder.id ? "閉じる" : "編集") {
                                    toggleEditor(for: reminder)
                                }
                                .buttonStyle(.borderless)
                                Button("削除", role: .destructive) {
                                    deleteReminder(reminder)
                                }
                                .buttonStyle(.borderless)
                            }
                            if editingReminderID == reminder.id {
                                DatePicker("新しい時刻", selection: $editDraft, displayedComponents: .hourAndMinute)
                                Button("この時刻に変更") { Task { await commitEdit() } }
                            }
                        }
                    }
                    .onDelete(perform: deleteReminders)
                    DatePicker("追加する時刻", selection: $reminderDraft, displayedComponents: .hourAndMinute)
                    Button("この時刻を追加") { Task { await addReminder() } }
                    if let reminderMessage {
                        Text(reminderMessage)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("声をかける時刻")
                } footer: {
                    Text(engine.canUseReceiver
                         ? "毎日、指定した時刻に通知します。通知をタップすると、新しい会話が受話器から始まり、AI から先に話しかけます。"
                         : "毎日、指定した時刻に通知します。通知をタップすると、新しい会話が始まり、AI から先に話しかけます。")
                }
                #endif

                Section("声") {
                    if engine.voice.styles.isEmpty {
                        Text("準備が終わると選べます").foregroundStyle(.secondary)
                    } else {
                        Picker("話し方", selection: $settings.voiceStyle) {
                            ForEach(engine.voice.styles, id: \.self) { style in
                                Text(Self.styleNames[style] ?? style).tag(style)
                            }
                        }
                    }
                    VStack(alignment: .leading) {
                        Text("話す速さ：\(settings.speechSpeed, specifier: "%.2f")倍")
                        Slider(value: $settings.speechSpeed, in: 0.7...3.0, step: 0.05)
                    }
                }

                Section {
                    TextEditor(text: $settings.systemPrompt)
                        .frame(minHeight: 160)
                        .font(.callout)
                    Button("最初の内容に戻す") {
                        settings.systemPrompt = AppSettings.defaultSystemPrompt
                    }
                } header: {
                    Text("AI のキャラクター（Gemini への指示）")
                } footer: {
                    Text("口調や役割を自由に書き換えられます。読み上げるため、短く話すよう指示しておくのがおすすめです。")
                }

                Section {
                    SecureField("自分の APIキー（空でも使えます）", text: $apiKeyDraft)
                        .textContentType(.password)
                        .autocorrectionDisabled()
                    TextField("モデル名", text: $settings.modelName, prompt: Text(GeminiClient.defaultModel))
                        .autocorrectionDisabled()
                    LabeledContent("使用中のモデル", value: settings.effectiveModel)
                    LabeledContent("APIキー", value: engine.hasAPIKey ? "設定済み" : "未設定")
                } header: {
                    Text("Gemini")
                } footer: {
                    Text("入力したキーは、この端末のキーチェーンに保存されます。自分のキーを入れると、1日15分の上限が外れ、料金はそのキーのアカウントにかかります。空のままなら、1日15分まで話せます。")
                }

                Section {
                    Picker("共通モデルの版", selection: $variant) {
                        ForEach(CommonModelVariant.allCases) { Text($0.label).tag($0) }
                    }
                    if variant != settings.commonVariant {
                        Button("この版に切り替える（読み込み直し）") {
                            Task {
                                await engine.invalidatePreparation()
                                settings.commonVariant = variant
                                dismiss()
                            }
                        }
                    }
                } header: {
                    Text("声のモデル")
                } footer: {
                    Text("FP32 は準備が速く、INT8 は容量が小さめです。切り替えると、未取得の版はダウンロードします。")
                }

                Section {
                    Link("プライバシーポリシー", destination: AppSettings.privacyPolicyURL)
                    Toggle("文字を Gemini に送ることに同意する", isOn: $settings.allowsGeminiSharing)
                } header: {
                    Text("プライバシー")
                } footer: {
                    Text("同意すると、文字になった発言、直近の会話、キャラクターの指示、いまの日時を Google の Gemini に送ります。声そのものは端末の外に出ません。オフにすると、次に会話を始めるときに、もう一度確認します。")
                }

                Section("ライセンス") {
                    Text("音声合成：SBV2 Core ML（AGPL-3.0）\n声：JVNV F1 JP-Extra／共通 BERT（CC BY-SA 4.0）\n読み・辞書：Open JTalk・MeCab・辞書（修正 BSD）ほか")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    NavigationLink("オープンソースライセンスの詳細") {
                        LicensesView()
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("設定")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完了") {
                        commitAPIKey()
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            variant = settings.commonVariant
            apiKeyDraft = settings.apiKeyOverride
            apiKeyDraftReady = true
            #if os(iOS)
            callReminders = CallReminderStore.load()
            #endif
        }
        .onDisappear {
            guard apiKeyDraftReady else { return }
            commitAPIKey()
        }
        .memoryFootprint()
        .onChange(of: settings.voiceStyle) { _, _ in engine.applyVoiceSettings() }
        .onChange(of: settings.speechSpeed) { _, _ in engine.applyVoiceSettings() }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 620)
        #endif
    }

    /// シートを閉じるときに、入力中のキーが確定していないことがある。
    private func commitAPIKey() {
        let key = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if engine.settings.apiKeyOverride != key {
            engine.settings.apiKeyOverride = key
        }
        engine.refreshDailyAllowance()
    }

    #if os(iOS)
    private func addReminder() async {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: reminderDraft)
        guard let hour = parts.hour, let minute = parts.minute else { return }
        guard await CallNotifier.ensureAuthorization() else {
            reminderMessage = "通知が許可されていません。設定アプリで、このアプリの通知を許可してください。"
            return
        }
        guard let updated = CallReminder.adding(CallReminder(hour: hour, minute: minute), to: callReminders) else {
            reminderMessage = "その時刻はすでに入っています。"
            return
        }
        callReminders = updated
        CallReminderStore.save(callReminders)
        reminderMessage = nil
        await CallNotifier.sync(callReminders)
    }

    private func toggleEditor(for reminder: CallReminder) {
        if editingReminderID == reminder.id {
            editingReminderID = nil
            return
        }
        editDraft = Self.date(hour: reminder.hour, minute: reminder.minute)
        editingReminderID = reminder.id
        reminderMessage = nil
    }

    private func commitEdit() async {
        guard let editingReminderID else { return }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: editDraft)
        guard let hour = parts.hour, let minute = parts.minute else { return }
        guard let updated = CallReminder.replacing(editingReminderID, hour: hour, minute: minute, in: callReminders) else {
            reminderMessage = "その時刻はすでに入っています。"
            return
        }
        callReminders = updated
        CallReminderStore.save(callReminders)
        reminderMessage = nil
        self.editingReminderID = nil
        await CallNotifier.sync(callReminders)
    }

    private func deleteReminder(_ reminder: CallReminder) {
        if editingReminderID == reminder.id { editingReminderID = nil }
        callReminders.removeAll { $0.id == reminder.id }
        CallReminderStore.save(callReminders)
        reminderMessage = nil
        Task { await CallNotifier.sync(callReminders) }
    }

    private func deleteReminders(at offsets: IndexSet) {
        let ids = Set(offsets.map { callReminders[$0].id })
        if let editingReminderID, ids.contains(editingReminderID) { self.editingReminderID = nil }
        callReminders.remove(atOffsets: offsets)
        CallReminderStore.save(callReminders)
        reminderMessage = nil
        Task { await CallNotifier.sync(callReminders) }
    }

    private static func date(hour: Int, minute: Int) -> Date {
        var parts = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        parts.hour = hour
        parts.minute = minute
        return Calendar.current.date(from: parts) ?? Date()
    }
    #endif
}
