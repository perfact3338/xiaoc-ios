import AVFoundation
import CoreLocation
import SwiftUI
import UIKit

/// Keeps the microphone open, also with the phone locked, answers when it hears "小C", and carries the conversation.
final class Ear: NSObject, ObservableObject {
  @Published var on = false
  @Published var level: Float = 0
  @Published var count = 0
  @Published var note = "麥克風關著"
  @Published var he = ""
  @Published var she = ""
  @Published var state = State.off
  @Published var hasKey = !Key.get().isEmpty
  enum State { case off, rest, listen, think, talk }
  @Published var lines: [String] = []
  @Published var route = "—"
  @AppStorage("loose") var loose = false
  @AppStorage("phoneMic") var phoneMic = false
  @AppStorage("auto") var auto = true
  @AppStorage("leave") var leave = true
  @AppStorage("endmap") var endmap = true             // leaving the car: tell Waze that he is where he is, so it stops guiding
  @AppStorage("relay") var relay = ""
  @AppStorage("hop") var hop = false                  // open maps and YouTube through his Shortcut, which comes back here
  @AppStorage("hopName") var hopName = "小c帶路"
  @AppStorage("bright") var bright = true
  @AppStorage("maps") var maps = "waze"               // or "google"
  @AppStorage("resume") var resume = true
  let show = Show()                                   // the page with her on it
  var opened: [String] = []

  private var engine = AVAudioEngine()
  private var ears: Listener?
  private var conv: AVAudioConverter?
  private let work = DispatchQueue(label: "ear")
  private let voice = Voice()
  private var ask: Ask?
  let places = Places()
  private var spot: Task<CLLocationCoordinate2D?, Never>?
  private var kept: Spot?, again = 0                   // kept: one of his own places
  private var song: Song?, silenced: Int?            // silenced: the second it had reached when the map was opened
  private var act: (type: String, url: String, note: String)?
  private var turns = 0, nudged = false, missed = 0, inCar = false, gone: Timer?, lastLine = -1, asked = Date(), firstSound = true, lastKind = ""
  var testing = false, trip: CLLocationCoordinate2D?, cable = false      // trip: where Waze was last sent; cable: it was a car, not a headset
  private var beat: Timer?
  private var lastFrame = Date()
  private var topLevel: Float = 0
  private var lastShown = Date.distantPast
  private let clock: DateFormatter = { let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm:ss"; return f }()
  let logFile = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("小c紀錄.txt")

  override init() {
    super.init()
    voice.onSound = { [weak self] in self?.show.sound($0) }
    UIDevice.current.isBatteryMonitoringEnabled = true
    voice.log = { [weak self] in self?.log($0) }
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
      DispatchQueue.main.async { ok ? self.begin(first: true) : self.fail("麥克風沒有允許。到 iPhone 的 設定 → 小c 打開麥克風") }
    }
  }

  private func fail(_ s: String) { note = s; on = false; state = .off; log("失敗：" + s) }

  private var options: AVAudioSession.CategoryOptions {
    var o: AVAudioSession.CategoryOptions = [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP]
    if !phoneMic { o.insert(.allowBluetooth) }
    return o
  }
  private func begin(first: Bool) {
    do {
      let s = AVAudioSession.sharedInstance()
      try s.setCategory(.playAndRecord, mode: .default, options: options)
      try s.setActive(true)
      if phoneMic, let m = s.availableInputs?.first(where: { $0.portType == .builtInMic }) { try? s.setPreferredInput(m) } else { try? s.setPreferredInput(nil) }
      if first || ears == nil { guard makeEars() else { return fail("認名字的模型打不開") } }
      engine.stop(); engine.inputNode.removeTap(onBus: 0)
      NotificationCenter.default.removeObserver(self, name: .AVAudioEngineConfigurationChange, object: engine)
      engine = AVAudioEngine()
      let input = engine.inputNode, f = input.outputFormat(forBus: 0)
      guard f.sampleRate > 0, f.channelCount > 0, let to = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false), let c = AVAudioConverter(from: f, to: to) else { return retry("麥克風還沒準備好") }
      work.sync { conv = c }
      input.installTap(onBus: 0, bufferSize: 4096, format: f) { [weak self] b, _ in self?.heard(b, to) }
      NotificationCenter.default.addObserver(self, selector: #selector(engineChanged), name: .AVAudioEngineConfigurationChange, object: engine)
      engine.prepare(); try engine.start()
      on = true; tries = 0; lastFrame = Date(); if state == .off { rest() }; showRoute(); voice.lost()
      if first {
        if !testing { places.ask() }
        log("開始聽 \(loose ? "寬鬆" : "一般") 電量 \(battery) \(route)")
        beat?.invalidate(); beat = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.pulse() }
      } else { log("重新接上 \(route)") }
    } catch { retry((error as NSError).domain + " \((error as NSError).code)") }
  }

  func makeEars() -> Bool {
    guard let k = Listener(loose: loose) else { return false }
    k.on = { [weak self] e in DispatchQueue.main.async { self?.happened(e) } }
    work.sync { ears = k }
    return true
  }

  private var tries = 0
  private func retry(_ why: String) {
    log("麥克風打不開：\(why)")
    if !on && tries == 0 && beat == nil { tries = 1 }
    guard tries < 40 else { return fail("麥克風一直打不開，關掉再開一次") }
    tries += 1; DispatchQueue.main.asyncAfter(deadline: .now() + (tries < 6 ? 2 : 5)) { if self.beat != nil || self.tries > 1 { self.begin(first: self.beat == nil) } }
  }

  func stop() {
    ask?.cancel(); ask = nil; voice.stop(); gone?.invalidate(); gone = nil; inCar = false; state = .off; he = ""; she = ""
    beat?.invalidate(); beat = nil; tries = 0; on = false; engine.stop(); engine.inputNode.removeTap(onBus: 0)
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    note = "麥克風關著"; level = 0; awake(); log("停止 電量 \(battery) 共聽到 \(count) 次")
  }

  // MARK: sound
  private func heard(_ b: AVAudioPCMBuffer, _ to: AVAudioFormat) {
    work.async { [self] in
      guard let conv, let o = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(Double(b.frameLength) * 16000 / b.format.sampleRate) + 64) else { return }
      var given = false
      var e: NSError?
      conv.convert(to: o, error: &e) { _, s in if given { s.pointee = .noDataNow; return nil }; given = true; s.pointee = .haveData; return b }
      guard e == nil, let p = o.floatChannelData, o.frameLength > 0 else { return }
      let x = Array(UnsafeBufferPointer(start: p[0], count: Int(o.frameLength)))
      ears?.feed(x)
    }
  }
  func test(_ x: [Float]) { work.sync { ears?.feed(x) } }

  // MARK: the conversation
  private func happened(_ e: Listener.Event) {
    guard on || testing else { return }
    switch e {
    case .level(let r):
      let now = Date(); lastFrame = now; topLevel = max(topLevel, r)
      if now.timeIntervalSince(lastShown) > 0.15 { lastShown = now; if UIApplication.shared.applicationState == .active { level = r } }
    case .name:
      if state == .talk && she.lowercased().contains("小c") { set { $0.busy() }; return }      // that was her own voice
      count += 1; log("聽到小C 第 \(count) 次（\(place)）" + (state == .talk || state == .think ? " 打斷" : ""))
      ask?.cancel(); ask = nil; voice.stop(); act = nil; asked = Date(); turns = 0; nudged = false; missed = 0; he = ""; she = ""; state = .listen; note = "嗯？"
    case .onlyName: answer()
    case .sentence(let kind, let x): send(kind, x)
    case .nothing: silence()
    }
  }
  private var place: String { UIApplication.shared.applicationState == .active ? "開著" : (UIApplication.shared.isProtectedDataAvailable ? "背景" : "鎖定") }
  private func set(_ f: @escaping (Listener) -> Void) { work.async { [self] in if let ears { f(ears) } } }

  private func rest() { ask?.cancel(); ask = nil; act = nil; sent = nil; state = .rest; note = "喊「小C」就能聊"; set { $0.idle() } }
  private func listen(_ kind: String) { state = .listen; note = "我在聽"; set { $0.listen(kind, 7) } }

  /// she was only called by name: one of her short answers, kept on this phone, then his turn
  private func answer() {
    guard hasKey, !relay.isEmpty else { say("先到設定填中繼站和通關密碼。"); return rest() }
    var i = Int.random(in: 0..<Lines.all.count); if i == lastLine { i = (i + 1) % Lines.all.count }; lastLine = i
    state = .talk
    guard let d = Lines.sound(i) else { fetchLines(); she = "怎麼了？"; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if self.state == .talk { self.listen("after") } }; return }
    she = Lines.all[i]; note = "點她就停"; show.begin(""); show.text(she)
    voice.begin { [weak self] in self?.show.end(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { if self?.state == .talk { self?.listen("after") } } }
    voice.add(d); voice.close()
  }

  private func send(_ kind: String, _ x: [Float]) {
    guard hasKey, !relay.isEmpty else { say("先到設定填中繼站和通關密碼。"); return rest() }
    lastKind = kind; state = .think; note = "想一下"; act = nil; kept = nil; asked = Date(); set { $0.busy() }
    left = 2; post(kind, pack(["kind": kind, "phone": ["開著": "open", "背景": "away"][place] ?? "locked", "car": inCar, "look": false, "chat": turns > 0, "spots": Spot.all.map(\.name)], pcm16(x)))
  }
  private func post(_ kind: String, _ body: Data) {
    firstSound = true; sent = (kind, body)
    let a = Ask(); ask = a
    a.onHead = { [weak self] status, h in self?.head(status, h, kind) }
    a.onFrame = { [weak self] k, d in self?.frame(k, d) }
    a.onEnd = { [weak self, weak a] why in guard let self, self.ask === a else { return }; self.ask = nil; self.ended(why) }
    a.go(relay, body)
  }

  /// no signal: what he said is kept and sent again, twice at most, unless he has done something else meanwhile
  private func oncemore(_ why: String) -> Bool {
    guard left > 0, let s = sent, state == .think || state == .talk else { return false }
    left -= 1; log("沒連上：" + why + "，再試一次"); voice.stop(); show.end(); act = nil; kept = nil; state = .think; note = "收訊不好，再試一次"; let mine = asked
    DispatchQueue.main.asyncAfter(deadline: .now() + (left == 1 ? 1.2 : 3)) { [self] in if state == .think, ask == nil, asked == mine, on || testing { post(s.kind, s.body) } }
    return true
  }
  private var left = 0, sent: (kind: String, body: Data)?

  private func head(_ status: Int, _ h: HTTPURLResponse, _ kind: String) {
    let user = header(h, "X-User-Text")
    if status == 200 {
      he = user; she = ""
      if user.range(of: "(停|關|不要|別).{0,4}(歌|音樂|播|放)|(歌|音樂).{0,3}(停|關)", options: .regularExpression) != nil { song = nil; silenced = nil }      // he wants it quiet
      if wantsStop(user) { log("他說停"); return rest() }
      let v = h.value(forHTTPHeaderField: "X-Voice") ?? ""; if !v.isEmpty && v != Lines.voice { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.fetchLines() } }
      state = .talk; note = "點她就停"; show.begin(h.value(forHTTPHeaderField: "X-Mood") ?? ""); voice.begin { [weak self] in self?.finished() }
      return
    }
    log("回應 \(status) \(h.value(forHTTPHeaderField: "X-Why") ?? "") \(h.value(forHTTPHeaderField: "X-Error") ?? "")"); ask?.cancel(); ask = nil
    if status >= 500 && oncemore("\(status)") { return }
    if status == 204 || status == 422 {                          // not meant for her, or nothing understandable
      if wantsStop(user) { return rest() }
      missed += 1; return missed < 3 ? listen(kind == "follow" ? "follow" : "after") : rest()
    }
    say(status == 401 ? "通關密碼不對，到設定改一下。" : status == 429 ? "說太快了，等我一下。" : "我這邊連不上，等一下再試。"); rest()
  }

  private func frame(_ kind: Character, _ d: Data) {
    if kind == "T" { she = String(decoding: d, as: UTF8.self); show.text(she) }
    if kind == "A" { if firstSound { firstSound = false; log("回話 \(String(format: "%.1f", Date().timeIntervalSince(asked))) 秒 \(inCar ? "車上" : "") \(place)") }; voice.add(d) }
    if kind == "U", let o = try? JSONSerialization.jsonObject(with: d) as? [String: String] {
      act = (o["type"] ?? "", o["url"] ?? "", o["note"] ?? "")
      if act?.type == "navigate" {
        let what = o["what"] ?? ""; note = "說完就帶你去" + what
        kept = Spot.match(what, Spot.all)
        spot = kept != nil ? nil : maps == "waze" && !what.isEmpty ? Task { @MainActor in await self.places.find(what, o["area"] ?? "") } : nil     // found while she is still talking
      }
      if act?.type == "play_music" { note = "說完就放" + (o["what"] ?? "歌") }
    }
  }
  private func ended(_ why: String?) {
    if let why, firstSound { if oncemore(why) { return }; log("沒連上：" + why); voice.stop(); say("網路不太順，等一下再叫我。"); return rest() }
    voice.close()
  }

  private func finished() {                                      // she has said everything
    turns += 1; missed = 0; show.end()
    if let a = act {
      act = nil; log("動作 " + a.type + (a.note.isEmpty || a.note == "ok" ? "" : " " + a.note)); rest()
      if a.type == "navigate" { Task { @MainActor in await self.lead(a.url) } }
      if a.type == "play_music", !a.url.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.play(a.url) } }      // the music is back at full volume first
      return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { if self.state == .talk { self.listen(self.lastKind == "silence" ? "after" : "follow") } }
  }
  private func play(_ url: String) {
    again = song?.url == url ? again + 1 : 0                       // YouTube leaves a paused song paused when the very same link comes again
    if go(Song.fresh(url, again)) { song = Song(url: url, from: Date().addingTimeInterval(4)); silenced = nil }
  }
  @MainActor private func lead(_ google: String) async {
    var url = google, to: CLLocationCoordinate2D?; let own = kept; kept = nil
    if let own, maps != "waze" { url = String(format: "https://www.google.com/maps/dir/?api=1&destination=%.6f,%.6f&travelmode=driving&dir_action=navigate", own.lat, own.lon) }
    if maps == "waze" {
      guard testing || UIApplication.shared.canOpenURL(URL(string: "waze://")!) else { log("沒裝 Waze"); return say("你手機還沒裝 Waze。") }
      let found = await spot?.value, c = own?.at ?? found; spot = nil
      guard let c else { log("找不到地點"); return say("這個地方我找不到，講完整一點。") }
      log("找到地點"); url = Places.waze(c); to = c
    }
    try? await Task.sleep(nanoseconds: 350_000_000)
    guard state == .rest || state == .off else { return }            // he has called her again meanwhile
    let playing = song != nil && (testing || AVAudioSession.sharedInstance().isOtherAudioPlaying)
    if go(url) { trip = to; silenced = resume && playing ? song?.second(Date()) : nil }
  }
  /// back from the map: if the song did not survive it, carry on with it
  private func carryOn() {
    guard let at = silenced, let was = song else { return }; silenced = nil
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [self] in
      guard on, state == .rest, UIApplication.shared.applicationState == .active else { return }
      if AVAudioSession.sharedInstance().isOtherAudioPlaying { return log("歌還在放") }
      log("歌停了，接著放"); if go(was.link(at)) { song = Song(url: was.url, from: Date().addingTimeInterval(4 - Double(at))) }
    }
  }

  /// Google Maps, Waze or YouTube. iOS allows this only while this app is the one on the screen
  @discardableResult func go(_ url: String) -> Bool {
    guard let u = URL(string: url) else { return false }
    if testing { opened.append(url); return true }
    guard UIApplication.shared.applicationState == .active else { log("沒開成：畫面不在小c"); return false }
    if hop, !hopName.isEmpty {
      var c = URLComponents(string: "shortcuts://run-shortcut")!
      c.queryItems = [URLQueryItem(name: "name", value: hopName), URLQueryItem(name: "input", value: "text"), URLQueryItem(name: "text", value: url)]
      c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
      if let s = c.url { UIApplication.shared.open(s) { ok in if !ok { self.log("捷徑打不開，直接開"); self.straight(u) } }; return true }
    }
    straight(u); return true
  }
  private func straight(_ u: URL) { UIApplication.shared.open(u, options: [.universalLinksOnly: true]) { ok in if !ok { UIApplication.shared.open(u) } } }
  /// in the car the screen stays on, otherwise the phone locks and nothing can be opened
  func awake() { UIApplication.shared.isIdleTimerDisabled = on && bright && inCar }
  private func silence() {
    // called and then nothing: she says once that she is there. In the middle of a chat she simply goes quiet; calling her again is easy
    if turns == 0 && !nudged { nudged = true; send("silence", []); turns = -1 } else { rest() }
  }
  /// the button on the screen
  func tapped() {
    switch state {
    case .off: start()
    case .rest: turns = 0; nudged = false; missed = 0; count += 1; answer()
    case .listen, .think, .talk: voice.stop(); rest()
    }
  }
  /// "no network" and the like: in her own voice, kept on this phone, or only as text. Never the phone's voice
  private func say(_ s: String) {
    she = s; guard !testing, let i = Lines.extra.firstIndex(of: s), let d = Lines.sound(Lines.all.count + i) else { return }
    show.begin(""); show.text(s); voice.begin { [weak self] in self?.show.end() }; voice.add(d); voice.close()
  }
  func fetchLines() { guard hasKey, !relay.isEmpty else { return }; Lines.fetch(relay) { [weak self] in self?.log($0) } }
  func saveKey(_ k: String) { if !Key.set(k) { log("密碼沒存進去") }; hasKey = !Key.get().isEmpty; fetchLines() }

  private func pulse() {
    let gone = Date().timeIntervalSince(lastFrame)
    if on && (gone > 20 || !engine.isRunning) { log("沒聲音進來 \(Int(gone)) 秒，重接"); begin(first: false); return }
    minutes += 1
    if minutes % 5 == 0 { log("還在聽 \(place) 電量 \(battery) 最大音量 \(String(format: "%.3f", topLevel)) \(route)"); topLevel = 0 }
  }
  private var minutes = 0

  // MARK: things that happen to a phone
  private func showRoute() { let r = AVAudioSession.sharedInstance().currentRoute; car(r); route = "收音:" + (r.inputs.first?.portName ?? "無") + " 播放:" + (r.outputs.first?.portName ?? "無") }
  private func car(_ r: AVAudioSessionRouteDescription) {
    let now = (r.outputs + r.inputs).contains { $0.portType == .carAudio || $0.portType == .bluetoothHFP }
    if now { if !inCar { log("上車 " + (r.outputs.first?.portType.rawValue ?? "")) }; inCar = true; cable = r.outputs.contains { $0.portType == .carAudio }; gone?.invalidate(); gone = nil; awake(); return }
    guard inCar, gone == nil, on else { return }
    // starting the engine or a loose plug also drops the car for a moment
    gone = Timer.scheduledTimer(withTimeInterval: !cable ? 90 : trip == nil ? 15 : 8, repeats: false) { [weak self] _ in
      guard let self, self.on else { return }; self.gone = nil; self.log("下車了")
      if self.leave { Task { @MainActor in await self.leaving() } } else { self.inCar = false; self.awake() }
    }
  }
  /// Out of the car: the microphone goes off, Waze is ended if it is still guiding, and this app closes itself.
  @MainActor func leaving(at known: CLLocationCoordinate2D? = nil) async {
    let to = trip, car = cable; trip = nil; cable = false; stop(); guard car else { return }
    let task: UIBackgroundTaskIdentifier = testing ? .invalid : UIApplication.shared.beginBackgroundTask(); defer { if task != .invalid { UIApplication.shared.endBackgroundTask(task) } }
    if endmap, let to {
      if !testing && UIApplication.shared.applicationState != .active { log("Waze 沒辦法幫忙結束：畫面不在小c") }
      else {
        var c = known; if c == nil { c = await places.now() }
        if on { return }                                               // he is back already
        if let c, Places.apart(c, to) > 300 {
          log("叫 Waze 結束導航"); let u = Places.waze(c)
          if testing { opened.append(u) } else if let x = URL(string: u) { straight(x) }
          try? await Task.sleep(nanoseconds: 2_000_000_000)
        } else { log(c == nil ? "抓不到位置，Waze 沒幫忙結束" : "已經到目的地，Waze 會自己結束") }
      }
    }
    if on { return }
    log("關掉小c"); try? await Task.sleep(nanoseconds: 500_000_000)
    if testing { opened.append("bye") } else { exit(0) }
  }
  @objc private func engineChanged() { DispatchQueue.main.async { self.voice.lost(); if self.on && !self.engine.isRunning { self.log("聲音裝置變了"); self.begin(first: false) } } }
  @objc private func servicesReset() { DispatchQueue.main.async { if self.on { self.log("系統重設聲音"); self.begin(first: false) } } }
  @objc private func routeChanged(_ n: Notification) { DispatchQueue.main.async { let old = self.route; self.showRoute(); if self.on && old != self.route { self.log("換裝置 " + self.route) } } }
  @objc private func interrupted(_ n: Notification) {
    let t = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
    DispatchQueue.main.async { [self] in
      guard on else { return }
      if t == .began { log("被打斷（來電、Siri 或別的 App）"); ask?.cancel(); ask = nil; voice.stop(); state = .rest; set { $0.idle() }; note = "暫時被打斷" } else { log("打斷結束"); note = "喊「小C」就能聊"; begin(first: false) }
    }
  }
  @objc private func away() { if on { log("切到背景") } }
  @objc private func back() { if on { log("回到畫面"); if !engine.isRunning { begin(first: false) }; carryOn() }; places.look() }
}

/// Her short answers to being called. Voiced once by his relay and kept on this phone; made again when her voice changes.
enum Lines {
  static let all = ["幹嘛～", "蛤？怎樣。", "在啦在啦。", "又怎麼了？", "說。", "欸，我在。", "怎麼了？"]
  static let extra = ["網路不太順，等一下再叫我。", "我這邊連不上，等一下再試。", "說太快了，等我一下。", "通關密碼不對，到設定改一下。", "這個地方我找不到，講完整一點。", "你手機還沒裝 Waze。"]
  private static var making = false
  private static let dir: URL = { let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("lines"); try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); return d }()
  static var voice: String { UserDefaults.standard.string(forKey: "lineVoice") ?? "" }
  static func sound(_ i: Int) -> Data? { voice.isEmpty ? nil : try? Data(contentsOf: dir.appendingPathComponent("\(i).pcm")) }
  static func fetch(_ relay: String, _ log: @escaping (String) -> Void) {
    if making { return }; making = true
    Task { @MainActor in
      defer { making = false }
      var v = ""
      let list = all + extra
      for i in list.indices {
        guard let r = Ask.request(relay, pack(["kind": "say", "text": list[i]])), let got = try? await URLSession.shared.data(for: r), let h = got.1 as? HTTPURLResponse else { return log("短句沒連上") }
        let d = got.0
        guard h.statusCode == 200, d.count > 3200, let x = h.value(forHTTPHeaderField: "X-Voice") else { return log("短句 \(h.statusCode)") }
        if x == voice && i == 0 && list.indices.allSatisfy({ sound($0) != nil }) { return }
        v = x
        do { try d.write(to: dir.appendingPathComponent("\(i).pcm"), options: .completeFileProtectionUntilFirstUserAuthentication) } catch { return log("短句存不進去") }
      }
      UserDefaults.standard.set(v, forKey: "lineVoice"); log("短句錄好了")
    }
  }
}
