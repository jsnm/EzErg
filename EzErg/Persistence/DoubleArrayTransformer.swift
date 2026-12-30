import Foundation

@objc(DoubleArrayTransformer)
final class DoubleArrayTransformer: ValueTransformer {
  nonisolated deinit {} // See BUILD_SPEC.md, "Class deinitializers".

  static let name = NSValueTransformerName(rawValue: String(describing: DoubleArrayTransformer.self))

  static func register() {
    ValueTransformer.setValueTransformer(DoubleArrayTransformer(), forName: name)
  }

  override class func transformedValueClass() -> AnyClass {
    NSData.self
  }

  override class func allowsReverseTransformation() -> Bool {
    true
  }

  override func transformedValue(_ value: Any?) -> Any? {
    guard let value else {
      return archive([])
    }

    if let values = value as? [Double] {
      return archive(values)
    }
    if let numbers = value as? [NSNumber] {
      return archive(numbers.map(\.doubleValue))
    }
    if let array = value as? [Any] {
      return archive(doubleArray(from: array))
    }
    if let nsArray = value as? NSArray {
      return archive(doubleArray(from: nsArray.compactMap { $0 }))
    }

    return archive([])
  }

  override func reverseTransformedValue(_ value: Any?) -> Any? {
    if let data = value as? Data {
      return unarchive(data)
    }
    if let values = value as? [Double] {
      return values
    }
    if let numbers = value as? [NSNumber] {
      return numbers.map(\.doubleValue)
    }
    return []
  }

  private func archive(_ values: [Double]) -> Data? {
    let numbers = values.map(NSNumber.init(value:))
    return try? NSKeyedArchiver.archivedData(withRootObject: numbers, requiringSecureCoding: false)
  }

  private func unarchive(_ data: Data) -> [Double] {
    if let object = try? NSKeyedUnarchiver.unarchivedObject(
      ofClasses: [NSArray.self, NSNumber.self, NSData.self],
      from: data
    ) {
      if let numbers = object as? [NSNumber] {
        return numbers.map(\.doubleValue)
      }
      if let nestedData = object as? Data {
        return unarchive(nestedData)
      }
      if let nestedNSData = object as? NSData {
        return unarchive(nestedNSData as Data)
      }
    }
    if let values = try? JSONDecoder().decode([Double].self, from: data) {
      return values
    }
    return []
  }

  private func doubleArray(from values: [Any]) -> [Double] {
    values.compactMap { value in
      if let double = value as? Double {
        return double
      }
      if let number = value as? NSNumber {
        return number.doubleValue
      }
      if let string = value as? String {
        return Double(string)
      }
      return nil
    }
  }
}
