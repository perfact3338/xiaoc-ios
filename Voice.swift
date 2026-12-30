import AVFoundation

/// Plays her voice (16 kHz, 16 bit) as it comes in.
final class Voice {
  private var engine = AVAudioEngine(), node = AVAudioPlayerNode()
  private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
  private var waiting = 0, closed = false, odd = Data(), held = Data(), turn = 0, started = false
  var onDone: (() -> Void)?
  var log: ((String) -> Void)?
  var onSound: ((Data) -> Void)?
  var speaking: Bool { onDone != nil }

  private func ready() -> Bool {
    if engine.isRunning { return true }
    engine = AVAudioEngine(); node = AVAudioPlayerNode()
    engine.attach(node); engine.connect(node, to: engine.mainMixerNode, format: format); engine.prepare()
    do { try engine.start(); return true } catch { log?("喇叭打不開 \((error as NSError).code)"); return false }
  }
  func begin(_ done: @escaping () -> Void) { stop(); onDone = done }
  func add(_ d: Data) {
    guard onDone != nil else { return }
    held.append(d)
    if held.count >= (started ? 3200 : 8000) { flush() }     // a quarter of a second first, so it does not stutter
  }
  private func flush() {
    var d = odd + held; held = Data(); odd = Data()
    if d.count % 2 == 1 { odd = Data([d.last!]); d = Data(d.dropLast()) }
    let n = d.count / 2
    guard n > 0, ready(), let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)), let o = b.floatChannelData else { return }
    b.frameLength = AVAudioFrameCount(n)
    d.withUnsafeBytes { p in for i in 0..<n { o[0][i] = Float(Int16(littleEndian: p.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32768 } }
    onSound?(d)
    waiting += 1; let mine = turn
    node.scheduleBuffer(b, completionCallbackType: .dataPlayedBack) { [weak self] _ in DispatchQueue.main.async { guard let self, self.turn == mine else { return }; self.waiting -= 1; self.check() } }
    if !node.isPlaying { node.play() }
    started = true
  }
  /// nothing more is coming
  func close() { closed = true; flush(); check(); let mine = turn; DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in if let self, self.turn == mine, self.onDone != nil { self.finish() } } }
  private func check() { if closed && waiting <= 0 { finish() } }
  private func finish() { let f = onDone; stop(); f?() }
  func stop() { turn += 1; onDone = nil; waiting = 0; closed = false; started = false; odd = Data(); held = Data(); if engine.isRunning { node.stop() } }
  /// the sound device changed: what was scheduled is gone
  func lost() { guard !engine.isRunning, onDone != nil else { return }; if closed || waiting > 0 { finish() } }
}
