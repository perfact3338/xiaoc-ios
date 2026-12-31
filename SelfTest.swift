import CoreLocation
import Foundation

/// Used only when the app is built: made-up recordings go through the whole conversation against a pretend relay.
final class SelfTest {
  static let on = ProcessInfo.processInfo.environment["SELFTEST"] != nil
  static let shared = SelfTest()
  let ear = Ear()
  private func say(_ s: String) { FileHandle.standardError.write(Data(("SELFTEST " + s + "\n").utf8)) }
  private func wav(_ k: String) -> [Float] {
    guard let d = FileManager.default.contents(atPath: ProcessInfo.processInfo.environment[k] ?? "") else { return [] }
    var x: [Float] = []
    d.dropFirst(44).withUnsafeBytes { p in for i in 0..<(p.count / 2) { x.append(Float(Int16(littleEndian: p.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32768) } }
    return x
  }
  private func hush(_ s: Double) -> [Float] { (0..<Int(s * 16000)).map { _ in Float.random(in: -0.0005...0.0005) } }
  private var bad = 0
  private func check(_ ok: Bool, _ s: String) { say((ok ? "ok " : "NO ") + s); if !ok { bad += 1 } }

  func run() {
    var f = Frames(); var n = UInt32(3).littleEndian
    let one = Data([84]) + Data(bytes: &n, count: 4) + Data("abc".utf8)
    let a = f.add(one.prefix(4)), b = f.add(one.dropFirst(4) + one)
    check(a.isEmpty && b.count == 2 && b[1].body == Data("abc".utf8) && b[0].kind == "T", "frames")
    check(wantsStop("好了，可以了。") && wantsStop("先這樣") && !wantsStop("吃飽好了，我們去哪") && !wantsStop("要停在哪裡？"), "stop words")
    let t0 = Date(), y = "https://www.youtube.com/watch?v=abc"
let g = Song(url: y, from: t0)
    check(g.link(g.second(t0 + 64)) == y + "&t=64s" && g.link(g.second(t0 + 5)) == y && g.link(g.second(t0 + 900)) == y, "song carries on")
    check(Places.waze(.init(latitude: 24.1369, longitude: 120.685)) == "waze://?ll=24.136900,120.685000&navigate=yes" , "waze link")
    let sp = ["家", "分隊", "女友家"].map { Spot(name: $0, lat: 24, lon: 120, about: "") }, m = { (s: String) in Spot.match(s, sp)?.name ?? "-" }
    check(m("家") == "家" && m("我家") == "家" && m("回家") == "家" && m("去分隊") == "分隊" && m("女友家") == "女友家" && m("第三分隊") == "-" && m("家樂福") == "-", "his places by name")
    check(Song.fresh(y, 0) == y && Song.fresh(y, 1) == y + "&t=1s" && Song.fresh(y, 2) == y + "&t=2s" && Song.fresh(y, 3) == y + "&t=1s", "same song again")
    Key.forTest = "test"; ear.relay = "http://127.0.0.1:8099"; ear.testing = true; ear.saveKey("test")
    check(ear.makeEars(), "models")
    Task { @MainActor in await self.talk() }
  }
  /// plays sound in at its real speed
  @MainActor private func play(_ x: [Float]) async { var i = 0; while i < x.count { ear.test(Array(x[i..<min(i + 1600, x.count)])); i += 1600; try? await Task.sleep(nanoseconds: 100_000_000) } }
  @MainActor private func wait(_ s: Double, _ f: () -> Bool) async -> Bool { for _ in 0..<Int(s * 20) { if f() { return true }; try? await Task.sleep(nanoseconds: 50_000_000) }; return f() }
  @MainActor private func talk() async {
    let name = wav("YES"), words = wav("WORDS")
    check(await wait(60) { self.ear.show.all || !self.ear.show.failed.isEmpty } && ear.show.failed.isEmpty, "her page and films " + ear.show.failed)
    check(!name.isEmpty && !words.isEmpty, "sounds")
    check(await wait(8) { !Lines.voice.isEmpty }, "short lines fetched")
    await play(hush(1) + wav("NO") + hush(1)); check(ear.count == 0, "other words leave her quiet")
    await play(name + hush(1.3)); check(ear.count == 1, "name heard")
    check(await wait(8) { self.ear.state == .listen && !self.ear.she.isEmpty }, "answers, then listens")
    await play(hush(0.4) + words + hush(1.2)); check(await wait(8) { self.ear.she == "好，收到。" }, "sentence sent and answered: " + ear.he)
    check(await wait(8) { self.ear.state == .listen }, "listens again")
    await play(hush(7.6)); check(ear.state == .rest, "goes quiet by herself")
    await play(name + words + hush(1.2)); check(await wait(8) { self.ear.he == "called" }, "name and sentence in one breath, the first try lost on the way")
    _ = await wait(6) { self.ear.state == .listen }; await play(hush(7.6))
    await play(name + hush(1.3)); _ = await wait(8) { self.ear.state == .listen }
    await play(hush(7.6)); check(await wait(8) { self.ear.she == "慢慢想，我在。" }, "a line when he says nothing")
    _ = await wait(8) { self.ear.state == .listen }; await play(hush(7.6)); check(ear.state == .rest, "then quiet")
    await play(name + hush(1.3)); _ = await wait(8) { self.ear.state == .listen }
    await play(hush(0.4) + words + words + words + hush(1.2)); check(await wait(8) { self.ear.opened == ["https://www.youtube.com/watch?v=abcdefghijk"] }, "opens the song after she has spoken")
    check(ear.state == .rest, "and waits for her name again")
    ear.places.notes = { self.say($0) }
    let spots: [(String, String, Double, Double, Double)] = [("台中車站", "", 24.137, 120.685, 1.0), ("台南車站", "", 22.997, 120.212, 1), ("高雄車站", "", 22.639, 120.302, 1), ("花蓮車站", "", 23.993, 121.601, 1), ("高鐵台中站", "", 24.112, 120.616, 1), ("逢甲夜市", "台中市", 24.177, 120.645, 1), ("基隆廟口夜市", "", 25.128, 121.743, 1), ("台北101", "", 25.034, 121.5645, 1), ("桃園機場第二航廈", "", 25.077, 121.232, 2), ("台北市信義區市府路1號", "", 25.0375, 121.5645, 1), ("台中市西屯區台灣大道三段99號", "", 24.162, 120.647, 1), ("成大醫院", "台南市", 23.002, 120.219, 1), ("淡水老街", "新北市", 25.170, 121.440, 1.5), ("日月潭", "南投縣", 23.857, 120.916, 6), ("基隆長庚醫院", "", 25.121, 121.722, 1.5), ("七堵車站", "基隆市", 25.093, 121.713, 1), ("新竹高鐵站", "", 24.808, 121.040, 1), ("桃園機場一航廈", "", 25.080, 121.238, 1), ("新北市板橋區中山路一段161號", "", 25.012, 121.4657, 1), ("高雄市苓雅區四維三路2號", "", 22.6207, 120.3120, 1), ("台南市安平區永華路二段6號", "", 22.9922, 120.1850, 1), ("宜蘭車站", "", 24.7546, 121.7581, 1), ("嘉義車站", "", 23.4791, 120.4411, 1), ("一中商圈", "台中市", 24.149, 120.685, 1.5), ("外星人基地第九區", "", 0, 0, 0)]
    for (q, area, a, b, max) in spots {
      say("place \(q)")
      let c = await ear.places.find(q, area), far = c.map { Places.km($0, .init(latitude: a, longitude: b)) } ?? -1
      check(a == 0 ? c == nil : far >= 0 && far <= max, "place \(q) " + String(format: "%.2f km", far))
      try? await Task.sleep(nanoseconds: 700_000_000)
    }
    ear.places.notes = nil
    say("now the way")
    await play(hush(1) + name + hush(1.3)); _ = await wait(8) { self.ear.state == .listen }
    ear.opened = []; await play(hush(0.4) + words + words + words + words + words + hush(1.2)); _ = await wait(15) { !self.ear.opened.isEmpty }
    check((ear.opened.first ?? "").hasPrefix("waze://?ll="), "leads the way with Waze: " + (ear.opened.first ?? "nothing"))
    Spot.all = [Spot(name: "台中車站", lat: 24, lon: 120.5, about: "")]
    await play(hush(1) + name + hush(1.3)); _ = await wait(8) { self.ear.state == .listen }
    ear.opened = []; await play(hush(0.4) + words + words + words + words + words + hush(1.2)); _ = await wait(15) { !self.ear.opened.isEmpty }
    check(ear.opened.first == "waze://?ll=24.000000,120.500000&navigate=yes", "his own place goes first: " + (ear.opened.first ?? "nothing")); Spot.all = []
    check(ear.trip?.latitude == 24, "knows where Waze was sent")
    ear.opened = []; ear.cable = true; await ear.leaving(at: CLLocationCoordinate2D(latitude: 24.2, longitude: 120.6))
    check(ear.opened == ["waze://?ll=24.200000,120.600000&navigate=yes", "bye"] && !ear.on, "out of the car: Waze ended, then closed: " + ear.opened.joined(separator: " "))
    ear.opened = []; ear.cable = true; ear.trip = CLLocationCoordinate2D(latitude: 24.2, longitude: 120.601); await ear.leaving(at: CLLocationCoordinate2D(latitude: 24.2, longitude: 120.6))
    check(ear.opened == ["bye"], "already there: Waze left alone")
    ear.opened = []; ear.cable = false; ear.trip = CLLocationCoordinate2D(latitude: 24, longitude: 120); await ear.leaving(at: CLLocationCoordinate2D(latitude: 24.2, longitude: 120.6))
    check(ear.opened.isEmpty, "a headset taken off does not close the app")
    say(bad == 0 ? "PASS" : "FAIL \(bad)"); exit(bad == 0 ? 0 : 1)
  }
}
