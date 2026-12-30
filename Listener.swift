import Foundation
import SherpaOnnx

/// Turns the running microphone sound into three things: her name, a finished sentence, or silence. Works on one queue only.
final class Listener {
  enum Event { case name, onlyName, sentence(String, [Float]), nothing, level(Float) }
  private enum Mode { case idle, busy, deaf, tail, listen }
  private let spotter: Spotter, vad: SherpaOnnxVoiceActivityDetectorWrapper
  private var mode = Mode.idle, kind = "after", pre: [Float] = [], rec: [Float] = []
  private var time = 0.0, voiced = 0.0, quiet = 0.0, started = false, limit = 7.0, floor: Float = 0.002, peak: Float = 0
  var on: ((Event) -> Void)?
  static let rate = 16000.0

  init?(loose: Bool) {
    guard let s = Spotter(loose: loose), let f = Bundle.main.url(forResource: "ear", withExtension: nil)?.appendingPathComponent("vad.onnx").path, FileManager.default.fileExists(atPath: f) else { return nil }
    spotter = s
    vad = autoreleasepool {
      var c = sherpaOnnxVadModelConfig(sileroVad: sherpaOnnxSileroVadModelConfig(model: f, threshold: 0.5, minSilenceDuration: 0.2, minSpeechDuration: 0.1, windowSize: 512, maxSpeechDuration: 20))
      return SherpaOnnxVoiceActivityDetectorWrapper(config: &c, buffer_size_in_seconds: 30)
    }
  }

  func idle() { mode = .idle; rec = [] }
  func busy() { mode = .busy; rec = [] }                         // she is thinking or talking: only her name gets through
  func deaf() { mode = .deaf; rec = []; pre = [] }
  func listen(_ k: String, _ seconds: Double) { mode = .listen; kind = k; limit = seconds; rec = []; time = 0; voiced = 0; quiet = 0; started = false; peak = 0; vad.reset() }

  func feed(_ x: [Float]) {
    guard !x.isEmpty else { return }
    let dt = Double(x.count) / Self.rate, r = (x.reduce(0) { $0 + $1 * $1 } / Float(x.count)).squareRoot()
    on?(.level(r))
    pre += x; if pre.count > 24000 { pre.removeFirst(pre.count - 24000) }
    switch mode {
    case .deaf: pre = []
    case .idle, .busy:
      let speech = isSpeech(x)
      if !speech { floor = min(0.05, floor * 0.95 + r * 0.05) }
      if spotter.feed(x) { mode = .tail; rec = pre; time = 0; voiced = 0; peak = Self.top(pre); on?(.name) }
    case .tail:                                                  // did he go on talking after her name?
      rec += x; time += dt; _ = isSpeech(x)
      if time > 0.35 && r > max(floor * 2.5, peak * 0.2) { voiced += dt }
      if time >= 0.9 {
        if voiced > 0.25 { mode = .listen; kind = "called"; limit = 7; started = true; quiet = 0; voiced = 1 } else { mode = .deaf; on?(.onlyName) }
      }
    case .listen:
      time += dt; rec += x
      peak = max(peak * 0.995, r)
      let his = isSpeech(x) && r > max(floor * 1.6, 0.003) && r > peak * 0.08
      if his { voiced += dt; quiet = 0 } else { quiet += dt; if !started { voiced = max(0, voiced - dt * 0.5) } }
      if !started {
        if voiced >= 0.2 { started = true } else if rec.count > 11200 { rec.removeFirst(rec.count - 11200) }     // keep the last 0.7 s, so the first sound is not cut off
        if !started && time > limit { mode = .deaf; on?(.nothing) }
      } else if quiet >= 0.9 || rec.count > Int(Self.rate) * 28 {
        let cut = max(0, Int((quiet - 0.3) * Self.rate)), out = Array(rec.dropLast(min(cut, rec.count))), k = kind
        mode = .busy; rec = []; on?(.sentence(k, out))
      }
    }
  }
  private func isSpeech(_ x: [Float]) -> Bool { vad.acceptWaveform(samples: x); while !vad.isEmpty() { vad.pop() }; return vad.isSpeechDetected() }
  private static func top(_ x: [Float]) -> Float {
    var m: Float = 0, i = 0
    while i + 1600 <= x.count { m = max(m, (x[i..<(i + 1600)].reduce(0) { $0 + $1 * $1 } / 1600).squareRoot()); i += 800 }
    return m
  }
}
