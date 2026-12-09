import Foundation
import Observation

private struct WeakOwner: @unchecked Sendable {
  weak var value: AnyObject?
}

@MainActor
private func arm(_ owner: WeakOwner, _ body: @escaping @MainActor () -> Void) {
  guard owner.value != nil else { return }
  withObservationTracking {
    body()
  } onChange: {
    Task { @MainActor in
      arm(owner, body)
    }
  }
}

extension NSObject {
  @MainActor
  func observe(_ body: @escaping @MainActor () -> Void) {
    arm(WeakOwner(value: self), body)
  }
}
