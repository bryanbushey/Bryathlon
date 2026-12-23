// A 40-second demo ride through BikeSynth, written as a WAV file:
// 0-10 s alone, pedalling up to speed; 10-16 s coasting; 16-30 s in the bunch; 30-38 s one rider passes on the left.
import AVFoundation

let rate = 48_000.0, seconds = 40.0, block = 800
let synth = BikeSynth(sampleRate: rate, bikes: 22)
let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
let url = URL(fileURLWithPath: CommandLine.arguments[1])
var file: AVAudioFile? = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
                                                       AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16])
let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block))!
buffer.frameLength = AVAudioFrameCount(block)
var levels: [Int: (sum: Double, peak: Double, l: Double, r: Double)] = [:]
let began = Date()
for b in 0..<Int(seconds * rate) / block {
    let t = Double(b * block) / rate
    let speed = min(t * 1.6, 10.5), coasting = t >= 10 && t < 16
    var bikes = [BikeSynth.Bike(cadence: coasting ? 0 : min(60 + t * 6, 90), speed: speed, gain: 1)]
    if t >= 16, t < 30 {
        for i in 0..<19 {                                   // rows of four around you, arriving and leaving
            let along = Double(i / 4 - 2) * 2.5 + max(0, 19 - t) * 9 + max(0, t - 27) * 9
            let left = (Double(i % 4) - 1.5) * 0.92
            if abs(along) < 0.1, abs(left + 0.46) < 0.1 { continue }     // your own place
            bikes.append(BikeSynth.heard(cadence: 80 + Double(i % 7) * 2.5, speed: speed, ahead: along, left: left + 0.46))
        }
    }
    if t >= 30 { bikes.append(BikeSynth.heard(cadence: 104, speed: 14, ahead: (t - 33.5) * 3.5, left: 1)) }
    synth.set(bikes, volume: t > seconds - 1 ? 0 : 0.6)
    let l = buffer.floatChannelData![0], r = buffer.floatChannelData![1]
    synth.render(left: l, right: r, frames: block)
    try file!.write(from: buffer)
    var v = levels[Int(t)] ?? (0, 0, 0, 0)
    for i in 0..<block {
        let a = Double(l[i]), c = Double(r[i])
        v.l += a * a; v.r += c * c; v.peak = max(v.peak, abs(a), abs(c))
    }
    levels[Int(t)] = v
}
file = nil      // closing it writes the length into the header
print(String(format: "%.0f s of sound took %.2f s to make", seconds, Date().timeIntervalSince(began)))
for (s, v) in levels.sorted(by: { $0.key < $1.key }) {
    print(String(format: "%2d s  left %6.1f dB  right %6.1f dB  peak %.2f", s, 10 * log10(v.l / rate + 1e-12), 10 * log10(v.r / rate + 1e-12), v.peak))
}
