import Combine
import SwiftUI
import WebKit

/// The page that draws her: moves, mouth, speech bubbles. It gets what she says and hears; it never makes a sound itself.
final class Show: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKURLSchemeHandler {
  private(set) var ready = false, all = false, failed = ""
  var onTap: ((String) -> Void)?
  var refresh: (() -> Void)?
  lazy var web: WKWebView = {
    let c = WKWebViewConfiguration()
    c.setURLSchemeHandler(self, forURLScheme: "xc")
    c.allowsInlineMediaPlayback = true; c.mediaTypesRequiringUserActionForPlayback = []; c.allowsAirPlayForMediaPlayback = false; c.allowsPictureInPictureMediaPlayback = false
    c.userContentController.add(self, name: "xc")
    let w = WKWebView(frame: .zero, configuration: c)
    w.isOpaque = false; w.backgroundColor = UIColor(red: 0.08, green: 0.115, blue: 0.19, alpha: 1)
    w.scrollView.isScrollEnabled = false; w.scrollView.contentInsetAdjustmentBehavior = .never; w.navigationDelegate = self
    w.load(URLRequest(url: URL(string: "xc://stage/index.html")!))
    return w
  }()

  func run(_ js: String) { if ready && UIApplication.shared.applicationState != .background { web.evaluateJavaScript(js + ";0") { _, _ in } } }
  static func q(_ s: String) -> String { (try? JSONEncoder().encode(s)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\"" }
  func begin(_ mood: String) { run("XC.begin(\(Self.q(mood)))") }
  func text(_ t: String) { run("XC.text(\(Self.q(t)))") }
  func sound(_ d: Data) { run("XC.sound('\(d.base64EncodedString())')") }
  func end() { run("XC.end()") }

  func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
    guard let s = m.body as? String else { return }
    if s == "ready" { ready = true; refresh?() } else if s == "all" { all = true } else if s.hasPrefix("fail") { failed = s } else { onTap?(s) }
  }
  func webViewWebContentProcessDidTerminate(_ w: WKWebView) { ready = false; w.reload() }

  // the page and her films come out of the app itself
  func webView(_ w: WKWebView, start t: WKURLSchemeTask) {
    guard let u = t.request.url, let base = Bundle.main.url(forResource: "stage", withExtension: nil), !u.path.contains(".."), let d = try? Data(contentsOf: base.appendingPathComponent(u.path), options: .mappedIfSafe) else { return t.didFailWithError(URLError(.fileDoesNotExist)) }
    let type = ["html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8", "mp4": "video/mp4", "webp": "image/webp", "png": "image/png"][u.pathExtension] ?? "application/octet-stream"
    t.didReceive(HTTPURLResponse(url: u, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type, "Content-Length": "\(d.count)", "Access-Control-Allow-Origin": "*"])!)
    t.didReceive(d); t.didFinish()
  }
  func webView(_ w: WKWebView, stop t: WKURLSchemeTask) {}
}

struct Stage: UIViewRepresentable {
  let show: Show
  func makeUIView(context: Context) -> WKWebView { show.web }
  func updateUIView(_ v: WKWebView, context: Context) {}
}

struct Home: View {
  @EnvironmentObject var ear: Ear
  @Environment(\.scenePhase) private var phase
  @State private var setup = false
  var body: some View {
    Stage(show: ear.show).ignoresSafeArea()
      .onAppear {
        ear.show.onTap = { s in
          if s == "set" { setup = true } else if !ear.hasKey || ear.relay.isEmpty { setup = true } else if s == "toggle" { ear.toggle() } else { ear.tapped() }
        }
        ear.show.refresh = { state(ear.state, ear.note) }
      }
      .onReceive(ear.$state.combineLatest(ear.$note)) { state($0, $1) }
      .onReceive(ear.$he.removeDuplicates()) { ear.show.run("XC.he(\(Show.q($0)))") }
      .onReceive(ear.$she.removeDuplicates()) { if !$0.isEmpty { ear.show.run("XC.she(\(Show.q($0)))") } }
      .onReceive(ear.$level) { ear.show.run("XC.level(\($0))") }
      .onChange(of: phase) { p in if p == .active { state(ear.state, ear.note) } }
      .sheet(isPresented: $setup) { Setup().environmentObject(ear) }
  }
  private func state(_ s: Ear.State, _ note: String) {
    let k: String; switch s { case .off: k = "off"; case .rest: k = "rest"; case .listen: k = "listen"; case .think: k = "think"; case .talk: k = "talk" }
    ear.show.run("XC.state('\(k)',\(Show.q(!ear.hasKey || ear.relay.isEmpty ? "點我填中繼站和通關密碼" : note)))")
  }
}
