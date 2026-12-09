import SwiftUI

@main
struct AIConversationApp: App {
    @State private var engine: ConversationEngine

    init() {
        _engine = State(initialValue: ConversationEngine(settings: AppSettings()))
    }

    var body: some Scene {
        WindowGroup {
            RootView(engine: engine)
        }
        #if os(macOS)
        .defaultSize(width: 520, height: 800)
        #endif
    }
}

/// 起動時の引数（自動テスト用）
enum LaunchOptions {
    static let arguments = ProcessInfo.processInfo.arguments
    /// 人の操作なしで「耳 → 頭 → 口」を通しで試す
    static var selfTest: Bool { arguments.contains("--self-test") }
    /// Mac：自己テストが終わったらアプリを閉じる
    static var exitAfterTest: Bool { arguments.contains("--exit-after-test") }
    /// 準備が済んだらすぐ会話を始める
    static var autoStart: Bool { arguments.contains("--auto-start") }
    /// モデルが無ければ確認なしでダウンロードする
    static var autoPrepare: Bool { arguments.contains("--prepare") || selfTest || autoStart }
}

struct RootView: View {
    let engine: ConversationEngine

    var body: some View {
        Group {
            if engine.isReady {
                ConversationView(engine: engine)
            } else {
                SetupView(engine: engine)
            }
        }
        .task { await launch() }
    }

    private func launch() async {
        if engine.hasModels || LaunchOptions.autoPrepare {
            await engine.prepare()
        }
        if LaunchOptions.selfTest {
            let report = await SelfTest.run(engine: engine)
            print("SELF-TEST \(report.status)")
            #if os(macOS)
            if LaunchOptions.exitAfterTest { exit(report.status == "passed" ? 0 : 1) }
            #endif
        } else if LaunchOptions.autoStart, engine.isReady {
            await engine.startConversation()
        }
    }
}
