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
                    VStack(alignment: .trailing) { Text(state.snapshot.session.message).font(.caption).foregroundStyle(.secondary); Text(String(format: "%.2f s", state.elapsedSeconds)).font(.largeTitle.monospacedDigit()) }
                }
                HStack {
                    Text("Last: " + (lap.lastLapSeconds.map { String(format: "%.2f s", $0) } ?? "—"))
                    Spacer()
                    Text("Best: " + (lap.bestLapSeconds.map { String(format: "%.2f s", $0) } ?? "—"))
                }.font(.subheadline.monospacedDigit())
                Text("Tracking: \(state.snapshot.car?.state == "waitingForLine" ? "Set start/finish line" : state.snapshot.car?.state ?? "off")\(state.snapshot.car?.state == "tracking" && !state.fresh ? " · waiting for frames" : "")").font(.caption).foregroundStyle(.secondary)
                let boundary = state.snapshot.boundary
                Text("Bounds: \(boundary.outer == nil ? "Set track outline" : !state.fresh || boundary.isOutside == nil ? "Waiting for car" : boundary.isOutside == true ? "OUT OF BOUNDS" : "On track") · \(state.snapshot.session.active ? lap.currentLapBoundaryCrossings.map(String.init) ?? "—" : "—") lap / \(boundary.totalIncidents) session exits").font(.caption).foregroundStyle(state.fresh && boundary.isOutside == true ? .red : .secondary)
                Toggle("Out of bounds buzzer",isOn:Binding(get:{ boundary.buzzerEnabled },set:{ race.command(TrackingCommand(action:"buzzer",enabled:$0)) }))
                Toggle("Speak race and detection cues", isOn: Binding(get: { lap.voiceEnabled }, set: { race.command(TrackingCommand(action: "voice", enabled: $0)) }))
            }
        }
    }
}

struct TapeCalibrationControls: View {
    let race: RaceTrackingConsumer
    let cameraRunning: Bool
    let editOuter: () -> Void
    let editInfield: () -> Void
    let editLine: () -> Void
    var body: some View {
        TimelineView(.periodic(from:.now,by:0.2)) { _ in
            let tape = race.viewState().snapshot.tape
            VStack(alignment:.leading,spacing:8) {
                Button("Detect track") { race.command(TrackingCommand(action:"detectTrack")) }.buttonStyle(.bordered).disabled(!cameraRunning || tape.status == "scanning" || race.viewState().snapshot.session.active)
                Text(tape.message).font(.caption).foregroundStyle(tape.status == "failed" ? .orange : .secondary)
                if tape.proposal != nil {
                    HStack {
                        Button("Use detected track") { race.command(TrackingCommand(action:"applyTape")) }.buttonStyle(.borderedProminent)
                        Button("Discard detection") { race.command(TrackingCommand(action:"cancelTape")) }
                    }
                    HStack {
                        Button("Edit detected outline",action:editOuter)
                        Button("Edit detected infield",action:editInfield)
                        Button("Edit detected start/finish",action:editLine)
                    }.font(.caption)
                }
                Text("One-time setup from visible borders and cone markers. The strip connecting the outer and inner borders is the start/finish. Review cyan boundaries and the pink gate before applying. Applying a gate resets laps to practice. Ambiguous strips can be selected manually.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
