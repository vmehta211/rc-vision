import SwiftUI
import RCVisionCore

struct RaceDashboard: View {
    let race: RaceTrackingConsumer
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let state = race.viewState(), lap = state.snapshot.lap
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading) { Text("LAPS").font(.caption).foregroundStyle(.secondary); Text("\(lap.completedLaps)").font(.largeTitle.monospacedDigit()) }
                    Spacer()
                    VStack(alignment: .trailing) { Text(lap.message).font(.caption).foregroundStyle(.secondary); Text(String(format: "%.2f s", state.elapsedSeconds)).font(.largeTitle.monospacedDigit()) }
                }
                HStack {
                    Text("Last: " + (lap.lastLapSeconds.map { String(format: "%.2f s", $0) } ?? "—"))
                    Spacer()
                    Text("Best: " + (lap.bestLapSeconds.map { String(format: "%.2f s", $0) } ?? "—"))
                }.font(.subheadline.monospacedDigit())
                Text("Tracking: \(state.snapshot.car?.state == "waitingForLine" ? "Set start/finish line" : state.snapshot.car?.state ?? "off")\(state.snapshot.car?.state == "tracking" && !state.fresh ? " · waiting for frames" : "")").font(.caption).foregroundStyle(.secondary)
                Toggle("Speak race and detection cues", isOn: Binding(get: { lap.voiceEnabled }, set: { race.command(TrackingCommand(action: "voice", enabled: $0)) }))
            }
        }
    }
}
