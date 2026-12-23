import Foundation
import Observation

/// Owns the sheet task so a dismissed or replaced request cannot publish late state.
@Observable
@MainActor
final class AICompanionRequestState {
    private(set) var resultText = ""
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    /// Multi-turn history, including the in-flight reply as it streams in.
    private(set) var conversation = AICompanionConversation()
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

    /// Streams into `conversation`. `operation` receives an emit closure and returns the full reply.
    /// Buffered fallbacks inside the store emit their whole answer through the same closure, so the
    /// sheet never needs to know which transport answered.
    @discardableResult
    func startStreaming(
        beginTurnWith displayText: String,
        wireText: String? = nil,
        chapterIndex: Int? = nil,
        onComplete: (@MainActor (AICompanionConversation) -> Void)? = nil,
        _ operation: @escaping @MainActor (@escaping @MainActor (String) -> Void) async throws -> String
    ) -> Task<Void, Never> {
        startStreamingEvents(
            beginTurnWith: displayText,
            wireText: wireText,
            chapterIndex: chapterIndex,
            onComplete: onComplete
        ) { onDelta, _ in
            try await operation(onDelta)
        }
    }

    /// Streams both visible text and optional reasoning/thinking deltas into `conversation`.
    @discardableResult
    func startStreamingEvents(
        beginTurnWith displayText: String,
        wireText: String? = nil,
        chapterIndex: Int? = nil,
        onComplete: (@MainActor (AICompanionConversation) -> Void)? = nil,
        _ operation: @escaping @MainActor (
            _ onContent: @escaping @MainActor (String) -> Void,
            _ onThinking: @escaping @MainActor (String) -> Void
        ) async throws -> String
    ) -> Task<Void, Never> {
        cancel()
        let id = UUID()
        requestID = id
        isLoading = true
        errorMessage = nil
        conversation.beginTurn(displayText: displayText, wireText: wireText ?? displayText, chapterIndex: chapterIndex)
        let newTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            var thinkingStartUptime: TimeInterval?
            var thinkingDuration: Double?
            let emitContent: @MainActor (String) -> Void = { [weak self] delta in
                guard let self, self.requestID == id, !Task.isCancelled else { return }
                if let start = thinkingStartUptime, thinkingDuration == nil {
                    thinkingDuration = max(0.1, ProcessInfo.processInfo.systemUptime - start)
                }
                self.conversation.appendToCurrentReply(delta)
            }
            let emitThinking: @MainActor (String) -> Void = { [weak self] delta in
                guard let self, self.requestID == id, !Task.isCancelled else { return }
                if thinkingStartUptime == nil {
                    thinkingStartUptime = ProcessInfo.processInfo.systemUptime
                }
                self.conversation.appendToCurrentThinking(delta)
            }
            var settled = false
            do {
                let answer = try await operation(emitContent, emitThinking)
                guard let self, self.requestID == id, !Task.isCancelled else { return }
                if let start = thinkingStartUptime, thinkingDuration == nil {
                    thinkingDuration = max(0.1, ProcessInfo.processInfo.systemUptime - start)
                }
                self.conversation.finishCurrentReply(thinkingDurationSeconds: thinkingDuration)
                self.resultText = self.conversation.turns.last?.displayText ?? answer
                settled = true
                onComplete?(self.conversation)
            } catch {
                guard let self, self.requestID == id, !Task.isCancelled else { return }
                self.conversation.failCurrentReply()
                settled = true
                if !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                    self.errorMessage = error.localizedDescription
                }
            }
            guard let self, self.requestID == id, !Task.isCancelled, settled else { return }
            self.isLoading = false
            self.task = nil
        }
        task = newTask
        return newTask
    }

    func loadConversation(_ loaded: AICompanionConversation) {
        cancel()
        conversation = loaded
        resultText = loaded.turns.last(where: { $0.role == .assistant })?.displayText ?? ""
        errorMessage = nil
    }

    @discardableResult
    func prepareRegenerateLastTurn() -> AICompanionTurn? {
        cancel()
        errorMessage = nil
        return conversation.prepareRegenerateLastTurn()
    }

    func cancel() {
        requestID = UUID()
        task?.cancel()
        task = nil
        isLoading = false
    }

    /// Stops the stream but keeps the text already received, so a long answer is never lost.
    func stopStreaming() {
        requestID = UUID()
        task?.cancel()
        task = nil
        isLoading = false
        // Nothing arrived yet: drop the empty bubble instead of leaving a blank reply card behind.
        if conversation.turns.last?.displayText.isEmpty == true {
            conversation.failCurrentReply()
        } else {
            conversation.finishCurrentReply()
        }
        resultText = conversation.turns.last?.displayText ?? resultText
    }

    func resetConversation() {
        cancel()
        conversation.reset()
        resultText = ""
        errorMessage = nil
    }
}

/// Invalid/stale positions use the current-text fallback instead of constructing an inverted range.
func aiCompanionContextIndices(currentIndex: Int, chapterCount: Int, lookbackCount: Int) -> Range<Int> {
    guard currentIndex >= 0, currentIndex < chapterCount else { return 0..<0 }
    let lookback = min(max(lookbackCount, 1), 8) - 1
    let start = currentIndex > lookback ? currentIndex - lookback : 0
    return start..<(currentIndex + 1)
}
