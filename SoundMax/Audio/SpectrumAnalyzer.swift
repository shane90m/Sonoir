import Foundation
import Accelerate

/// Measures the average energy of the incoming (pre-EQ) audio in the same 10 octave bands as the EQ.
///
/// The audio thread only copies samples into a ring buffer (`push`). All FFT work happens on a
/// background queue, so playback is never affected.
final class SpectrumAnalyzer {
    static let bandCenters: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    // FFT: 8192 points ≈ 5.9 Hz resolution at 48 kHz, enough to resolve the 32 Hz band.
    private let log2n: vDSP_Length = 13
    private let fftSize = 8192
    private let fftSetup: FFTSetup
    private var window: [Float]

    // Ring buffer written by the audio thread (single writer) and read by `queue` (single reader).
    private let capacity = 1 << 16          // ~1.4 s at 48 kHz
    private let mask: Int
    private let ring: UnsafeMutablePointer<Float>
    private let writeCount: UnsafeMutablePointer<Int>
    private let activeFlag: UnsafeMutablePointer<Bool>

    // Everything below is only touched on `queue`.
    private let queue = DispatchQueue(label: "SoundMax.SpectrumAnalyzer", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var readCount = 0
    private var pending: [Float] = []
    private var bandPower = [Double](repeating: 0, count: 10)
    private var frames = 0
    private var sampleRate: Double = 48_000
    private var bandBins: [Range<Int>] = []

    init() {
        mask = capacity - 1
        ring = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
        ring.initialize(repeating: 0, count: capacity)
        writeCount = UnsafeMutablePointer<Int>.allocate(capacity: 1)
        writeCount.initialize(to: 0)
        activeFlag = UnsafeMutablePointer<Bool>.allocate(capacity: 1)
        activeFlag.initialize(to: false)
        fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        computeBandBins()

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.2, repeating: 0.1)
        timer.setEventHandler { [weak self] in self?.drain() }
        timer.resume()
        self.timer = timer
    }

    deinit {
        timer?.cancel()
        vDSP_destroy_fftsetup(fftSetup)
        ring.deallocate()
        writeCount.deallocate()
        activeFlag.deallocate()
    }

    // MARK: - Control (any thread)

    /// When false, the audio thread skips copying entirely.
    var isActive: Bool {
        get { activeFlag.pointee }
        set { activeFlag.pointee = newValue }
    }

    func setSampleRate(_ rate: Double) {
        queue.async {
            guard rate > 0, rate != self.sampleRate else { return }
            self.sampleRate = rate
            self.computeBandBins()
            self.resetLocked()
        }
    }

    /// Start a fresh measurement (e.g. new track).
    func reset() {
        queue.sync { resetLocked() }
    }

    /// Average level per band in dB (relative units), plus how many non-silent FFT frames went in.
    func snapshot() -> (levels: [Float], frames: Int) {
        queue.sync {
            let levels = bandPower.map { power -> Float in
                let avg = frames > 0 ? power / Double(frames) : 0
                return Float(10 * log10(avg + 1e-20))
            }
            return (levels, frames)
        }
    }

    // MARK: - Audio thread

    /// Called from the render callback with the left/right channel before EQ. Copies only.
    func push(left: UnsafePointer<Float>, right: UnsafePointer<Float>?, count: Int) {
        guard activeFlag.pointee else { return }
        var w = writeCount.pointee
        if let right {
            for i in 0..<count {
                ring[w & mask] = 0.5 * (left[i] + right[i])
                w &+= 1
            }
        } else {
            for i in 0..<count {
                ring[w & mask] = left[i]
                w &+= 1
            }
        }
        writeCount.pointee = w
    }

    // MARK: - Background analysis (on `queue`)

    private func resetLocked() {
        readCount = writeCount.pointee
        pending.removeAll(keepingCapacity: true)
        bandPower = [Double](repeating: 0, count: 10)
        frames = 0
    }

    private func computeBandBins() {
        let binWidth = sampleRate / Double(fftSize)
        let half = fftSize / 2
        bandBins = Self.bandCenters.map { center in
            let low = max(1, Int((center / 2.0.squareRoot()) / binWidth))
            let high = min(half - 1, Int((center * 2.0.squareRoot()) / binWidth))
            return low..<max(low + 1, high + 1)
        }
    }

    private func drain() {
        let w = writeCount.pointee
        var available = w - readCount
        if available <= 0 { return }
        if available > capacity {           // fell behind: skip to the newest audio
            readCount = w - capacity
            available = capacity
        }
        pending.reserveCapacity(pending.count + available)
        for i in 0..<available {
            pending.append(ring[(readCount + i) & mask])
        }
        readCount = w

        while pending.count >= fftSize {
            analyzeFrame(Array(pending[0..<fftSize]))
            pending.removeFirst(fftSize)
        }
    }

    private func analyzeFrame(_ samples: [Float]) {
        // Skip silence (below about -50 dBFS RMS) so gaps don't skew the average.
        var meanSquare: Float = 0
        vDSP_measqv(samples, 1, &meanSquare, vDSP_Length(fftSize))
        if meanSquare < 1e-5 { return }

        var windowed = [Float](repeating: 0, count: fftSize)
        vDSP_vmul(samples, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))

        let half = fftSize / 2
        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        var magnitudes = [Float](repeating: 0, count: half)

        real.withUnsafeMutableBufferPointer { realPtr in
            imag.withUnsafeMutableBufferPointer { imagPtr in
                var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
                windowed.withUnsafeBufferPointer { inPtr in
                    inPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { complexPtr in
                        vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                magnitudes.withUnsafeMutableBufferPointer { magPtr in
                    vDSP_zvmags(&split, 1, magPtr.baseAddress!, 1, vDSP_Length(half))
                }
            }
        }

        for (band, bins) in bandBins.enumerated() {
            var sum: Double = 0
            for k in bins { sum += Double(magnitudes[k]) }
            bandPower[band] += sum
        }
        frames += 1
    }
}

