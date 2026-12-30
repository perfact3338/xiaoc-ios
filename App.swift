import SwiftUI

@main
struct XiaoCApp: App {
  @StateObject private var ear = Ear()
  @Environment(\.scenePhase) private var phase
  init() { if ProcessInfo.processInfo.environment["SELFTEST"] != nil { SelfTest.shared.run() } }
  var body: some Scene {
    WindowGroup { Home().environmentObject(ear).preferredColorScheme(.light) }
      .onChange(of: phase) { p in if p == .active && ear.auto && ear.hasKey && !ear.on && ProcessInfo.processInfo.environment["SELFTEST"] == nil { ear.start() } }
  }
}

private let ink = Color(red: 0.24, green: 0.17, blue: 0.13), warm = Color(red: 0.93, green: 0.45, blue: 0.18), paper = Color(red: 1, green: 0.925, blue: 0.84)

struct Home: View {
  @EnvironmentObject var ear: Ear
  @State private var setup = false
  @Environment(\.accessibilityReduceMotion) private var still
  var body: some View {
    ZStack {
      paper.ignoresSafeArea()
      VStack(spacing: 0) {
        HStack { Spacer(); Button { setup = true } label: { Image(systemName: "gearshape.fill").font(.title2).foregroundStyle(ink.opacity(0.55)).padding(12) }.accessibilityLabel("設定") }
        Spacer(minLength: 0)
        Button { ear.tapped() } label: {
          Image("xiaoc").resizable().scaledToFit().clipShape(Circle())
            .overlay(Circle().stroke(ring, lineWidth: 7))
            .scaleEffect(still ? 1 : 1 + CGFloat(min(0.06, ear.state == .listen ? ear.level * 0.6 : 0))).animation(.easeOut(duration: 0.15), value: ear.level)
        }.buttonStyle(.plain).frame(maxWidth: 270).accessibilityLabel(ear.state == .off ? "開始聽" : "跟小c說話")
        Text(ear.note).font(.title3.weight(.semibold)).foregroundStyle(ink).padding(.top, 22).multilineTextAlignment(.center)
        VStack(spacing: 10) {
          if !ear.he.isEmpty { Text(ear.he).foregroundStyle(ink.opacity(0.6)) }
          if !ear.she.isEmpty { Text(ear.she).font(.title3).foregroundStyle(ink) }
        }.multilineTextAlignment(.center).padding(.top, 14).frame(minHeight: 110, alignment: .top)
        Spacer(minLength: 0)
        if !ear.hasKey || ear.relay.isEmpty {
          Button { setup = true } label: { Text("先填中繼站和通關密碼").frame(maxWidth: .infinity).padding(.vertical, 6) }.buttonStyle(.borderedProminent).tint(warm)
        } else {
          Button { ear.toggle() } label: { Text(ear.on ? "關掉麥克風" : "開始聽").frame(maxWidth: .infinity).padding(.vertical, 6) }.buttonStyle(.borderedProminent).tint(ear.on ? ink.opacity(0.45) : warm)
        }
      }.font(.body).padding(.horizontal, 24).padding(.bottom, 16)
    }.sheet(isPresented: $setup) { Setup().environmentObject(ear) }
  }
  private var ring: Color { switch ear.state { case .off: return ink.opacity(0.15); case .rest: return warm.opacity(0.35); case .listen: return .green; case .think: return .yellow; case .talk: return warm } }
}

struct Setup: View {
  @EnvironmentObject var ear: Ear
  @Environment(\.dismiss) private var dismiss
  @State private var key = ""
  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("中繼站網址", text: $ear.relay).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
          SecureField(ear.hasKey ? "通關密碼已存好，要換再填" : "通關密碼", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
          Button("存起來") { if !key.isEmpty { ear.saveKey(key); key = "" } else { ear.fetchLines() } }.disabled(ear.relay.isEmpty || (key.isEmpty && !ear.hasKey))
        } header: { Text("連到小c") } footer: { Text("跟手機網頁版設定裡填的一樣。密碼只存在這支手機的鑰匙圈。") }
        Section {
          Toggle("打開 App 就開始聽", isOn: $ear.auto)
          Toggle("離開車子就自動關麥克風", isOn: $ear.leave)
          Toggle("聊天時把音樂變小聲", isOn: $ear.duck)
        } header: { Text("車上") }
        Section {
          Toggle("比較容易叫到", isOn: $ear.loose)
          Toggle("只用手機的麥克風", isOn: $ear.phoneMic)
        } header: { Text("收音") } footer: { Text("這兩個改了要關掉麥克風再重開。") }
        Section {
          Text(ear.route).font(.footnote)
          ForEach(Array(ear.lines.suffix(40).reversed().enumerated()), id: \.offset) { Text($0.element).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text("紀錄") } footer: { Text("只記時間和有沒有連上，不記你們說了什麼。") }
      }
      .navigationTitle("設定").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { ShareLink(item: ear.logFile) { Label("傳紀錄", systemImage: "square.and.arrow.up") } }
        ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
      }
    }
  }
}
