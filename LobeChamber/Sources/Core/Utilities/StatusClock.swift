import Combine
import Foundation

@MainActor
final class StatusClock: ObservableObject {
    @Published var fastTick: Int = 0
    @Published var slowTick: Int = 0
    @Published var isPaused: Bool = false

    nonisolated(unsafe) private var timerTask: Task<Void, Never>?

    init() {}

    deinit {
        timerTask?.cancel()
    }

    func start() {
        isPaused = false
        guard timerTask == nil else { return }
        timerTask = Task { [weak self] in
            var subtick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if Task.isCancelled { break }
                guard let self, !self.isPaused else { break }
                self.fastTick &+= 1
                subtick += 1
                if subtick >= 4 {
                    subtick = 0
                    self.slowTick &+= 1
                }
            }
        }
    }

    func pause() {
        isPaused = true
        timerTask?.cancel()
        timerTask = nil
    }
}
