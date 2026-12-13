import ActivityKit
import CoreBluetooth

// CoreBluetooth objects are only ever touched on the main queue here (the central is created with `queue: nil`,
// and every delegate method hops with MainActor.assumeIsolated), so passing them into those closures is safe.
extension CBPeripheral: @retroactive @unchecked Sendable {}
extension CBService: @retroactive @unchecked Sendable {}
extension CBCharacteristic: @retroactive @unchecked Sendable {}

// Live Activity handles are used only from the main-actor controller.
extension Activity: @retroactive @unchecked Sendable {}
