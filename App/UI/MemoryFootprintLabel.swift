import Darwin
import SwiftUI

/// アプリがいま使っているメモリ。小さい字で、画面の端に常に出す。
struct MemoryFootprintLabel: View {
    @State private var megabytes = 0

    var body: some View {
        Text("メモリ \(megabytes) MB")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .monospacedDigit()
            .accessibilityLabel("使用メモリ \(megabytes)メガバイト")
            .task {
                while !Task.isCancelled {
                    megabytes = Self.footprintMB()
                    try? await Task.sleep(for: .seconds(1))
                }
            }
    }

    /// プロセスの物理フットプリント。jetsam が数える量に近い。
    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Int((Double(info.phys_footprint) / 1_048_576).rounded())
    }
}

extension View {
    /// 画面の下端に、メモリ使用量を細い一行で添える。
    func memoryFootprint() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            MemoryFootprintLabel()
                .frame(maxWidth: .infinity)
                .padding(.top, 2)
                .padding(.bottom, 1)
        }
    }
}
