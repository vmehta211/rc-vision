import Foundation

/// Bounded completed results can be restored after an app update, never a running clock.
public struct LapResults: Codable {
    public let completedLaps: Int
    public let recentLaps: [LapRecord]
    public let bestLapSeconds: Double?
    public let totalBoundaryIncidents: Int?
    public let recentBoundaryIncidents: [BoundaryIncident]?
    public var isValid: Bool {
        if totalBoundaryIncidents != nil || recentBoundaryIncidents != nil {
            guard let total = totalBoundaryIncidents, let incidents = recentBoundaryIncidents,
                  (0...1_000_000).contains(total), incidents.count <= min(50,total),
                  total == 0 ? incidents.isEmpty : !incidents.isEmpty else { return false }
            for (index,incident) in incidents.enumerated() {
                guard incident.number == total-incidents.count+index+1, incident.timestamp.isFinite, incident.timestamp >= 0,
                      incident.point.isValid, incident.phase.count <= 32, incident.reason.count <= 64,
                      incident.lapNumber == nil || (1...1_000_000).contains(incident.lapNumber!),
                      index == 0 || incident.timestamp > incidents[index-1].timestamp else { return false }
            }
        }
        guard (0...1_000_000).contains(completedLaps), recentLaps.count <= min(20,completedLaps) else { return false }
        if completedLaps == 0 { return recentLaps.isEmpty && bestLapSeconds == nil }
        guard !recentLaps.isEmpty, let bestLapSeconds, bestLapSeconds.isFinite, bestLapSeconds > 0 else { return false }
        for (index,lap) in recentLaps.enumerated() {
            guard lap.number == completedLaps-recentLaps.count+index+1,
                  lap.seconds.isFinite, lap.seconds > 0, lap.seconds <= 86_400,
                  lap.boundaryCrossings == nil || (0...1_000_000).contains(lap.boundaryCrossings!),
                  lap.crossingTimestamp.isFinite, lap.crossingTimestamp >= 0,
                  bestLapSeconds <= lap.seconds,
                  index == 0 || lap.crossingTimestamp > recentLaps[index-1].crossingTimestamp else { return false }
        }
        return true
    }
}
