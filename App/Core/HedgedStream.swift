import Foundation

/// ヘッジ要求：同じ処理を時間差で何本か走らせ、最初に要素を出した 1 本だけを使う。
enum HedgedStream {
    /// `delays[i]` 秒後に `make(i)` を始める（それより前の流れがすべて失敗したら、待たずに始める）。
    /// 最初に要素を出した流れが勝ち。勝者が決まると `onWinner(i)` の要素を先に流し、以後は勝者の要素だけを流す。
    /// 勝者が終わると、残りの流れは取り消す。すべて失敗したら最後のエラーで終わる。
    static func race<Element: Sendable>(
        delays: [TimeInterval],
        make: @escaping @Sendable (Int) -> AsyncThrowingStream<Element, Error>,
        onWinner: @escaping @Sendable (Int) -> Element? = { _ in nil },
        emptyError: Error
    ) -> AsyncThrowingStream<Element, Error> {
        AsyncThrowingStream { continuation in
            let race = HedgedRace(continuation: continuation, attempts: delays.count, onWinner: onWinner)
            let task = Task {
                await withTaskGroup(of: Void.self) { group in
                    for (index, delay) in delays.enumerated() {
                        group.addTask {
                            let start = ContinuousClock.now
                            while ContinuousClock.now - start < .seconds(delay), race.failures < index {
                                if Task.isCancelled || race.isDecided { return }
                                try? await Task.sleep(for: .milliseconds(20))
                            }
                            if Task.isCancelled || race.isDecided { return }
                            do {
                                var claimed = false
                                for try await element in make(index) {
                                    if !claimed {
                                        guard race.claim(index) else { return }
                                        claimed = true
                                    }
                                    race.yield(index, element)
                                }
                                if claimed {
                                    race.complete(index)
                                } else {
                                    race.fail(index, emptyError)
                                }
                            } catch {
                                race.fail(index, error)
                            }
                        }
                    }
                    for await _ in group where race.isFinished {
                        group.cancelAll()
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// 勝ち負けの判定。最初に要素を受け取った流れだけが出力できる。
final class HedgedRace<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private let continuation: AsyncThrowingStream<Element, Error>.Continuation
    private let attempts: Int
    private let onWinner: (Int) -> Element?
    private var winner: Int?
    private var failed = 0
    private var finished = false

    init(continuation: AsyncThrowingStream<Element, Error>.Continuation, attempts: Int,
         onWinner: @escaping (Int) -> Element?) {
        self.continuation = continuation
        self.attempts = attempts
        self.onWinner = onWinner
    }

    var isDecided: Bool { lock.withLock { winner != nil || finished } }
    var isFinished: Bool { lock.withLock { finished } }
    var failures: Int { lock.withLock { failed } }

    /// `index` 本目が最初の要素を受け取った。勝ちなら true。
    func claim(_ index: Int) -> Bool {
        lock.withLock {
            guard !finished else { return false }
            if winner == nil {
                winner = index
                if let first = onWinner(index) { continuation.yield(first) }
            }
            return winner == index
        }
    }

    func yield(_ index: Int, _ element: Element) {
        lock.withLock {
            guard winner == index, !finished else { return }
            continuation.yield(element)
        }
    }

    func complete(_ index: Int) {
        lock.withLock {
            guard winner == index, !finished else { return }
            finished = true
            continuation.finish()
        }
    }

    func fail(_ index: Int, _ error: Error) {
        lock.withLock {
            guard !finished else { return }
            if winner == index {
                finished = true
                continuation.finish(throwing: error)
                return
            }
            guard winner == nil else { return }
            failed += 1
            if failed >= attempts {
                finished = true
                continuation.finish(throwing: error)
            }
        }
    }
}
