import SwiftUI

/// Polls the limiter twice a second while the window is open.
final class LimiterMeter: ObservableObject {
    @Published var reductionDB: Float = 0
    private var timer: Timer?

    func start(_ engine: AudioEngine) {
        stop()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self, weak engine] _ in
            guard let engine else { return }
            self?.reductionDB = engine.takeLimiterReductionDB()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}

/// Limiter light and preamp choice.
struct HeadroomRow: View {
    @ObservedObject var engine: AudioEngine
    @StateObject private var meter = LimiterMeter()

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(meter.reductionDB < -0.1 ? String(format: "Limiter %.1f dB", meter.reductionDB) : "Limiter idle")
                .font(.caption)
                .foregroundColor(.secondary)

            Spacer()

            Picker("Preamp", selection: $engine.preampDB) {
                Text("Off").tag(Float(0))
                Text("−3 dB").tag(Float(-3))
                Text("−6 dB").tag(Float(-6))
            }
            .pickerStyle(.segmented)
            .font(.caption)
            .frame(width: 210)
        }
        .help("The limiter only turns down peaks that would clip. If it often shows more than 3 dB, lower the volume slider or add preamp.")
        .onAppear { meter.start(engine) }
        .onDisappear { meter.stop() }
    }

    private var color: Color {
        if meter.reductionDB < -3 { return .orange }
        if meter.reductionDB < -0.1 { return .yellow }
        return .gray.opacity(0.5)
    }
}
