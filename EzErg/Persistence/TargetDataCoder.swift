import Foundation

enum TargetDataCoder {
  enum DecodeError: Error {
    case corruptData
  }

  static func encode(_ values: [Double]) -> Data {
    if let data = try? JSONEncoder().encode(values) {
      return data
    }
    return Data("[]".utf8)
  }

  static func decode(_ data: Data) -> [Double] {
    (try? decodeValidated(data)) ?? []
  }

  static func decodeValidated(_ data: Data) throws -> [Double] {
    guard !data.isEmpty else { throw DecodeError.corruptData }

    if let values = try? JSONDecoder().decode([Double].self, from: data) {
      guard values.allSatisfy(\.isFinite) else { throw DecodeError.corruptData }
      return values
    }

    if let object = try? NSKeyedUnarchiver.unarchivedObject(
      ofClasses: [NSArray.self, NSNumber.self, NSString.self, NSData.self],
      from: data
    ) {
      let values = parse(object)
      guard !values.isEmpty, values.allSatisfy(\.isFinite) else { throw DecodeError.corruptData }
      return values
    }

    throw DecodeError.corruptData
  }

  private static func parse(_ object: Any) -> [Double] {
    if let data = object as? Data {
      return decode(data)
    }

    if let nsData = object as? NSData {
      return decode(nsData as Data)
    }

    if let values = object as? [Double] {
      return values
    }

    if let numbers = object as? [NSNumber] {
      return numbers.map(\.doubleValue)
    }

    if let strings = object as? [NSString] {
      return strings.compactMap { Double($0 as String) }
    }

    if let array = object as? [Any] {
      return array.compactMap { element in
        if let number = element as? NSNumber {
          return number.doubleValue
        }
        if let double = element as? Double {
          return double
        }
        if let string = element as? String {
          return Double(string)
        }
        if let nsString = element as? NSString {
          return Double(nsString as String)
        }
        return nil
      }
    }

    return []
  }
}
