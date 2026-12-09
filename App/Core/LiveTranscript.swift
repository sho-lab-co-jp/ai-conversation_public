import Foundation

/// 認識中の全文。確定した分と、まだ変わる途中結果を分ける。
///
/// SpeechTranscriber は確定した断片を足し、途中結果だけを置き換える。
/// 従来の SFSpeechRecognizer は、毎回その時点の全文を返す。
struct LiveTranscript: Equatable {
    private(set) var finalized = ""
    private(set) var volatile = ""

    var text: String { finalized + volatile }

    mutating func reset() {
        finalized = ""
        volatile = ""
    }

    /// SpeechTranscriber の 1 件。`piece` は全文ではなく、この通知の断片。
    mutating func applySegment(_ piece: String, isFinal: Bool) {
        if isFinal {
            finalized += piece
            volatile = ""
        } else {
            volatile = piece
        }
    }

    /// SFSpeechRecognizer の 1 件。`full` はその時点の発話全文。
    /// 確定が空のときは、直前の途中結果を残す。
    mutating func applyFullHypothesis(_ full: String, isFinal: Bool) {
        if isFinal {
            finalized = full.isEmpty ? text : full
            volatile = ""
        } else {
            finalized = ""
            volatile = full
        }
    }
}
