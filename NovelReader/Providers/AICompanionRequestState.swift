import Foundation
import Observation

/// Owns the sheet task so a dismissed or replaced request cannot publish late state.
@Observable
@MainActor
final class AICompanionRequestState {
    private(set) var resultText = ""
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var requestID = UUID()

    @discardableResult
    func start(_ operation: @escaping @MainActor () async throws -> String) -> Task<Void, Never> {
        cancel()
        let id = UUID()
        requestID = id
        isLoading = true
        errorMessage = nil
        let newTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            do {
                let result = try await operation()
                guard let self, self.requestID == id, !Task.isCancelled else { return }
                self.resultText = result
            } catch {
                guard let self, self.requestID == id, !Task.isCancelled else { return }
                if !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                    self.errorMessage = error.localizedDescription
                }
            }
            guard let self, self.requestID == id, !Task.isCancelled else { return }
            self.isLoading = false
            self.task = nil
        }
        task = newTask
        return newTask
    }

    func cancel() {
        requestID = UUID()
        task?.cancel()
        task = nil
        isLoading = false
    }
}

/// Invalid/stale positions use the current-text fallback instead of constructing an inverted range.
func aiCompanionContextIndices(currentIndex: Int, chapterCount: Int, lookbackCount: Int) -> Range<Int> {
    guard currentIndex >= 0, currentIndex < chapterCount else { return 0..<0 }
    let lookback = min(max(lookbackCount, 1), 8) - 1
    let start = currentIndex > lookback ? currentIndex - lookback : 0
    return start..<(currentIndex + 1)
}
