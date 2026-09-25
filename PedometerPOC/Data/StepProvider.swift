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

/// Core Motion invokes these handlers on its own queue. Create them outside the
/// provider's MainActor isolation and extract SDK objects before crossing actors.
enum PedometerCallbacks {
    nonisolated static func query(through end: Date, issued: Date,
        completion: @escaping @Sendable (Result<Measurement, SensorFailure>) -> Void
    ) -> @Sendable (CMPedometerData?, (any Error)?) -> Void {
        { data, error in
            if let error { completion(.failure(SensorFailure(message: error.localizedDescription))) }
            else if let data {
                completion(.success(Measurement(steps: data.numberOfSteps.intValue,
                    measuredThrough: min(data.endDate, end), queriedAt: issued)))
            } else { completion(.failure(SensorFailure(message: "No measurement was returned. Try again."))) }
        }
    }

    nonisolated static func live(
        receive: @escaping @MainActor @Sendable (Result<Measurement, SensorFailure>) -> Void
    ) -> @Sendable (CMPedometerData?, (any Error)?) -> Void {
        { data, error in
            let result: Result<Measurement, SensorFailure>
            if let error { result = .failure(SensorFailure(message: error.localizedDescription)) }
            else if let data {
                result = .success(Measurement(steps: data.numberOfSteps.intValue,
                    measuredThrough: data.endDate, queriedAt: Date()))
            } else { result = .failure(SensorFailure(message: "No live measurement was returned.")) }
            Task { @MainActor in receive(result) }
        }
    }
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
            pedometer.queryPedometerData(from: interval.start, to: end,
                withHandler: PedometerCallbacks.query(through: end, issued: issued) { result in
                    continuation.resume(with: result)
                })
        }
    }
    func start(_ interval: DayInterval, receive: @escaping @MainActor @Sendable (Result<Measurement, SensorFailure>) -> Void) {
        stop()
        pedometer.startUpdates(from: interval.start, withHandler: PedometerCallbacks.live(receive: receive))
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
