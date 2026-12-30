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

  static let taiwan = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 23.75, longitude: 120.95), span: MKCoordinateSpan(latitudeDelta: 3.6, longitudeDelta: 2.6))
  static func inTaiwan(_ c: CLLocationCoordinate2D) -> Bool { (21.8...26.5).contains(c.latitude) && (118.0...122.2).contains(c.longitude) }

  /// near him first (a chain store, a street with a common name), then the whole island, then as a plain address
  @MainActor func find(_ what: String) async -> CLLocationCoordinate2D? {
    let q = what.replacingOccurrences(of: "臺", with: "台")
    var tries = [Self.taiwan]
    if let here, Self.inTaiwan(here.coordinate) { tries.insert(MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 40000, longitudinalMeters: 40000), at: 0) }
    var spare: CLLocationCoordinate2D?
    for r in tries {
      let s = MKLocalSearch.Request(); s.naturalLanguageQuery = q; s.region = r
      guard let found = try? await MKLocalSearch(request: s).start().mapItems.filter({ Self.inTaiwan($0.placemark.coordinate) }), !found.isEmpty else { continue }
      if let same = found.first(where: { Self.alike($0.name ?? "", q) }) { return same.placemark.coordinate }
      spare = spare ?? found[0].placemark.coordinate
    }
    if let spare { return spare }
    return try? await CLGeocoder().geocodeAddressString(q).map { $0.location?.coordinate }.compactMap { $0 }.first(where: Self.inTaiwan)
  }
  static func alike(_ a: String, _ b: String) -> Bool {
    let f = { (s: String) in s.replacingOccurrences(of: "臺", with: "台").filter { $0.isLetter || $0.isNumber }.lowercased() }
    let x = f(a), y = f(b); return !x.isEmpty && !y.isEmpty && (x.contains(y) || y.contains(x))
  }
  static func waze(_ c: CLLocationCoordinate2D) -> String { String(format: "waze://?ll=%.6f,%.6f&navigate=yes", c.latitude, c.longitude) }
}

/// The song she started last, to carry on with it when opening the map has silenced it.
struct Song {
  let url: String
  var from: Date                                                  // when its first second was heard
  /// where it is now. After a few minutes it is no longer known which song is on: then it starts again from the top
  func second(_ now: Date) -> Int { let s = Int(now.timeIntervalSince(from)); return s > 8 && s < 200 ? s : 0 }
  func link(_ s: Int) -> String { s > 0 && url.contains("watch?v=") ? url + "&t=\(s)s" : url }
}
