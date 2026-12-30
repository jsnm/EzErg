import Combine
import CoreBluetooth
import Foundation

@MainActor
protocol TrainerControlling: AnyObject {
  var isReady: Bool { get }
  func startOrResumeWorkout()
  func pauseWorkout()
  func stopWorkout()
  func setTargetWatts(_ watts: Int)
}

struct IndoorBikeMeasurement: Equatable {
  let powerWatts: Int?
  let cadenceRpm: Int?

  static func parse(_ data: Data) -> IndoorBikeMeasurement? {
    var offset = 0
    guard let flags = data.uint16(at: &offset) else { return nil }
    if flags & 0x0001 == 0, !data.advance(offset: &offset, by: 2) { return nil }
    if flags & 0x0002 != 0, !data.advance(offset: &offset, by: 2) { return nil }
    var cadence: Int?
    if flags & 0x0004 != 0 {
      guard let raw = data.uint16(at: &offset) else { return nil }
      cadence = Int((Double(raw) / 2).rounded())
    }
    if flags & 0x0008 != 0, !data.advance(offset: &offset, by: 2) { return nil }
    if flags & 0x0010 != 0, !data.advance(offset: &offset, by: 3) { return nil }
    if flags & 0x0020 != 0, !data.advance(offset: &offset, by: 2) { return nil }
    var power: Int?
    if flags & 0x0040 != 0 {
      guard let raw = data.int16(at: &offset) else { return nil }
      power = Int(raw)
    }
    return IndoorBikeMeasurement(powerWatts: power, cadenceRpm: cadence)
  }
}

@MainActor
final class FTMSControlQueue {
  nonisolated deinit {} // See BUILD_SPEC.md, "Class deinitializers".

  struct Command: Equatable {
    let opcode: UInt8
    let payload: Data
    let isTarget: Bool
  }

  private(set) var pending: [Command] = []
  private(set) var inFlight: Command?
  var onWrite: ((Data) -> Void)?
  var onFailure: ((String) -> Void)?
  var onControlAcquired: (() -> Void)?
  private var timeoutTask: Task<Void, Never>?

  func enqueue(opcode: UInt8, parameters: [UInt8] = [], coalesceTarget: Bool = false) {
    let command = Command(opcode: opcode, payload: Data([opcode] + parameters), isTarget: coalesceTarget)
    if coalesceTarget { pending.removeAll(where: \.isTarget) }
    pending.append(command)
    sendNext()
  }

  func didWrite(error: Error?) {
    if let error { fail("Trainer write failed: \(error.localizedDescription)") }
  }

  func handleResponse(_ data: Data) {
    guard data.count >= 3, data[0] == 0x80, let current = inFlight,
          data[1] == current.opcode else { return }
    timeoutTask?.cancel()
    inFlight = nil
    if data[2] == 0x01 {
      if current.opcode == 0x00 { onControlAcquired?() }
      sendNext()
    } else {
      fail("Trainer rejected command 0x\(String(current.opcode, radix: 16)) (result \(data[2])).")
    }
  }

  func reset() {
    timeoutTask?.cancel()
    timeoutTask = nil
    pending.removeAll()
    inFlight = nil
  }

  private func sendNext() {
    guard inFlight == nil, !pending.isEmpty else { return }
    let command = pending.removeFirst()
    inFlight = command
    onWrite?(command.payload)
    timeoutTask?.cancel()
    timeoutTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(5))
      guard !Task.isCancelled else { return }
      self?.fail("Trainer command timed out.")
    }
  }

  private func fail(_ message: String) {
    timeoutTask?.cancel()
    timeoutTask = nil
    inFlight = nil
    pending.removeAll()
    onFailure?(message)
  }
}

@MainActor
final class TrainerManager: NSObject, ObservableObject, TrainerControlling {
  nonisolated deinit {} // See BUILD_SPEC.md, "Class deinitializers".

  enum ConnectionState: String {
    case idle, scanning, connecting, discovering, acquiringControl, ready
    case reconnecting, disconnected, unsupported, poweredOff, unauthorized, error

    /// What to tell a rider when the trainer stops being ready during a workout; nil while it is ready.
    var workoutNotice: WorkoutNotice? {
      switch self {
      case .ready: nil
      case .reconnecting, .connecting, .discovering, .acquiringControl, .scanning:
        WorkoutNotice(title: "Trainer disconnected. Reconnecting…", isReconnecting: true, canRetry: false)
      case .idle, .disconnected:
        WorkoutNotice(title: "Trainer disconnected", isReconnecting: false, canRetry: true)
      case .error:
        WorkoutNotice(title: "Trainer connection problem", isReconnecting: false, canRetry: true)
      case .poweredOff:
        WorkoutNotice(title: "Bluetooth is off. Turn it on to reconnect.", isReconnecting: false, canRetry: false)
      case .unauthorized:
        WorkoutNotice(title: "Allow Bluetooth for EzErg in Settings to reconnect.", isReconnecting: false, canRetry: false)
      case .unsupported:
        WorkoutNotice(title: "Bluetooth is unavailable", isReconnecting: false, canRetry: false)
      }
    }
  }

  struct WorkoutNotice: Equatable {
    let title: String
    let isReconnecting: Bool
    let canRetry: Bool
  }

  @Published private(set) var connectionState: ConnectionState = .idle
  @Published private(set) var currentPowerWatts: Int?
  @Published private(set) var currentCadenceRpm: Int?
  @Published private(set) var connectedName: String?
  @Published private(set) var errorMessage: String?
  var isReady: Bool { connectionState == .ready }

  private var centralManager: CBCentralManager!
  private var connectedPeripheral: CBPeripheral?
  private var intendedPeripheralID: UUID?
  private var controlPointCharacteristic: CBCharacteristic?
  private var indoorBikeDataCharacteristic: CBCharacteristic?
  private var scanTimeoutTask: Task<Void, Never>?
  private var freshnessTask: Task<Void, Never>?
  private var lastPowerAt: ContinuousClock.Instant?
  private var lastCadenceAt: ContinuousClock.Instant?
  private var reconnectAttempts = 0
  private enum WorkoutControlState { case stopped, running, paused }
  private var workoutControlState: WorkoutControlState = .stopped
  private var desiredTargetWatts: Int?
  private let queue = FTMSControlQueue()

  private let ftmsServiceUUID = CBUUID(string: "1826")
  private let fitnessMachineControlPointUUID = CBUUID(string: "2AD9")
  private let indoorBikeDataUUID = CBUUID(string: "2AD2")
  private let targetNameNeedles = ["saris", "h3"]

  override init() {
    super.init()
    queue.onWrite = { [weak self] data in self?.write(data) }
    queue.onFailure = { [weak self] message in self?.fail(message) }
    queue.onControlAcquired = { [weak self] in
      guard let self else { return }
      self.connectionState = .ready
      self.errorMessage = nil
      self.reconnectAttempts = 0
      if self.workoutControlState == .running {
        self.queue.enqueue(opcode: 0x07)
        if let watts = self.desiredTargetWatts { self.enqueueTarget(watts) }
      }
    }
    centralManager = CBCentralManager(delegate: self, queue: nil)
    startFreshnessMonitor()
  }

  func startScan() {
    guard centralManager.state == .poweredOn else { connectionState = state(for: centralManager.state); return }
    if let peripheral = connectedPeripheral { centralManager.cancelPeripheralConnection(peripheral) }
    cleanupConnection(keepIdentity: false)
    connectionState = .scanning
    centralManager.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    scanTimeoutTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(10))
      guard !Task.isCancelled, self?.connectionState == .scanning else { return }
      self?.centralManager.stopScan()
      self?.fail("No compatible trainer was found. Try scanning again.")
    }
  }

  func stopScan() {
    scanTimeoutTask?.cancel()
    centralManager.stopScan()
    if connectionState == .scanning { connectionState = .idle }
  }

  func reconnect() {
    guard centralManager.state == .poweredOn else { return }
    if let id = intendedPeripheralID,
       let peripheral = centralManager.retrievePeripherals(withIdentifiers: [id]).first {
      connectionState = .reconnecting
      connect(peripheral: peripheral, discoveredName: peripheral.name)
    } else {
      startScan()
    }
  }

  func disconnect() {
    intendedPeripheralID = nil
    stopScan()
    if let peripheral = connectedPeripheral { centralManager.cancelPeripheralConnection(peripheral) }
    cleanupConnection(keepIdentity: false)
    connectionState = .disconnected
  }

  func startOrResumeWorkout() { workoutControlState = .running; queue.enqueue(opcode: 0x07) }
  func pauseWorkout() { workoutControlState = .paused; queue.enqueue(opcode: 0x08, parameters: [0x02]) }
  func stopWorkout() { workoutControlState = .stopped; desiredTargetWatts = nil; queue.enqueue(opcode: 0x08, parameters: [0x01]) }

  func setTargetWatts(_ watts: Int) {
    let watts = min(max(watts, 0), WorkoutTemplate.maximumTargetWatts)
    desiredTargetWatts = watts
    enqueueTarget(watts)
  }

  private func enqueueTarget(_ watts: Int) {
    let value = Int16(clamping: watts)
    let bytes = withUnsafeBytes(of: value.littleEndian, Array.init)
    queue.enqueue(opcode: 0x05, parameters: bytes, coalesceTarget: true)
  }

  func readCurrentPower() {
    guard let peripheral = connectedPeripheral, let characteristic = indoorBikeDataCharacteristic else { return }
    peripheral.readValue(for: characteristic)
  }

  private func connect(peripheral: CBPeripheral, discoveredName: String?) {
    scanTimeoutTask?.cancel()
    centralManager.stopScan()
    connectionState = connectionState == .reconnecting ? .reconnecting : .connecting
    connectedPeripheral = peripheral
    intendedPeripheralID = peripheral.identifier
    connectedName = peripheral.name ?? discoveredName
    peripheral.delegate = self
    centralManager.connect(peripheral, options: nil)
  }

  private func write(_ data: Data) {
    guard let peripheral = connectedPeripheral, let characteristic = controlPointCharacteristic else {
      fail("Trainer control point is unavailable.")
      return
    }
    peripheral.writeValue(data, for: characteristic, type: .withResponse)
  }

  private func publish(_ measurement: IndoorBikeMeasurement) {
    let now = ContinuousClock.now
    if let power = measurement.powerWatts { currentPowerWatts = power; lastPowerAt = now }
    if let cadence = measurement.cadenceRpm { currentCadenceRpm = cadence; lastCadenceAt = now }
  }

  private func startFreshnessMonitor() {
    freshnessTask = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(1))
        guard let self else { return }
        let now = ContinuousClock.now
        if let lastPowerAt, now - lastPowerAt > .seconds(3) { currentPowerWatts = nil; self.lastPowerAt = nil }
        if let lastCadenceAt, now - lastCadenceAt > .seconds(3) { currentCadenceRpm = nil; self.lastCadenceAt = nil }
      }
    }
  }

  private func cleanupConnection(keepIdentity: Bool = true) {
    queue.reset()
    controlPointCharacteristic = nil
    indoorBikeDataCharacteristic = nil
    connectedPeripheral = nil
    currentPowerWatts = nil
    currentCadenceRpm = nil
    lastPowerAt = nil
    lastCadenceAt = nil
    if !keepIdentity { intendedPeripheralID = nil; connectedName = nil }
  }

  private func fail(_ message: String) { errorMessage = message; connectionState = .error }

  private func state(for state: CBManagerState) -> ConnectionState {
    switch state {
    case .unsupported: .unsupported
    case .poweredOff: .poweredOff
    case .unauthorized: .unauthorized
    default: .idle
    }
  }

  private func shouldConnect(to peripheral: CBPeripheral, advertisementData: [String: Any]) -> (Bool, String?) {
    let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
    let name = "\(peripheral.name ?? "") \(advertisedName ?? "")".lowercased()
    let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
    return (targetNameNeedles.contains(where: name.contains) || services.contains(ftmsServiceUUID), advertisedName ?? peripheral.name)
  }

  private func retryConnection() {
    guard intendedPeripheralID != nil, reconnectAttempts < 3 else { fail("Trainer disconnected. Reconnect when it is available."); return }
    reconnectAttempts += 1
    reconnect()
  }
}

extension TrainerManager: CBCentralManagerDelegate {
  nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) { Task { @MainActor in
    if central.state == .poweredOn {
      if intendedPeripheralID != nil { reconnect() }
      else if [.poweredOff, .unauthorized, .unsupported].contains(connectionState) { connectionState = .idle }
    } else { cleanupConnection(); connectionState = state(for: central.state) }
  } }

  nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) { Task { @MainActor in
    let match = shouldConnect(to: peripheral, advertisementData: advertisementData)
    if match.0 { connect(peripheral: peripheral, discoveredName: match.1) }
  } }

  nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) { Task { @MainActor in
    connectionState = .discovering
    peripheral.discoverServices([ftmsServiceUUID])
  } }

  nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) { Task { @MainActor in
    cleanupConnection(); connectionState = .disconnected; retryConnection()
  } }

  nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, timestamp: CFAbsoluteTime, isReconnecting: Bool, error: Error?) { Task { @MainActor in
    let shouldReconnect = intendedPeripheralID != nil
    cleanupConnection(); connectionState = .disconnected
    if shouldReconnect { retryConnection() }
  } }
}

extension TrainerManager: CBPeripheralDelegate {
  nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) { Task { @MainActor in
    guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == ftmsServiceUUID }) else { fail("The trainer does not expose FTMS."); return }
    peripheral.discoverCharacteristics([fitnessMachineControlPointUUID, indoorBikeDataUUID], for: service)
  } }

  nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) { Task { @MainActor in
    guard error == nil, let characteristics = service.characteristics,
          let control = characteristics.first(where: { $0.uuid == fitnessMachineControlPointUUID }),
          let data = characteristics.first(where: { $0.uuid == indoorBikeDataUUID }) else { fail("Required FTMS characteristics are missing."); return }
    controlPointCharacteristic = control
    indoorBikeDataCharacteristic = data
    peripheral.setNotifyValue(true, for: data)
    peripheral.setNotifyValue(true, for: control)
    connectionState = .acquiringControl
  } }

  nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) { Task { @MainActor in
    guard error == nil else { fail("Could not enable trainer notifications."); return }
    if characteristic.uuid == fitnessMachineControlPointUUID, characteristic.isNotifying { queue.enqueue(opcode: 0x00) }
  } }

  nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) { Task { @MainActor in
    if characteristic.uuid == fitnessMachineControlPointUUID { queue.didWrite(error: error) }
  } }

  nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) { Task { @MainActor in
    guard error == nil, let data = characteristic.value else { return }
    if characteristic.uuid == indoorBikeDataUUID, let measurement = IndoorBikeMeasurement.parse(data) { publish(measurement) }
    if characteristic.uuid == fitnessMachineControlPointUUID { queue.handleResponse(data) }
  } }
}

private extension Data {
  func uint16(at offset: inout Int) -> UInt16? {
    guard count >= offset + 2 else { return nil }
    defer { offset += 2 }
    return UInt16(self[offset]) | UInt16(self[offset + 1]) << 8
  }
  func int16(at offset: inout Int) -> Int16? { uint16(at: &offset).map(Int16.init(bitPattern:)) }
  func advance(offset: inout Int, by amount: Int) -> Bool {
    guard count >= offset + amount else { return false }
    offset += amount
    return true
  }
}
