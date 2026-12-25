import Foundation

/// Outcome of the actual transfer report, separate from progress reaching 100%.
/// A successful Result can still contain skipped sources or recovery warnings.
struct TransferOutcome: Equatable {
    enum Termination: Equatable { case returned, cancelled, failed }
    enum Kind: Equatable { case complete, skipped, partial, cancelled, needsReview, failed }

    let requested: Int
    let completed: Int
    let skipped: Int
    let warningCount: Int
    let termination: Termination

    init(requested: Int, report: FileTransferReport, termination: Termination) {
        self.requested = max(0, requested)
        completed = report.destinations.count
        skipped = report.skipped.count
        warningCount = report.cleanupWarnings.count
        self.termination = termination
    }

    init(requested: Int, result: Result<FileTransferReport, Error>) {
        switch result {
        case .success(let report):
            self.init(requested: requested, report: report, termination: .returned)
        case .failure(let error):
            let failure = error as? FileTransferFailure
            let cancelled = failure?.isCancelled == true || (error as? CocoaError)?.code == .userCancelled
            self.init(requested: requested, report: failure?.report ?? FileTransferReport(),
                      termination: cancelled ? .cancelled : .failed)
        }
    }

    var unfinished: Int { max(0, requested - completed - skipped) }

    var kind: Kind {
        if termination == .failed { return .failed }
        // Warnings may include a preserved recovery copy, even after cancellation.
        if warningCount > 0 { return .needsReview }
        if termination == .cancelled { return .cancelled }
        if completed == 0, (requested == 0 || skipped == requested) { return .skipped }
        if completed != requested || skipped > 0 { return .partial }
        return .complete
    }
}

/// Aggregate one burst of queued/concurrent transfers, from first add until the
/// last finishes. Independent of retained UI history and completion order.
struct TransferBatchOutcome: Equatable {
    private(set) var tasks = 0
    private(set) var requested = 0
    private(set) var completed = 0
    private(set) var skipped = 0
    private(set) var unfinished = 0
    private(set) var warningCount = 0
    private(set) var failedTasks = 0
    private(set) var cancelledTasks = 0
    private(set) var nonCompleteTasks = 0

    mutating func record(_ outcome: TransferOutcome) {
        tasks += 1
        requested += outcome.requested
        completed += outcome.completed
        skipped += outcome.skipped
        unfinished += outcome.unfinished
        warningCount += outcome.warningCount
        if outcome.termination == .failed { failedTasks += 1 }
        if outcome.termination == .cancelled { cancelledTasks += 1 }
        if outcome.kind != .complete { nonCompleteTasks += 1 }
    }

    var kind: TransferOutcome.Kind {
        if failedTasks > 0 { return .failed }
        if warningCount > 0 { return .needsReview }
        if cancelledTasks > 0 {
            return cancelledTasks == tasks ? .cancelled : .partial
        }
        if completed == 0, (requested == 0 || skipped == requested) { return .skipped }
        if nonCompleteTasks > 0 || completed != requested || skipped > 0 { return .partial }
        return .complete
    }
}
