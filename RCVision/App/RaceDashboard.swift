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
                let boundary = state.snapshot.boundary
                Text("Bounds: \(boundary.outer == nil ? "Set track outline" : !state.fresh || boundary.isOutside == nil ? "Waiting for car" : boundary.isOutside == true ? "OUT OF BOUNDS" : "On track") · \(boundary.totalIncidents) incidents · no penalties").font(.caption).foregroundStyle(state.fresh && boundary.isOutside == true ? .red : .secondary)
                Toggle("Out of bounds buzzer",isOn:Binding(get:{ boundary.buzzerEnabled },set:{ race.command(TrackingCommand(action:"buzzer",enabled:$0)) }))
                Toggle("Speak race and detection cues", isOn: Binding(get: { lap.voiceEnabled }, set: { race.command(TrackingCommand(action: "voice", enabled: $0)) }))
            }
        }
    }
}

struct TapeCalibrationControls: View {
    let race: RaceTrackingConsumer
    let editOuter: () -> Void
    let editInfield: () -> Void
    var body: some View {
        TimelineView(.periodic(from:.now,by:0.2)) { _ in
            let tape = race.viewState().snapshot.tape
            VStack(alignment:.leading,spacing:8) {
                Button("Detect blue tape") { race.command(TrackingCommand(action:"detectTape")) }.buttonStyle(.bordered).disabled(tape.status == "scanning")
                Text(tape.message).font(.caption).foregroundStyle(tape.status == "failed" ? .orange : .secondary)
                if tape.proposal != nil {
                    HStack {
                        Button("Use detected track") { race.command(TrackingCommand(action:"applyTape")) }.buttonStyle(.borderedProminent)
                        Button("Discard detection") { race.command(TrackingCommand(action:"cancelTape")) }
                    }
                    HStack {
                        Button("Edit detected outline",action:editOuter)
                        Button("Edit detected infield",action:editInfield)
                    }.font(.caption)
                }
                Text("One-time setup from blue tape. Show the entire course, keep the camera fixed, then review the cyan preview before applying. The start/finish line is set separately.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
