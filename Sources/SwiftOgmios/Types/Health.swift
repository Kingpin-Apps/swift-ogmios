import Foundation

// MARK: - Health
/// The state of an Ogmios server.
///
/// Read ``connectionStatus`` first. The values that come from the node are `nil` until the
/// server has them, for example while it starts or cannot reach its node.
public struct Health: JSONSerializable {
    public let startTime: String
    /// `nil` while the server knows no block yet.
    public let lastKnownTip: LastKnownTip?
    public let lastTipUpdate: String?
    /// How far the node has synchronized, from 0 to 1.
    public let networkSynchronization: Double?
    public let currentEra: String?
    public let metrics: Metrics
    public let connectionStatus: String
    public let currentEpoch, slotInEpoch: Int?
    public let version: String
    public let network: String?

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        startTime = try container.decode(String.self, forKey: .startTime)
        // Ogmios writes the tip "origin" until it has heard of a block.
        if (try? container.decode(Origin.self, forKey: .lastKnownTip)) != nil {
            lastKnownTip = nil
        } else {
            lastKnownTip = try container.decodeIfPresent(LastKnownTip.self, forKey: .lastKnownTip)
        }
        lastTipUpdate = try container.decodeIfPresent(String.self, forKey: .lastTipUpdate)
        networkSynchronization = try container.decodeIfPresent(Double.self, forKey: .networkSynchronization)
        currentEra = try container.decodeIfPresent(String.self, forKey: .currentEra)
        metrics = try container.decode(Metrics.self, forKey: .metrics)
        connectionStatus = try container.decode(String.self, forKey: .connectionStatus)
        currentEpoch = try container.decodeIfPresent(Int.self, forKey: .currentEpoch)
        slotInEpoch = try container.decodeIfPresent(Int.self, forKey: .slotInEpoch)
        version = try container.decode(String.self, forKey: .version)
        network = try container.decodeIfPresent(String.self, forKey: .network)
    }
}

// MARK: - LastKnownTip
public struct LastKnownTip: JSONSerializable {
    public let slot: Int
    public let id: String
    public let height: Int
}

// MARK: - Metrics
public struct Metrics: JSONSerializable {
    public let activeConnections: Int
    public let runtimeStats: RuntimeStats
    public let sessionDurations: SessionDurations
    public let totalConnections, totalMessages, totalUnrouted: Int
}

// MARK: - RuntimeStats
public struct RuntimeStats: JSONSerializable {
    public let cpuTime, currentHeapSize, gcCPUTime, maxHeapSize: Int

    public enum CodingKeys: String, CodingKey {
        case cpuTime, currentHeapSize
        case gcCPUTime = "gcCpuTime"
        case maxHeapSize
    }
}

// MARK: - SessionDurations
public struct SessionDurations: JSONSerializable {
    public let max, min: Int
    public let mean: Double
}
