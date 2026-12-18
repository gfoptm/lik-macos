import Cocoa
import CommonCrypto
import Vision

struct PIN {
  let record: [UInt8]
  static func derive(_ value: String, _ salt: [UInt8]) -> [UInt8]? {
    guard value.utf8.count == 6, value.utf8.allSatisfy({ (48...57).contains($0) }), salt.count == 16
    else { return nil }
    var digest = [UInt8](repeating: 0, count: 32)
    guard
      CCKeyDerivationPBKDF(
        CCPBKDFAlgorithm(kCCPBKDF2), value, 6, salt, 16,
        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600000, &digest, 32) == kCCSuccess
    else { return nil }
    return digest
  }
  init?(_ value: String) {
    var salt = [UInt8](repeating: 0, count: 16)
    guard SecRandomCopyBytes(kSecRandomDefault, 16, &salt) == errSecSuccess,
      let digest = Self.derive(value, salt)
    else { return nil }
    record = salt + digest
  }
  init?(data: Data) {
    guard data.count == 48 else { return nil }
    record = Array(data)
  }
  func accepts(_ value: String) -> Bool {
    guard let digest = Self.derive(value, Array(record.prefix(16))) else { return false }
    return zip(record.suffix(32), digest).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
  }
  static var key: [CFString: Any] {
    var k = query
    k[kSecAttrAccount] = "pin-v1"
    return k
  }
  static func load() -> PIN? {
    var k = key
    var result: CFTypeRef?
    k[kSecReturnData] = true
    guard SecItemCopyMatching(k as CFDictionary, &result) == errSecSuccess,
      let data = result as? Data
    else { return nil }
    return PIN(data: data)
  }
  func save() -> Bool {
    var k = Self.key
    k[kSecValueData] = Data(record)
    k[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    return SecItemAdd(k as CFDictionary, nil) == errSecSuccess
  }
}

struct Eyes {
  let left: CGFloat, right: CGFloat
  static func read(_ b: CVPixelBuffer) -> Eyes? {
    let request = VNDetectFaceLandmarksRequest()
    do { try VNImageRequestHandler(cvPixelBuffer: b, orientation: .up).perform([request]) } catch {
      return nil
    }
    guard let faces = request.results, faces.count == 1, let face = faces.first,
      let l = face.landmarks?.leftEye, let r = face.landmarks?.rightEye
    else { return nil }
    let size = CGSize(width: CVPixelBufferGetWidth(b), height: CVPixelBufferGetHeight(b))
    func ratio(_ region: VNFaceLandmarkRegion2D) -> CGFloat {
      let points = region.pointsInImage(imageSize: size)
      var width: CGFloat = 0
      var axis = CGPoint.zero
      for a in points {
        for b in points {
          let dx = b.x - a.x
          let dy = b.y - a.y
          let d = hypot(dx, dy)
          if d > width {
            width = d
            axis = CGPoint(x: dx, y: dy)
          }
        }
      }
      guard width > 10 else { return -1 }
      let heights = points.map { $0.y * axis.x - $0.x * axis.y }
      return (heights.max()! - heights.min()!) / (width * width)
    }
    let a = ratio(l)
    let c = ratio(r)
    guard a >= 0, c >= 0 else { return nil }
    return Eyes(left: a, right: c)
  }
}
struct Blink {
  var baseline = Eyes(left: 0, right: 0)
  var count = 0, reopened = 0
  var closed: Double?, last: Double?
  mutating func observe(_ eyes: Eyes?, at now: Double) -> Bool {
    guard let e = eyes else {
      self = Blink()
      return false
    }
    if let last, now - last > 0.45 { self = Blink() }
    last = now
    if count < 4 {
      guard min(e.left, e.right) > 0.155 else {
        count = 0
        baseline = Eyes(left: 0, right: 0)
        return false
      }
      baseline = Eyes(left: baseline.left + e.left / 4, right: baseline.right + e.right / 4)
      count += 1
      return false
    }
    let l = e.left / baseline.left
    let r = e.right / baseline.right
    if let closed {
      if now - closed > 1.35 {
        self = Blink()
        return false
      }
      if min(l, r) > 0.80 && now - closed >= 0.06 { reopened += 1 } else { reopened = 0 }
      return reopened >= 2
    }
    if max(l, r) < 0.62 { closed = now }
    return false
  }
}
func checkLogic() {
  let open = Eyes(left: 0.28, right: 0.3)
  let shut = Eyes(left: 0.08, right: 0.09)
  func run(_ seq: [Eyes?]) -> Bool {
    var b = Blink()
    return seq.enumerated().contains { b.observe($0.element, at: Double($0.offset) / 10) }
  }
  let start = [Eyes?](repeating: open, count: 5)
  precondition(run(start + [shut, open, open]))
  precondition(!run(start + start) && !run(start + [shut, nil, open, open]))
  precondition(!run(start + [Eyes(left: 0.05, right: 0.3), open, open]))
  precondition(!run(start + Array(repeating: shut, count: 16) + [open, open]))
  let sample = String(Int.random(in: 100000...999999))
  let p = PIN(sample)!
  precondition(
    PIN(data: Data(p.record))!.accepts(sample) && !p.accepts("012345") && PIN("123") == nil)
  print("PIN and blink checks OK")
}
