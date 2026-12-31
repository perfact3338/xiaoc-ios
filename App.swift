import SwiftUI

@main
struct XiaoCApp: App {
  @StateObject private var ear = SelfTest.on ? SelfTest.shared.ear : Ear()
  @Environment(\.scenePhase) private var phase
  init() { if SelfTest.on { SelfTest.shared.run() } }
  var body: some Scene {
    WindowGroup { Home().environmentObject(ear).preferredColorScheme(.dark) }
      .onChange(of: phase) { p in if p == .active && ear.auto && ear.hasKey && !ear.on && !SelfTest.on { ear.start() } }
  }
}

struct Setup: View {
  @EnvironmentObject var ear: Ear
  @Environment(\.dismiss) private var dismiss
  @State private var key = ""
  @State private var spots = Spot.all
  @State private var spotName = ""
  @State private var spotWhere = ""
  @State private var told = ""
  @State private var busy = false
  /// looks the place up and shows what was found, so a wrong one is noticed here and not on the road
  private func keep(here: Bool) {
    let name = Spot.clean(spotName), q = spotWhere; busy = true; told = "找一下…"
    Task { @MainActor in
      defer { busy = false }
      let c = here ? await ear.places.now() : await ear.places.find(q)
      guard let c else { told = here ? "抓不到現在位置，看一下有沒有允許定位。" : "找不到，地址寫完整一點，例如 台中市西屯區台灣大道三段99號。"; return }
      let a = await ear.places.about(c)
      spots.removeAll { $0.name == name }; spots.append(Spot(name: name, lat: c.latitude, lon: c.longitude, about: a.isEmpty ? q : a)); Spot.all = spots
      told = "存好「\(name)」：\(a.isEmpty ? q : a)。不對的話往左滑刪掉重存。"; spotName = ""; spotWhere = ""
    }
  }
  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("中繼站網址", text: $ear.relay).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
          SecureField(ear.hasKey ? "通關密碼已存好，要換再填" : "通關密碼", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
          Button("存起來") { if !key.isEmpty { ear.saveKey(key); key = "" } else { ear.fetchLines() } }.disabled(ear.relay.isEmpty || (key.isEmpty && !ear.hasKey))
        } header: { Text("連到小c") } footer: { Text("跟手機網頁版設定裡填的一樣。密碼只存在這支手機的鑰匙圈。") }
        Section {
          Picker("導航用", selection: $ear.maps) { Text("Waze").tag("waze"); Text("Google 地圖").tag("google") }
          Toggle("導航完歌停了就接著放", isOn: $ear.resume)
          Toggle("開完自動跳回小c", isOn: $ear.hop)
          if ear.hop { TextField("捷徑名稱", text: $ear.hopName).autocorrectionDisabled() }
          DisclosureGroup("第一次要先做這個捷徑") {
            Text("1. 打開「捷徑」App，按右上角 ＋，名稱改成「\(ear.hopName)」。\n2. 加入「打開 URL」，網址欄位選「捷徑輸入」。\n3. 加入「等待」，改成 8 秒。\n4. 加入「打開 App」，選「小c」。\n5. 回到這裡打開上面的開關，按「試一次」。iPhone 問要不要允許，選「永遠允許」。").font(.footnote)
          }
          Button("試一次") { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { ear.go(ear.maps == "waze" ? "waze://" : "https://www.google.com/maps") } }
        } header: { Text("導航和音樂") } footer: { Text("畫面停在小c時，她才開得了導航和 YouTube。Waze 改地址不用按，Google 地圖要。") }
        Section {
          ForEach(spots) { s in VStack(alignment: .leading, spacing: 2) { Text(s.name); Text(s.about).font(.footnote).foregroundStyle(.secondary) } }
            .onDelete { spots.remove(atOffsets: $0); Spot.all = spots }
          TextField("怎麼叫它，例如 家、分隊", text: $spotName)
          TextField("地址或店名（用現在位置就不用填）", text: $spotWhere)
          Button("找到並存起來") { keep(here: false) }.disabled(busy || Spot.clean(spotName).isEmpty || spotWhere.isEmpty)
          Button("把我現在的位置存起來") { keep(here: true) }.disabled(busy || Spot.clean(spotName).isEmpty)
          if !told.isEmpty { Text(told).font(.footnote) }
        } header: { Text("常去的地方") } footer: { Text("存了就能說「回家」「帶我去分隊」。往左滑可以刪。地址只存在這支手機，她只知道名字。") }
        Section {
          Toggle("打開 App 就開始聽", isOn: $ear.auto)
          Toggle("下車就自動關掉小c", isOn: $ear.leave)
          if ear.leave { Toggle("順便讓 Waze 結束導航（試驗）", isOn: $ear.endmap) }
          Toggle("在車上螢幕不要自動關", isOn: $ear.bright).onChange(of: ear.bright) { _ in ear.awake() }
        } header: { Text("車上") } footer: { Text("拔線後大約 8 到 15 秒關掉。Waze 要畫面停在小c、手機沒鎖才幫得上忙。") }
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
