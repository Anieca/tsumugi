public struct DeclinedCorrections {
    public static let showLimit = 3
    public static let capacity = 2000

    public private(set) var keys: Set<String>
    private var timesShown: [String: Int] = [:]

    public init(keys: [String] = []) {
        self.keys = Set(keys)
    }

    public mutating func noteShown(_ correction: Correction) {
        let key = correction.key
        timesShown[key, default: 0] += 1
        guard timesShown[key, default: 0] >= Self.showLimit else { return }
        keys.insert(key)
        if keys.count > Self.capacity { keys.removeAll() }
    }
}
