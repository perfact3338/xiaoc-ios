import AVFoundation
import SwiftUI
import UIKit

/// Keeps the microphone open, also with the phone locked, and answers when it hears "小C".
final class Ear: NSObject, ObservableObject {
  @Published var on = false
  @Published var level: Float = 0
  @Published var count = 0
  @Published var note = "按「開始聽」"
  @Published var lines: [String] = []
  @Published var route = "—"
  @AppStorage("loose") var loose = false
  @AppStorage("phoneMic") var phoneMic = false
  @AppStorage("quiet") var quiet = false

  private var engine = AVAudioEngine()
  private var spotter: Spotter?
  private var conv: AVAudioConverter?
  private let work = DispatchQueue(label: "ear")
  private let voice = AVSpeechSynthesizer()
  private var deafUntil = Date.distantPast
  private var beat: Timer?
  private var lastFrame = Date()
  private var topLevel: Float = 0
  private var lastShown = Date.distantPast
  private let clock: DateFormatter = { let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm:ss"; return f }()
  let logFile = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("小c測試紀錄.txt")

  override init() {
    super.init()
    UIDevice.current.isBatteryMonitoringEnabled = true
    if let s = try? String(contentsOf: logFile, encoding: .utf8) { lines = s.split(separator: "\n").suffix(200).map(String.init) }
    let n = NotificationCenter.default
    n.addObserver(self, selector: #selector(interrupted(_:)), name: AVAudioSession.interruptionNotification, object: nil)
    n.addObserver(self, selector: #selector(routeChanged(_:)), name: AVAudioSession.routeChangeNotification, object: nil)
    n.addObserver(self, selector: #selector(servicesReset), name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
    n.addObserver(self, selector: #selector(away), name: UIApplication.didEnterBackgroundNotification, object: nil)
    n.addObserver(self, selector: #selector(back), name: UIApplication.willEnterForegroundNotification, object: nil)
  }

  // MARK: record of what happened, so nothing has to be guessed
  func log(_ s: String) {
    DispatchQueue.main.async { [self] in
      let l = clock.string(from: Date()) + "  " + s
      lines.append(l); if lines.count > 300 { lines.removeFirst(100) }
      let d = Data((l + "\n").utf8)
      if let h = try? FileHandle(forWritingTo: logFile) { h.seekToEndOfFile(); h.write(d); try? h.close() } else { try? d.write(to: logFile, options: .noFileProtection) }
    }
  }
  private var battery: String { let b = UIDevice.current.batteryLevel; return b < 0 ? "?" : "\(Int((b * 100).rounded()))%" + (UIDevice.current.batteryState == .unplugged ? "" : " 充電中") }

  // MARK: start and stop
  func toggle() { on ? stop() : start() }

  func start() {
    AVAudioSession.sharedInstance().requestRecordPermission { ok in
      DispatchQueue.main.async { ok ? self.begin(first: true) : self.fail("麥克風沒有允許。到 設定 → 小c測試 打開麥克風") }
    }
  }

  private func fail(_ s: String) { note = s; on = false; log("失敗：" + s) }

  private func begin(first: Bool) {
    do {
      let s = AVAudioSession.sharedInstance()
      try s.setCategory(.playAndRecord, mode: .default, options: phoneMic ? [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP] : [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP, .allowBluetooth])
      try s.setActive(true)
      if phoneMic, let m = s.availableInputs?.first(where: { $0.portType == .builtInMic }) { try? s.setPreferredInput(m) } else { try? s.setPreferredInput(nil) }
      if first || spotter == nil {
        guard let k = Spotter(loose: loose) else { return fail("認名字的模型打不開") }
        work.sync { spotter = k }
      }
      engine.stop(); engine.inputNode.removeTap(onBus: 0)
      NotificationCenter.default.removeObserver(self, name: .AVAudioEngineConfigurationChange, object: engine)
      engine = AVAudioEngine()
      let input = engine.inputNode, f = input.outputFormat(forBus: 0)
      guard f.sampleRate > 0, f.channelCount > 0, let to = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false), let c = AVAudioConverter(from: f, to: to) else { return retry("麥克風還沒準備好") }
      work.sync { conv = c }
      input.installTap(onBus: 0, bufferSize: 4096, format: f) { [weak self] b, _ in self?.heard(b, to) }
      NotificationCenter.default.addObserver(self, selector: #selector(engineChanged), name: .AVAudioEngineConfigurationChange, object: engine)
      engine.prepare(); try engine.start()
      on = true; tries = 0; lastFrame = Date(); note = "在聽，喊「小C」"; showRoute()
      if first {
        log("開始聽 \(loose ? "寬鬆" : "一般") 電量 \(battery) \(route)")
        beat?.invalidate(); beat = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.pulse() }
      } else { log("重新接上 \(route)") }
    } catch { retry((error as NSError).domain + " \((error as NSError).code)") }
  }

  private var tries = 0
  private func retry(_ why: String) {
    log("麥克風打不開：\(why)")
    if !on && tries == 0 && beat == nil { tries = 1 }
    guard tries < 6 else { return fail("麥克風一直打不開，關掉再開一次") }
    tries += 1; DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if self.beat != nil || self.tries > 1 { self.begin(first: self.beat == nil) } }
  }

  func stop() {
    beat?.invalidate(); beat = nil; tries = 0; on = false; engine.stop(); engine.inputNode.removeTap(onBus: 0)
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    note = "停了"; level = 0; log("停止 電量 \(battery) 共聽到 \(count) 次")
  }

  // MARK: sound
  private func heard(_ b: AVAudioPCMBuffer, _ to: AVAudioFormat) {
    work.async { [self] in
      guard let conv, let spotter, let o = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(Double(b.frameLength) * 16000 / b.format.sampleRate) + 64) else { return }
      var given = false
      var e: NSError?
      conv.convert(to: o, error: &e) { _, s in if given { s.pointee = .noDataNow; return nil }; given = true; s.pointee = .haveData; return b }
      guard e == nil, let p = o.floatChannelData, o.frameLength > 0 else { return }
      let x = Array(UnsafeBufferPointer(start: p[0], count: Int(o.frameLength)))
      let r = (x.reduce(0) { $0 + $1 * $1 } / Float(x.count)).squareRoot(), now = Date()
      let hit = spotter.feed(x)
      DispatchQueue.main.async { [self] in
        lastFrame = now; topLevel = max(topLevel, r)
        if now.timeIntervalSince(lastShown) > 0.15 { lastShown = now; if UIApplication.shared.applicationState == .active { level = r } }
        if hit && now > deafUntil { called(r) }
      }
    }
  }

  private func called(_ r: Float) {
    count += 1; deafUntil = Date().addingTimeInterval(quiet ? 1.5 : 3)
    let st = UIApplication.shared.applicationState == .active ? "開著" : (UIApplication.shared.isProtectedDataAvailable ? "背景" : "鎖定")
    log("聽到小C 第 \(count) 次（\(st)）音量 \(String(format: "%.3f", r)) \(route)")
    if quiet { return }
    let u = AVSpeechUtterance(string: ["怎麼了？", "在啦。", "幹嘛？"][count % 3]); u.voice = AVSpeechSynthesisVoice(language: "zh-TW"); u.rate = 0.52; voice.speak(u)
  }

  private func pulse() {
    let gone = Date().timeIntervalSince(lastFrame)
    if on && (gone > 20 || !engine.isRunning) { log("沒聲音進來 \(Int(gone)) 秒，重接"); begin(first: false); return }
    minutes += 1
    if minutes % 5 == 0 { log("還在聽 電量 \(battery) 最大音量 \(String(format: "%.3f", topLevel)) \(route)"); topLevel = 0 }
  }
  private var minutes = 0

  // MARK: things that happen to a phone
  private func showRoute() { let r = AVAudioSession.sharedInstance().currentRoute; route = "收音:" + (r.inputs.first?.portName ?? "無") + " 播放:" + (r.outputs.first?.portName ?? "無") }
  @objc private func engineChanged() { DispatchQueue.main.async { if self.on && !self.engine.isRunning { self.log("聲音裝置變了"); self.begin(first: false) } } }
  @objc private func servicesReset() { DispatchQueue.main.async { if self.on { self.log("系統重設聲音"); self.begin(first: false) } } }
  @objc private func routeChanged(_ n: Notification) { DispatchQueue.main.async { let old = self.route; self.showRoute(); if self.on && old != self.route { self.log("換裝置 " + self.route) } } }
  @objc private func interrupted(_ n: Notification) {
    let t = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
    DispatchQueue.main.async { [self] in
      guard on else { return }
      if t == .began { log("被打斷（來電、Siri 或別的 App）"); note = "暫時被打斷" } else { log("打斷結束"); begin(first: false) }
    }
  }
  @objc private func away() { if on { log("切到背景") } }
  @objc private func back() { if on { log("回到畫面"); if !engine.isRunning { begin(first: false) } } }
}
