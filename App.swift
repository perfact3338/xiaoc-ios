import AVFoundation
import SwiftUI

@main
struct XiaoCApp: App {
  init() { if ProcessInfo.processInfo.environment["SELFTEST"] != nil { selfTest() } }
  var body: some Scene { WindowGroup { Home() } }
}

/// Used only when the app is built: plays two made-up recordings through the name spotter.
func selfTest() {
  let say = { (s: String) in FileHandle.standardError.write(Data(("SELFTEST " + s + "\n").utf8)) }
  guard let k = Spotter(loose: false) else { say("no model"); exit(2) }
  func run(_ path: String) -> Bool? {
    guard let d = FileManager.default.contents(atPath: path) else { return nil }
    var x = [Float](repeating: 0, count: 8000)
    d.dropFirst(44).withUnsafeBytes { p in for i in 0..<(p.count / 2) { x.append(Float(Int16(littleEndian: p.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32768) } }
    x += [Float](repeating: 0, count: 12000)
    var hit = false, i = 0
    while i < x.count { hit = k.feed(Array(x[i..<min(i + 1600, x.count)])) || hit; i += 1600 }
    return hit
  }
  let e = ProcessInfo.processInfo.environment
  let a = run(e["YES"] ?? ""), b = run(e["NO"] ?? "")
  say("name \(String(describing: a)) other \(String(describing: b))")
  say(a == true && b == false ? "PASS" : "FAIL"); exit(a == true && b == false ? 0 : 1)
}

struct Home: View {
  @StateObject private var ear = Ear()
  var body: some View {
    NavigationStack {
      List {
        Section {
          VStack(spacing: 14) {
            Text("\(ear.count)").font(.system(size: 64, weight: .bold, design: .rounded)).monospacedDigit()
            Text("聽到「小C」的次數").foregroundStyle(.secondary)
            ProgressView(value: Double(min(1, ear.level.squareRoot() * 2.2))).tint(.orange)
            Text(ear.note)
            Button { ear.toggle() } label: { Text(ear.on ? "停止" : "開始聽").font(.title3.bold()).frame(maxWidth: .infinity).padding(.vertical, 6) }
              .buttonStyle(.borderedProminent).tint(ear.on ? .gray : .orange)
          }.padding(.vertical, 8).frame(maxWidth: .infinity)
        }
        Section {
          Toggle("比較容易叫到", isOn: $ear.loose)
          Toggle("只用手機的麥克風", isOn: $ear.phoneMic)
          Toggle("聽到時不出聲，只記次數", isOn: $ear.quiet)
        } header: { Text("設定") } footer: { Text("改了要停止再開始。車上音樂變悶或變小聲時，打開「只用手機的麥克風」。") }.disabled(ear.on)
        Section {
          Text(ear.route).font(.footnote)
          ForEach(Array(ear.lines.suffix(40).reversed().enumerated()), id: \.offset) { Text($0.element).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text("紀錄") }
      }
      .navigationTitle("小c測試")
      .toolbar { ShareLink(item: ear.logFile) { Label("傳紀錄", systemImage: "square.and.arrow.up") } }
    }
  }
}
