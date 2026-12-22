import Foundation

public protocol NeuralAssist: AnyObject {
    func convert(reading: String, leftContext: String, isCancelled: () -> Bool) -> String?
    func predict(readingPrefix: String, leftContext: String, habit: HabitHint?, isCancelled: () -> Bool) -> NeuralPrediction?
}

public typealias HabitHint = (_ hiraganaReadingSoFar: String) -> Habit?

public struct Habit: Equatable {
    public var nextKanaShares: [Character: Float]
    public var weightAgainstLLM: Float

    public init(nextKanaShares: [Character: Float], weightAgainstLLM: Float) {
        self.nextKanaShares = nextKanaShares
        self.weightAgainstLLM = weightAgainstLLM
    }
}

public struct NeuralPrediction: Equatable {
    public let reading: String
    public var confidence: Float

    public init(readingPrefix: String, continuation: String, confidence: Float) {
        self.reading = readingPrefix + continuation
        self.confidence = confidence
    }
}
