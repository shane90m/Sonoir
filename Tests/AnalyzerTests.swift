import Foundation
@main struct AnalyzerTests {
    static func main() {
        let a = SpectrumAnalyzer()
        for rate in [44100,48000,96000,192000] {
            a.setSampleRate(Double(rate))
            a.reset()
            for _ in 0..<Int(ceil(75.0 * Double(rate)/8192)) {
                SMFixture(a.render,8192)
                _ = a.snapshot()
            }
            let measured = a.snapshot()
            precondition((450...451).contains(measured.frames))
            precondition(measured.levels.allSatisfy { $0.isFinite && $0 > -199 })
        }
        print("PASS: stereo FFT retains opposite-phase energy, 75 s completion at four rates")
    }
}
