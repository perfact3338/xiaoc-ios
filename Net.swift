import Foundation
import Security

/// The password for his own relay, kept in the phone's keychain and readable while the phone is locked.
enum Key {
  private static let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "xiaoc", kSecAttrAccount as String: "relay"]
  static var forTest: String?                      // the unsigned build in the simulator has no keychain
  static func get() -> String {
    if let forTest { return forTest }
    var q = base; q[kSecReturnData as String] = true
    var o: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &o) == errSecSuccess, let d = o as? Data else { return "" }
    return String(decoding: d, as: UTF8.self)
  }
  @discardableResult static func set(_ s: String) -> Bool {
    SecItemDelete(base as CFDictionary)
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines); if t.isEmpty { return true }
    var q = base; q[kSecValueData as String] = Data(t.utf8); q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
  }
}

/// Splits the relay's answer into its pieces: 1 byte kind, 4 bytes length (little endian), then the content.
struct Frames {
  private var buf = Data()
  mutating func add(_ d: Data) -> [(kind: Character, body: Data)] {
    buf.append(d)
    var out: [(kind: Character, body: Data)] = []
    while buf.count >= 5 {
      let b = [UInt8](buf.prefix(5)), n = Int(b[1]) | Int(b[2]) << 8 | Int(b[3]) << 16 | Int(b[4]) << 24
      guard n >= 0, buf.count - 5 >= n else { break }
      out.append((Character(UnicodeScalar(b[0])), Data(buf.dropFirst(5).prefix(n))))
      buf = Data(buf.dropFirst(5 + n))
    }
    return out
  }
}

/// What is sent: 4 bytes length, the settings as JSON, then the recording.
func pack(_ o: [String: Any], _ pcm: Data = Data()) -> Data {
  var o = o; o["img"] = 0
  let j = (try? JSONSerialization.data(withJSONObject: o)) ?? Data("{}".utf8)
  var n = UInt32(j.count).littleEndian
  var d = Data(bytes: &n, count: 4); d.append(j); d.append(pcm)
  return d
}

func pcm16(_ x: [Float]) -> Data {
  var d = Data(capacity: x.count * 2)
  for v in x { var i = Int16(max(-32767, min(32767, v * 32767))).littleEndian; withUnsafeBytes(of: &i) { d.append(contentsOf: $0) } }
  return d
}

/// One question to the relay. Everything is reported on the main thread, in order.
final class Ask: NSObject, URLSessionDataDelegate {
  var onHead: ((Int, HTTPURLResponse) -> Void)?
  var onFrame: ((Character, Data) -> Void)?
  var onEnd: ((String?) -> Void)?
  private var frames = Frames(), good = false, over = false
  private lazy var session: URLSession = {
    let c = URLSessionConfiguration.ephemeral
    c.timeoutIntervalForRequest = 25; c.timeoutIntervalForResource = 90; c.waitsForConnectivity = false
    return URLSession(configuration: c, delegate: self, delegateQueue: .main)
  }()

  static func request(_ relay: String, _ body: Data) -> URLRequest? {
    var a = relay.trimmingCharacters(in: .whitespacesAndNewlines); while a.hasSuffix("/") { a.removeLast() }
    if !a.contains("://") { a = "https://" + a }
    guard let u = URL(string: a + "/desk"), u.scheme == "https" || u.host == "127.0.0.1" else { return nil }
    var r = URLRequest(url: u); r.httpMethod = "POST"; r.httpBody = body
    r.setValue(Key.get(), forHTTPHeaderField: "X-Device-Key"); r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
    return r
  }

  func go(_ relay: String, _ body: Data) {
    guard let r = Ask.request(relay, body) else { DispatchQueue.main.async { self.finish("網址不對") }; return }
    session.dataTask(with: r).resume(); session.finishTasksAndInvalidate()
  }
  func cancel() { over = true; onHead = nil; onFrame = nil; onEnd = nil; session.invalidateAndCancel() }
  private func finish(_ why: String?) { if over { return }; over = true; let f = onEnd; onHead = nil; onFrame = nil; onEnd = nil; f?(why) }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
    guard let h = response as? HTTPURLResponse, !over else { return completionHandler(.cancel) }
    good = h.statusCode == 200; onHead?(h.statusCode, h); completionHandler(over ? .cancel : .allow)
  }
  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    guard good else { return }
    for f in frames.add(data) { if over { return }; onFrame?(f.kind, f.body) }
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) { finish(error.map { ($0 as NSError).localizedDescription }) }
}

func header(_ h: HTTPURLResponse, _ k: String) -> String { (h.value(forHTTPHeaderField: k) ?? "").removingPercentEncoding ?? "" }

/// "好了", "先這樣", "不用了": the whole sentence has to be about stopping.
func wantsStop(_ s: String) -> Bool {
  if s.contains("?") || s.contains("？") { return false }
  let t = s.lowercased().filter { !" ,，。.、!！~～…\n".contains($0) }
  guard !t.isEmpty, t.count <= 14 else { return false }
  let core = "好了|可以了|先這樣|這樣就好|就這樣|停下來|停止|停|不用了|別說了?|不要再?說了?|沒事了|安靜|閉嘴"
  return t.range(of: "^(?:\(core)|好|嗯|喔|哦|欸|那|啊|啦|了|吧|謝謝你?|ok|可以|就|先|沒事|小[c西希吸溪])+$", options: .regularExpression) != nil && t.range(of: core, options: .regularExpression) != nil
}
