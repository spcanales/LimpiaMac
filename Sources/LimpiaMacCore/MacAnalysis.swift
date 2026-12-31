import Foundation

public enum MacAnalysis {
    public static func scan(options: ReviewOptions?, cancellation: CancellationFlag,
                            now: Date = Date(), concurrent: Bool = true,
                            progress: @escaping @Sendable (WorkProgress) -> Void = { _ in }) async
        -> (ScanResult, SpaceReview?) {
        await run(categories: CleanupCatalog.categories(), review: options.map(ReviewEngine.init),
                  extra: options?.additionalRoots ?? [], cancellation: cancellation, now: now,
                  concurrent: concurrent, progress: progress)
    }

    static func run(categories: [CleanupCategory], review: ReviewEngine?, extra: [URL],
                    cancellation: CancellationFlag, now: Date, concurrent: Bool,
                    progress: @escaping @Sendable (WorkProgress) -> Void) async -> (ScanResult, SpaceReview?) {
        await withTaskCancellationHandler {
            guard let review else {
                return (CleanupEngine().scan(categories, cancellation: cancellation, now: now, progress: progress), nil)
            }

            // Separate sessions keep catalog precedence and inode sets independent.
            // The personal walk has no known denominator, so report indeterminate progress.
            let caches: @Sendable () -> ScanResult = {
                CleanupEngine().scan(categories, cancellation: cancellation, now: now) { update in
                    if update.completed < update.total {
                        progress(WorkProgress(label: "Cachés · " + update.label, completed: 0, total: 0))
                    }
                }
            }
            let personal: @Sendable () -> SpaceReview = {
                review.scan(additionalRoots: extra, cancellation: cancellation, now: now, progress: progress)
            }
            let result: ScanResult
            let files: SpaceReview
            if concurrent {
                async let left = caches()
                async let right = personal()
                (result, files) = await (left, right)
            } else {
                result = caches()
                files = personal()
            }
            if cancellation.isCancelled || result.cancelled || files.cancelled {
                return (ScanResult(categories: [], date: now, cancelled: true),
                        SpaceReview(files: [], reviewed: files.reviewed, issues: files.issues, cancelled: true))
            }
            progress(WorkProgress(label: "Análisis terminado", completed: 1, total: 1))
            return (result, files)
        } onCancel: {
            cancellation.cancel()
        }
    }
}
