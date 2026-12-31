import CoreLocation
import MapKit

/// Turns what he said into one exact spot, so the navigation app never has to ask which one he means.
final class Places: NSObject, CLLocationManagerDelegate {
  private let gps = CLLocationManager()
  private var here: CLLocation?
  override init() { super.init(); gps.delegate = self; gps.desiredAccuracy = kCLLocationAccuracyHundredMeters }
  func ask() { if gps.authorizationStatus == .notDetermined { gps.requestWhenInUseAuthorization() } else { look() } }
  func look() { if [.authorizedWhenInUse, .authorizedAlways].contains(gps.authorizationStatus) { gps.requestLocation() } }
  func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) { here = l.last }
  func locationManager(_ m: CLLocationManager, didFailWithError e: Error) {}
  func locationManagerDidChangeAuthorization(_ m: CLLocationManager) { look() }

  static func inTaiwan(_ c: CLLocationCoordinate2D) -> Bool { (21.8...26.5).contains(c.latitude) && (118.0...122.2).contains(c.longitude) }
  static func km(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double { CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)) / 1000 }
  /// middle of every county and city, and how far it reaches
  private static let cities: [(String, Double, Double, Double)] = [
    ("台北", 25.05, 121.54, 25), ("新北", 25.01, 121.55, 55), ("基隆", 25.13, 121.74, 18), ("桃園", 24.95, 121.25, 45), ("新竹", 24.77, 121.05, 45), ("苗栗", 24.52, 120.90, 45),
    ("台中", 24.18, 120.72, 60), ("彰化", 23.98, 120.48, 40), ("南投", 23.88, 120.90, 65), ("雲林", 23.71, 120.40, 45), ("嘉義", 23.47, 120.50, 55), ("台南", 23.10, 120.28, 50),
    ("高雄", 22.75, 120.42, 80), ("屏東", 22.45, 120.62, 75), ("宜蘭", 24.62, 121.70, 50), ("花蓮", 23.80, 121.45, 90), ("台東", 22.90, 121.10, 95), ("澎湖", 23.57, 119.58, 45), ("金門", 24.44, 118.35, 30), ("馬祖", 26.16, 119.95, 45)]
  static func city(_ s: String) -> (at: CLLocationCoordinate2D, reach: Double)? {
    let t = s.replacingOccurrences(of: "臺", with: "台")
    return cities.compactMap { c in t.range(of: c.0).map { ($0.lowerBound, c) } }.min { $0.0 < $1.0 }.map { (CLLocationCoordinate2D(latitude: $0.1.1, longitude: $0.1.2), $0.1.3) }
  }
  /// places the map does not find by the name people use
  private static let known: [(String, String, Double, Double)] = [
    ("高鐵", "南港", 25.0522, 121.6070), ("高鐵", "台北", 25.0478, 121.5170), ("高鐵", "板橋", 25.0143, 121.4640), ("高鐵", "桃園", 25.0130, 121.2149), ("高鐵", "新竹", 24.8081, 121.0404), ("高鐵", "苗栗", 24.6056, 120.8253),
    ("高鐵", "台中", 24.1120, 120.6160), ("高鐵", "彰化", 23.8744, 120.5747), ("高鐵", "雲林", 23.7363, 120.4165), ("高鐵", "嘉義", 23.4596, 120.3231), ("高鐵", "台南", 22.9249, 120.2857), ("高鐵", "左營", 22.6874, 120.3076),
    ("航廈", "一", 25.0806, 121.2386), ("航廈", "二", 25.0768, 121.2321)]
  /// only used when the map has no answer. true: a railway station
  private static let spare: [(String, Bool, Double, Double)] = [("花蓮", true, 23.9930, 121.6011), ("宜蘭", true, 24.7546, 121.7581), ("羅東", true, 24.6779, 121.7746), ("台東", true, 22.7937, 121.1232), ("基隆", true, 25.1317, 121.7393), ("基隆廟口", false, 25.1283, 121.7430)]
  static func byName(_ q: String) -> CLLocationCoordinate2D? {
    let hsr = q.range(of: "^(台灣)?高鐵.{0,3}站?$|^.{2}高鐵站?$|^高鐵.{2}站$", options: .regularExpression) != nil
    let air = q.range(of: "^(桃園|桃機|台灣桃園).{0,6}(第?[一二12])航(廈|站)$", options: .regularExpression) != nil
    guard hsr || air else { return nil }
    let t = air ? q.replacingOccurrences(of: "1", with: "一").replacingOccurrences(of: "2", with: "二") : q
    return known.first { (air ? $0.0 == "航廈" : $0.0 == "高鐵") && t.contains($0.1) }.map { CLLocationCoordinate2D(latitude: $0.2, longitude: $0.3) }
  }
  static func plain(_ s: String) -> String { s.replacingOccurrences(of: "臺", with: "台").filter { $0.isLetter || $0.isNumber }.lowercased() }
  /// how well a place fits what he said; under zero is not the same place at all
  static func fit(_ name: String, _ q: String, transit: Bool) -> Double {
    let a = plain(name), b = plain(q); if a.isEmpty || b.isEmpty { return -1 }
    let station = b.hasSuffix("站"), bus = transit && station ? 25.0 : 0
    if a == b { return 100 + bus }
    if station && (a.replacingOccurrences(of: "火車站", with: "車站") == b.replacingOccurrences(of: "火車站", with: "車站") || a == String(b.dropLast(2)) + "站" || a == String(b.dropLast(2)) || a + "車站" == b) { return 90 + bus }
    if a.contains(b) { return 70 - Double(min(30, (a.count - b.count) * 2)) + bus }
    if a.count >= 3 && b.contains(a) { return 45 - Double(min(30, (b.count - a.count) * 3)) + bus }
    if station { return -1 }
    let short = cities.reduce(b) { $0.hasPrefix($1.0) ? String($0.dropFirst($1.0.count)) : $0 }        // "基隆長庚醫院" is on the map as "長庚醫院 基隆院區"
    let hit = Double(Set(short).intersection(Set(a)).count) / Double(max(1, Set(short).count))
    return hit >= 0.99 && short.count >= 2 ? 35 : hit >= 0.75 && short.count >= 4 ? 15 : -1
  }

  static func apart(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double { CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)) }
  /// the address of a spot, to show him what was found
  func about(_ c: CLLocationCoordinate2D) async -> String {
    guard let p = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: c.latitude, longitude: c.longitude), preferredLocale: Locale(identifier: "zh_TW")).first else { return "" }
    var out = ""; for x in [p.subAdministrativeArea ?? p.administrativeArea, p.locality, p.thoroughfare, p.subThoroughfare] { if let x, !out.contains(x) { out += x } }
    return out.isEmpty ? (p.name ?? "") : out
  }
  /// where he is right now, asked afresh
  @MainActor func now() async -> CLLocationCoordinate2D? {
    let old = here; gps.desiredAccuracy = kCLLocationAccuracyNearestTenMeters; defer { gps.desiredAccuracy = kCLLocationAccuracyHundredMeters }; look()
    for _ in 0..<40 { if let h = here, h !== old, h.horizontalAccuracy < 60 { return h.coordinate }; try? await Task.sleep(nanoseconds: 200_000_000) }
    return here.flatMap { Date().timeIntervalSince($0.timestamp) < 60 ? $0.coordinate : nil }
  }

  var notes: ((String) -> Void)?                                  // only for the test
  /// what: the place. area: the county or city she thinks it is in
  @MainActor func find(_ what: String, _ area: String = "") async -> CLLocationCoordinate2D? {
    var q = what.replacingOccurrences(of: "臺", with: "台").trimmingCharacters(in: .whitespacesAndNewlines)
    for w in ["離我最近的", "最近的", "附近的", "導航到", "帶我去"] where q.hasPrefix(w) && q.count > w.count + 1 { q.removeFirst(w.count) }
    let town = Self.city(q) ?? Self.city(area), near = here.map(\.coordinate).flatMap { Self.inTaiwan($0) ? $0 : nil }
    let ok = { (c: CLLocationCoordinate2D) in Self.inTaiwan(c) && (town.map { Self.km($0.at, c) < $0.reach } ?? true) }
    if let c = Self.byName(q) { return c }
    if let n = q.range(of: "[0-9０-９之-]+號", options: .regularExpression) {                                   // a full address: street and number have to be the ones he said
      let number = String(q[n]).applyingTransform(.fullwidthToHalfwidth, reverse: false)?.filter { $0.isNumber } ?? "", full = Self.city(q) == nil ? area + q : q
      var all: [CLPlacemark] = []
      if let m = try? await CLGeocoder().geocodeAddressString(full, in: town.map { CLCircularRegion(center: $0.at, radius: $0.reach * 1000, identifier: "a") }, preferredLocale: Locale(identifier: "zh_TW")) { all += m }
      for t in [full, "台灣" + full] {
        let s = MKLocalSearch.Request(); s.naturalLanguageQuery = t; s.resultTypes = .address
        if let town { s.region = MKCoordinateRegion(center: town.at, latitudinalMeters: town.reach * 2000, longitudinalMeters: town.reach * 2000) }
        if let r = try? await MKLocalSearch(request: s).start() { all += r.mapItems.map(\.placemark) }
      }
      var street: CLLocationCoordinate2D?
      for p in all {
        guard let c = p.location?.coordinate else { continue }
        let road = (p.thoroughfare ?? "").replacingOccurrences(of: "臺", with: "台"), no = (p.subThoroughfare ?? "").filter { $0.isNumber }
        notes?(String(format: "  %@ %@ %@ | %.4f,%.4f %@", p.locality ?? "?", road, no, c.latitude, c.longitude, ok(c) ? "" : "x"))
        guard ok(c), !road.isEmpty, q.contains(road) else { continue }
        if no == number && (!q.contains("巷") || road.contains("巷") || (p.name ?? "").contains("巷")) { return c }
        street = street ?? c
      }
      if let street { return street }
    }
    var best: (Double, CLLocationCoordinate2D)?
    var tries: [(String, CLLocationCoordinate2D, Double)] = []
    if let town { tries.append((q, town.at, town.reach)) } else { if let near { tries.append((q, near, 25)) }; tries.append((q, CLLocationCoordinate2D(latitude: 23.75, longitude: 120.95), 200)) }
    if q.hasSuffix("車站") && !q.hasSuffix("火車站"), let t = town { tries.append((String(q.dropLast(2)) + "火車站", t.at, t.reach)); tries.append((String(q.dropLast(2)) + "站", t.at, t.reach)) }
    for (text, at, reach) in tries {
      let s = MKLocalSearch.Request(); s.naturalLanguageQuery = text; s.resultTypes = [.pointOfInterest, .address]
      s.region = MKCoordinateRegion(center: at, latitudinalMeters: reach * 2000, longitudinalMeters: reach * 2000)
      guard let items = try? await MKLocalSearch(request: s).start().mapItems else { notes?("  no answer for " + text); continue }
      for (i, m) in items.prefix(15).enumerated() {
        let c = m.placemark.coordinate, f = Self.fit(m.name ?? "", q, transit: m.pointOfInterestCategory == .publicTransport)
        let score = f - Double(i) - (town == nil ? near.map { min(30, Self.km($0, c) / 4) } ?? 0 : 0)
        if i < 6 { notes?(String(format: "  %@ | %.4f,%.4f | %.0f %@", m.name ?? "?", c.latitude, c.longitude, score, ok(c) ? "" : "x")) }
        if f >= 0 && ok(c) && score > (best?.0 ?? -100) { best = (score, c) }
      }
    }
    if let best { return best.1 }
    for (name, station, lat, lon) in Self.spare where station ? [name + "車站", name + "火車站", name + "站"].contains(q) : q.contains(name) { return CLLocationCoordinate2D(latitude: lat, longitude: lon) }
    return nil
  }
  static func waze(_ c: CLLocationCoordinate2D) -> String { String(format: "waze://?ll=%.6f,%.6f&navigate=yes", c.latitude, c.longitude) }
}

/// A place he goes to often. Only its name is told to her; where it is stays on this phone.
struct Spot: Codable, Equatable, Identifiable {
  let name: String, lat: Double, lon: Double, about: String
  var id: String { name }
  var at: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
  static var all: [Spot] {
    get { UserDefaults.standard.data(forKey: "spots").flatMap { try? JSONDecoder().decode([Spot].self, from: $0) } ?? [] }
    set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "spots") }
  }
  static func clean(_ s: String) -> String { String(Places.plain(s).prefix(12)) }
  static func match(_ said: String, _ list: [Spot]) -> Spot? {
    var t = Places.plain(said)
    if let s = list.first(where: { clean($0.name) == t }) { return s }
    for w in ["回到", "回", "去", "到", "我們", "我的", "我"] where t.hasPrefix(w) && t.count > w.count { t.removeFirst(w.count) }
    if ["家", "家裡", "家里"].contains(t) { t = "家" }
    return list.first { let n = clean($0.name); return n == t || (t == "家" && ["我家", "家裡"].contains(n)) || n == "我" + t }
  }
}

/// The song she started last, to carry on with it when opening the map has silenced it.
struct Song {
  let url: String
  var from: Date                                                  // when its first second was heard
  /// where it is now. After a few minutes it is no longer known which song is on: then it starts again from the top
  func second(_ now: Date) -> Int { let s = Int(now.timeIntervalSince(from)); return s > 8 && s < 200 ? s : 0 }
  /// the same link a second time has to look new, or YouTube keeps it paused
  static func fresh(_ url: String, _ n: Int) -> String { n > 0 && url.contains("watch?v=") ? url + "&t=\((n - 1) % 2 + 1)s" : url }
  func link(_ s: Int) -> String { s > 0 && url.contains("watch?v=") ? url + "&t=\(s)s" : url }
}
