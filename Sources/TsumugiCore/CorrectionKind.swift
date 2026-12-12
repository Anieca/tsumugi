import Foundation

public enum CorrectionKind: String, CaseIterable {
    case width
    case shortReading = "short-reading"
    case spellingPreference = "spelling-preference"
    case katakana
    case unknownWord = "unknown-word"
    case homophone

    public var isConversionMiss: Bool { [.katakana, .unknownWord, .homophone].contains(self) }

    public static func classify(reading: String, chosen: String, top: String, candidates: [String]) -> CorrectionKind {
        if Width.toggled(top) == chosen || Width.toggled(chosen) == top || Width.halvedNearAlnum(chosen) == top { return .width }
        if !chosen.contains(where: \.isKana) && !top.contains(where: \.isKana), chosen.count == top.count,
           !chosen.contains(where: { $0.isLetter && !$0.isASCII && !$0.isFullwidthForm }) { return .width }
        if reading.count == 1 { return .shortReading }
        if chosen == reading || top == reading { return .spellingPreference }
        if chosen.allSatisfy({ $0.isKatakanaLetter || $0 == "ー" }) { return .katakana }
        return candidates.contains(chosen) ? .homophone : .unknownWord
    }
}

private extension Character {
    var isKatakanaLetter: Bool { unicodeScalars.first.map { (0x30A1...0x30FA).contains($0.value) } ?? false }
    var isFullwidthForm: Bool { unicodeScalars.first.map { (0xFF01...0xFF5E).contains($0.value) } ?? false }
}
