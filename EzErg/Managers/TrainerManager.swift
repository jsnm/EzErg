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
  /// The trainer stopped responding or refused control; nothing queued will be sent.
  var onFailure: ((String) -> Void)?
  var onAccepted: ((Command) -> Void)?
  /// The trainer answered but refused one command. The connection is still good and the queue continues.
  var onRejected: ((Command, UInt8) -> Void)?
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
      if current.opcode == 0x00 { onControlAcquired?() } else { onAccepted?(current) }
      sendNext()
    } else if current.opcode != 0x00 {
      onRejected?(current, data[2])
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
    timeoutTask?.cancel()
    timeoutTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(5))
      guard !Task.isCancelled else { return }
      self?.fail("Trainer command timed out.")
    }
    onWrite?(command.payload)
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

  struct DiscoveredTrainer: Identifiable, Equatable {
    let id: UUID
    let name: String
  }

  @Published private(set) var connectionState: ConnectionState = .idle
  /// Trainers found by the current or last scan. The rider chooses one; nothing connects on its own.
  @Published private(set) var discoveredTrainers: [DiscoveredTrainer] = []
  /// A single command the trainer refused while staying connected.
  @Published private(set) var commandWarning: String?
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
  private var discoveredPeripherals: [UUID: CBPeripheral] = [:]
  private var scanTimeoutTask: Task<Void, Never>?
  private var deadlineTask: Task<Void, Never>?
  private var freshnessTask: Task<Void, Never>?
  private var lastPowerAt: ContinuousClock.Instant?
  private var lastCadenceAt: ContinuousClock.Instant?
  private var reconnectAttempts = 0
  private var controlRecoveries = 0
  /// Whether the chosen trainer has worked since it was chosen. Only then is it reconnected automatically.
  private var hasBeenReady = false
  private enum WorkoutControlState { case stopped, running, paused }
  private var workoutControlState: WorkoutControlState = .stopped
  private var desiredTargetWatts: Int?
  /// A pause or stop was requested and the trainer has not answered it yet. Sent again whenever control returns.
  private var hasUnconfirmedPauseOrStop = false
  let queue = FTMSControlQueue()

  private let ftmsServiceUUID = CBUUID(string: "1826")
  private let fitnessMachineControlPointUUID = CBUUID(string: "2AD9")
  private let indoorBikeDataUUID = CBUUID(string: "2AD2")
  private let targetNameNeedles = ["saris", "h3"]

  override init() {
    super.init()
    queue.onWrite = { [weak self] data in self?.write(data) }
    queue.onFailure = { [weak self] message in
      guard let self else { return }
      if self.connectionState == .acquiringControl { self.abandonAttempt(message) } else { self.fail(message) }
    }
    queue.onAccepted = { [weak self] command in self?.handleAcceptance(of: command) }
    queue.onRejected = { [weak self] command, result in self?.handleRejection(of: command, result: result) }
    queue.onControlAcquired = { [weak self] in self?.controlAcquired() }
    centralManager = CBCentralManager(delegate: self, queue: nil)
    startFreshnessMonitor()
  }

  func startScan() {
    guard centralManager.state == .poweredOn else { connectionState = state(for: centralManager.state); return }
    if let peripheral = connectedPeripheral { centralManager.cancelPeripheralConnection(peripheral) }
    cleanupConnection(keepIdentity: false)
    clearDiscoveries()
    errorMessage = nil
    connectionState = .scanning
    centralManager.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    scanTimeoutTask?.cancel()
    scanTimeoutTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(10))
      guard !Task.isCancelled, let self, self.connectionState == .scanning else { return }
      self.centralManager.stopScan()
      if self.discoveredTrainers.isEmpty {
        self.fail("No compatible trainer was found. Try scanning again.")
      } else {
        self.connectionState = .idle
      }
    }
  }

  func stopScan() {
    scanTimeoutTask?.cancel()
    centralManager.stopScan()
    clearDiscoveries()
    if connectionState == .scanning { connectionState = .idle }
  }

  func connect(to trainer: DiscoveredTrainer) {
    guard centralManager.state == .poweredOn, let peripheral = discoveredPeripherals[trainer.id] else { return }
    hasBeenReady = false
    hasUnconfirmedPauseOrStop = false
    reconnectAttempts = 0
    connectionState = .connecting
    connect(peripheral: peripheral, name: trainer.name)
  }

  func reconnect() {
    reconnectAttempts = 0
    attemptReconnect()
  }

  /// Called when the app returns to the foreground. Leaves attempts in progress alone, and never
  /// reconnects a trainer the rider disconnected.
  func reconnectIfNeeded() {
    guard hasBeenReady, intendedPeripheralID != nil,
          [.idle, .disconnected, .error].contains(connectionState) else { return }
    reconnect()
  }

  private func attemptReconnect() {
    guard centralManager.state == .poweredOn, let id = intendedPeripheralID else { return }
    guard let peripheral = centralManager.retrievePeripherals(withIdentifiers: [id]).first else {
      fail("The trainer could not be found.")
      return
    }
    connectionState = hasBeenReady ? .reconnecting : .connecting
    connect(peripheral: peripheral, name: connectedName)
  }

  func disconnect() {
    intendedPeripheralID = nil
    hasBeenReady = false
    hasUnconfirmedPauseOrStop = false
    errorMessage = nil
    stopScan()
    if let peripheral = connectedPeripheral { centralManager.cancelPeripheralConnection(peripheral) }
    cleanupConnection(keepIdentity: false)
    connectionState = .disconnected
  }

  // Commands are sent only while the trainer is ready. Otherwise the intent is kept and applied by
  // controlAcquired(), so a command can never sit in the queue ahead of the request for control.

  func startOrResumeWorkout() {
    workoutControlState = .running
    hasUnconfirmedPauseOrStop = false
    commandWarning = nil
    if isReady { queue.enqueue(opcode: 0x07) }
  }

  func pauseWorkout() {
    workoutControlState = .paused
    sendPauseOrStop()
  }

  func stopWorkout() {
    workoutControlState = .stopped
    desiredTargetWatts = nil
    commandWarning = nil
    sendPauseOrStop()
  }

  private func sendPauseOrStop() {
    hasUnconfirmedPauseOrStop = true
    if isReady { queue.enqueue(opcode: 0x08, parameters: [pauseOrStopParameter]) }
  }

  private var pauseOrStopParameter: UInt8 { workoutControlState == .paused ? 0x02 : 0x01 }

  func setTargetWatts(_ watts: Int) {
    let watts = min(max(watts, 0), WorkoutTemplate.maximumTargetWatts)
    desiredTargetWatts = watts
    if isReady { enqueueTarget(watts) }
  }

  private func controlAcquired() {
    deadlineTask?.cancel()
    connectionState = .ready
    errorMessage = nil
    reconnectAttempts = 0
    hasBeenReady = true
    if workoutControlState == .running {
      queue.enqueue(opcode: 0x07)
      if let desiredTargetWatts { enqueueTarget(desiredTargetWatts) }
    } else if hasUnconfirmedPauseOrStop {
      sendPauseOrStop()
    }
  }

  private func handleAcceptance(of command: FTMSControlQueue.Command) {
    if command.isTarget { commandWarning = nil }
    // Only these prove the trainer is following the ride again; start can succeed while targets are still refused.
    if command.isTarget || command.opcode == 0x08 { controlRecoveries = 0 }
    confirmPauseOrStop(command)
  }

  private func confirmPauseOrStop(_ command: FTMSControlQueue.Command) {
    if command.payload == Data([0x08, pauseOrStopParameter]) { hasUnconfirmedPauseOrStop = false }
  }

  private func handleRejection(of command: FTMSControlQueue.Command, result: UInt8) {
    // 0x05 is "control not permitted": ask for control again, then controlAcquired() resends the current intent.
    if result == 0x05 {
      queue.reset()
      guard controlRecoveries < 3 else {
        fail("The trainer is not accepting control. Another app or device may be using it.")
        return
      }
      controlRecoveries += 1
      queue.enqueue(opcode: 0x00)
      return
    }
    confirmPauseOrStop(command)
    if command.isTarget, command.payload.count >= 3 {
      let watts = Int(command.payload[1]) | Int(command.payload[2]) << 8
      commandWarning = "The trainer did not accept \(watts) watts. It may be outside the trainer's range."
    } else {
      commandWarning = "The trainer did not accept the last command."
    }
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

  private func connect(peripheral: CBPeripheral, name: String?) {
    scanTimeoutTask?.cancel()
    centralManager.stopScan()
    clearDiscoveries()
    queue.reset()
    controlRecoveries = 0
    errorMessage = nil
    connectedPeripheral = peripheral
    intendedPeripheralID = peripheral.identifier
    connectedName = name ?? peripheral.name
    peripheral.delegate = self
    if peripheral.state == .connected {
      discover(peripheral)
      return
    }
    // A reconnect may wait as long as it takes for the trainer to come back; a first connection may not.
    if connectionState == .connecting { startDeadline() }
    centralManager.connect(peripheral, options: nil)
  }

  private func discover(_ peripheral: CBPeripheral) {
    connectionState = .discovering
    startDeadline()
    peripheral.discoverServices([ftmsServiceUUID])
  }

  private func startDeadline() {
    deadlineTask?.cancel()
    deadlineTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(15))
      guard !Task.isCancelled, let self,
            [.connecting, .discovering, .acquiringControl].contains(self.connectionState) else { return }
      self.abandonAttempt("Could not connect to \(self.connectedName ?? "the trainer"). Make sure it is on and not in use by another app.")
    }
  }

  /// Ends an attempt that cannot finish. A trainer that worked before gets a fresh connection through didDisconnect.
  private func abandonAttempt(_ message: String) {
    let peripheral = connectedPeripheral
    if hasBeenReady, let peripheral, peripheral.state == .connected {
      queue.reset()
      deadlineTask?.cancel()
      connectionState = .reconnecting
      centralManager.cancelPeripheralConnection(peripheral)
      return
    }
    cleanupConnection()
    if let peripheral { centralManager.cancelPeripheralConnection(peripheral) }
    fail(message)
  }

  private func isCurrent(_ peripheral: CBPeripheral) -> Bool { connectedPeripheral?.identifier == peripheral.identifier }

  private func clearDiscoveries() {
    discoveredTrainers = []
    discoveredPeripherals = [:]
  }

  private func write(_ data: Data) {
    guard let peripheral = connectedPeripheral, let characteristic = controlPointCharacteristic else {
      queue.reset()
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
    deadlineTask?.cancel()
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

  private func addIfTrainer(_ peripheral: CBPeripheral, advertisementData: [String: Any]) {
    let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
    let searchable = "\(peripheral.name ?? "") \(advertisedName ?? "")".lowercased()
    let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
    // Names are a fallback for trainers that do not advertise FTMS; the rider still makes the choice.
    guard services.contains(ftmsServiceUUID) || targetNameNeedles.contains(where: searchable.contains) else { return }
    let trainer = DiscoveredTrainer(id: peripheral.identifier, name: advertisedName ?? peripheral.name ?? "Unnamed trainer")
    discoveredPeripherals[trainer.id] = peripheral
    if let index = discoveredTrainers.firstIndex(where: { $0.id == trainer.id }) { discoveredTrainers[index] = trainer }
    else { discoveredTrainers.append(trainer) }
  }

  private func retryConnection() {
    guard intendedPeripheralID != nil, reconnectAttempts < 3 else { fail("Trainer disconnected. Reconnect when it is available."); return }
    reconnectAttempts += 1
    attemptReconnect()
  }
}

extension TrainerManager: CBCentralManagerDelegate {
  nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) { Task { @MainActor in
    if central.state == .poweredOn {
      if intendedPeripheralID != nil { reconnect() } // Bluetooth came back on.
      else if [.poweredOff, .unauthorized, .unsupported].contains(connectionState) { connectionState = .idle }
    } else { cleanupConnection(); clearDiscoveries(); connectionState = state(for: central.state) }
  } }

  nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) { Task { @MainActor in
    guard connectionState == .scanning else { return }
    addIfTrainer(peripheral, advertisementData: advertisementData)
  } }

  nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) { Task { @MainActor in
    guard isCurrent(peripheral) else { return }
    discover(peripheral)
  } }

  nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) { Task { @MainActor in
    guard isCurrent(peripheral) else { return }
    cleanupConnection(); connectionState = .disconnected; retryConnection()
  } }

  nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, timestamp: CFAbsoluteTime, isReconnecting: Bool, error: Error?) { Task { @MainActor in
    // Ignore a connection this app already gave up or replaced.
    guard isCurrent(peripheral) else { return }
    cleanupConnection(); connectionState = .disconnected; retryConnection()
  } }
}

extension TrainerManager: CBPeripheralDelegate {
  nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) { Task { @MainActor in
    guard isCurrent(peripheral) else { return }
    guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == ftmsServiceUUID }) else { abandonAttempt("This device does not support trainer control (FTMS)."); return }
    peripheral.discoverCharacteristics([fitnessMachineControlPointUUID, indoorBikeDataUUID], for: service)
  } }

  nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) { Task { @MainActor in
    guard isCurrent(peripheral) else { return }
    guard error == nil, let characteristics = service.characteristics,
          let control = characteristics.first(where: { $0.uuid == fitnessMachineControlPointUUID }),
          let data = characteristics.first(where: { $0.uuid == indoorBikeDataUUID }) else { abandonAttempt("This device does not support trainer control (FTMS)."); return }
    controlPointCharacteristic = control
    indoorBikeDataCharacteristic = data
    peripheral.setNotifyValue(true, for: data)
    connectionState = .acquiringControl
    // Already subscribed when reconnecting over a live link, so no notification callback is coming.
    if control.isNotifying { queue.enqueue(opcode: 0x00) } else { peripheral.setNotifyValue(true, for: control) }
  } }

  nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) { Task { @MainActor in
    guard isCurrent(peripheral) else { return }
    guard error == nil else { abandonAttempt("Could not enable trainer notifications."); return }
    if characteristic.uuid == fitnessMachineControlPointUUID, characteristic.isNotifying, connectionState == .acquiringControl { queue.enqueue(opcode: 0x00) }
  } }

  nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) { Task { @MainActor in
    if isCurrent(peripheral), characteristic.uuid == fitnessMachineControlPointUUID { queue.didWrite(error: error) }
  } }

  nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) { Task { @MainActor in
    guard isCurrent(peripheral), error == nil, let data = characteristic.value else { return }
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
