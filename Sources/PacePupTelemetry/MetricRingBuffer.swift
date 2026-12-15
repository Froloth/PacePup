import Foundation

/// Fixed-capacity history of metric samples, oldest first.
///
/// Like RunCat Neo's `RingBuffer`, the buffer is pre-filled so graph views always
/// receive exactly `capacity` points and never have to special-case a warm-up period.
public struct MetricRingBuffer: Codable, Sendable, Equatable {
    public let capacity: Int
    public private(set) var values: [Double]

    public init(capacity: Int = 60, initialValue: Double = 0) {
        let safeCapacity = max(1, capacity)
        self.capacity = safeCapacity
        self.values = Array(repeating: MetricRingBuffer.normalized(initialValue), count: safeCapacity)
    }

    /// Appends a sample and drops the oldest one so `values.count == capacity` always holds.
    /// Non-finite samples are stored as zero so downstream graph math stays finite.
    public mutating func append(_ value: Double) {
        values.append(MetricRingBuffer.normalized(value))
        if values.count > capacity {
            values.removeFirst(values.count - capacity)
        }
    }

    /// Appends several samples in order.
    public mutating func append(contentsOf newValues: some Sequence<Double>) {
        for value in newValues {
            append(value)
        }
    }

    /// Most recent sample.
    public var latest: Double { values.last ?? 0 }

    /// Largest sample currently held.
    public var maximum: Double { values.max() ?? 0 }

    /// Arithmetic mean of the held samples.
    public var average: Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }

    // MARK: Codable

    private enum CodingKeys: String, CodingKey {
        case capacity
        case values
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedCapacity = max(1, try container.decode(Int.self, forKey: .capacity))
        let decodedValues = try container.decodeIfPresent([Double].self, forKey: .values) ?? []
        self.capacity = decodedCapacity
        // Normalise foreign payloads: keep the newest `capacity` samples and left-pad with zeros.
        let tail = decodedValues.suffix(decodedCapacity).map(MetricRingBuffer.normalized)
        self.values = Array(repeating: 0, count: decodedCapacity - tail.count) + tail
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(capacity, forKey: .capacity)
        try container.encode(values, forKey: .values)
    }

    private static func normalized(_ value: Double) -> Double {
        value.isFinite ? value : 0
    }
}
