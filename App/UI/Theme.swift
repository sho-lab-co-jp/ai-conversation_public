import SwiftUI

enum Theme {
    static let listening = Color(red: 0.08, green: 0.62, blue: 0.56)
    static let thinking = Color(red: 0.93, green: 0.58, blue: 0.13)
    static let speaking = Color(red: 0.38, green: 0.36, blue: 0.90)
    static let idle = Color(red: 0.45, green: 0.50, blue: 0.56)
    static let userBubble = Color(red: 0.08, green: 0.62, blue: 0.56)

    static func color(for phase: ConversationPhase) -> Color {
        switch phase {
        case .idle: return idle
        case .listening: return listening
        case .thinking: return thinking
        case .speaking: return speaking
        }
    }

    static var panel: Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
    }

    static var background: Color {
        #if os(iOS)
        Color(uiColor: .systemBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }
}
