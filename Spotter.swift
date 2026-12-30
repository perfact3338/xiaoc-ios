import Foundation
import SherpaOnnx

/// Finds "小C" in a running stream of 16 kHz sound, entirely on the phone.
final class Spotter {
  private let kws: SherpaOnnxKeywordSpotterWrapper

  init?(loose: Bool) {
    guard let dir = Bundle.main.url(forResource: "ear", withExtension: nil) else { return nil }
    let file = { (n: String) in dir.appendingPathComponent(n).path }
    for n in ["enc.onnx", "dec.onnx", "join.onnx", "tokens.txt"] where !FileManager.default.fileExists(atPath: file(n)) { return nil }
    var lines: [String] = []
    for x in ["iǎo", "iáo", "iào"] { for c in ["S IY1", "x ī", "s ī", "x ì", "x í"] { lines.append("x \(x) \(c) @小c") } }
    let words = lines.joined(separator: "\n") + "\n"
    let made: SherpaOnnxKeywordSpotterWrapper? = autoreleasepool {
      var config = sherpaOnnxKeywordSpotterConfig(
        featConfig: sherpaOnnxFeatureConfig(sampleRate: 16000, featureDim: 80),
        modelConfig: sherpaOnnxOnlineModelConfig(
          tokens: file("tokens.txt"),
          transducer: sherpaOnnxOnlineTransducerModelConfig(encoder: file("enc.onnx"), decoder: file("dec.onnx"), joiner: file("join.onnx")),
          numThreads: 1),
        keywordsFile: "",
        maxActivePaths: 4,
        numTrailingBlanks: 1,
        keywordsScore: loose ? 1.5 : 1.0,
        keywordsThreshold: loose ? 0.15 : 0.25,
        keywordsBuf: words,
        keywordsBufSize: words.utf8.count)
      let k = SherpaOnnxKeywordSpotterWrapper(config: &config)
      return k.spotter == nil ? nil : k
    }
    guard let made else { return nil }
    kws = made
  }

  /// true when the name was just completed
  func feed(_ x: [Float]) -> Bool {
    kws.acceptWaveform(samples: x)
    var hit = false
    while kws.isReady() {
      kws.decode()
      if !kws.getResult().keyword.isEmpty { hit = true; kws.reset() }
    }
    return hit
  }
}
