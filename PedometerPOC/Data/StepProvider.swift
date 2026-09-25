import CoreMotion
import Foundation

enum MotionState: String, Sendable {
    case notDetermined, authorized, denied, restricted, unsupported
    var message: String {
        switch self {
        case .notDetermined: "Count steps with your iPhone. Keep it with you while you walk. Enable Motion & Fitness to begin."
        case .authorized: "iPhone only"
        case .denied: "Motion & Fitness access is off. Enable it in Settings to refresh your steps."
        case .restricted: "Motion & Fitness is restricted on this iPhone."
        case .unsupported: "Step counting is unavailable on this device. A real iPhone is required."
        }
    }
}
struct SensorFailure: LocalizedError, Sendable {
    let message: String
    var errorDescription: String? { message }
}

@MainActor protocol StepProvider {
    var state: MotionState { get }
    var isMock: Bool { get }
    func query(_ interval: DayInterval, through: Date) async throws -> Measurement
    func start(_ interval: DayInterval, receive: @escaping @MainActor @Sendable (Result<Measurement, SensorFailure>) -> Void)
    func stop()
}

@MainActor final class CoreMotionStepProvider: StepProvider {
    private let pedometer = CMPedometer()
    var isMock: Bool { false }
    var state: MotionState {
        guard CMPedometer.isStepCountingAvailable() else { return .unsupported }
        switch CMPedometer.authorizationStatus() {
        case .notDetermined: return .notDetermined
        case .authorized: return .authorized
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .restricted
        }
    }
    func query(_ interval: DayInterval, through: Date) async throws -> Measurement {
        let issued = Date()
        let end = min(interval.end, through)
        guard interval.start < end else { throw SensorFailure(message: "This day has not started.") }
        return try await withCheckedThrowingContinuation { continuation in
            pedometer.queryPedometerData(from: interval.start, to: end) { data, error in
                // Extract Sendable primitives here; CMPedometerData never crosses actors.
                if let error { continuation.resume(throwing: SensorFailure(message: error.localizedDescription)) }
                else if let data {
                    continuation.resume(returning: Measurement(steps: data.numberOfSteps.intValue,
                        measuredThrough: min(data.endDate, end), queriedAt: issued))
                } else { continuation.resume(throwing: SensorFailure(message: "No measurement was returned. Try again.")) }
            }
        }
    }
    func start(_ interval: DayInterval, receive: @escaping @MainActor @Sendable (Result<Measurement, SensorFailure>) -> Void) {
        stop()
        pedometer.startUpdates(from: interval.start) { data, error in
            let result: Result<Measurement, SensorFailure>
            if let error { result = .failure(SensorFailure(message: error.localizedDescription)) }
            else if let data {
                result = .success(Measurement(steps: data.numberOfSteps.intValue, measuredThrough: data.endDate, queriedAt: Date()))
            } else { result = .failure(SensorFailure(message: "No live measurement was returned.")) }
            Task { @MainActor in receive(result) }
        }
    }
    func stop() { pedometer.stopUpdates() }
}

#if DEBUG
/// Explicit injection only. The real configuration never falls back to this provider.
@MainActor final class MockStepProvider: StepProvider {
    let state: MotionState = .authorized
    let isMock = true
    func query(_ interval: DayInterval, through: Date) async throws -> Measurement {
        let seed = interval.label.utf8.reduce(0) { ($0 * 31 + Int($1)) % 65521 }
        return Measurement(steps: 3500 + (seed * 7919) % 15000, measuredThrough: min(through, interval.end), queriedAt: through)
    }
    func start(_ interval: DayInterval, receive: @escaping @MainActor @Sendable (Result<Measurement, SensorFailure>) -> Void) {}
    func stop() {}
}
#endif
