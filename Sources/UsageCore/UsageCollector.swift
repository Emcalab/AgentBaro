import Foundation

public actor UsageCollector {
    /// Maximum age for stale cached fallback before surfacing the underlying error.
    public static let defaultMaxStaleAge: TimeInterval = 6 * 3600

    private let providers: [any AgentProvider]
    private let cacheStore: CacheStore
    private let maxStaleAge: TimeInterval
    private var inFlightTask: Task<UsageStoreSnapshot, Never>?

    public init(
        providers: [any AgentProvider] = [
            ClaudeProvider(),
            CodexProvider(),
            AntigravityProvider()
        ],
        cacheStore: CacheStore = CacheStore(),
        maxStaleAge: TimeInterval = UsageCollector.defaultMaxStaleAge
    ) {
        // Deduplicate providers by AgentKind to guarantee unique snapshot keys.
        var seen = Set<AgentKind>()
        self.providers = providers.filter { seen.insert($0.kind).inserted }
        self.cacheStore = cacheStore
        self.maxStaleAge = maxStaleAge
    }

    public nonisolated func loadCached() -> UsageStoreSnapshot? {
        cacheStore.load()
    }

    /// Refreshes all providers concurrently while coalescing overlapping refresh requests.
    public func refreshAll(clearBinaryCache: Bool = false) async -> UsageStoreSnapshot {
        if let existing = inFlightTask {
            return await existing.value
        }

        if clearBinaryCache {
            CommandRunner.shared.clearBinaryCache()
        }

        let task = Task<UsageStoreSnapshot, Never> {
            await self.performRefresh()
        }
        inFlightTask = task
        let result = await task.value
        inFlightTask = nil
        return result
    }

    private func performRefresh() async -> UsageStoreSnapshot {
        let now = Date()
        let previousStore = cacheStore.load()
        // Safe deduplication: never trap on corrupted caches with duplicate agent entries.
        let previousByAgent: [AgentKind: AgentUsageSnapshot] = Dictionary(
            (previousStore?.snapshots ?? []).map { ($0.agent, $0) },
            uniquingKeysWith: { first, second in
                first.updatedAt >= second.updatedAt ? first : second
            }
        )

        var fetchedByAgent: [AgentKind: AgentUsageSnapshot] = [:]

        await withTaskGroup(of: AgentUsageSnapshot.self) { group in
            for provider in providers {
                group.addTask {
                    await provider.fetchUsage()
                }
            }

            for await snapshot in group {
                fetchedByAgent[snapshot.agent] = snapshot
            }
        }

        let orderedSnapshots: [AgentUsageSnapshot] = providers.map { provider in
            let fresh = fetchedByAgent[provider.kind] ?? AgentUsageSnapshot(
                agent: provider.kind,
                state: .error,
                diagnostic: .collectionFailed
            )

            // 1. If an offline fallback returned stale local data (e.g. older ~/.codex JSONL)
            //    while CacheStore holds a fresher live snapshot within TTL, preserve the fresher snapshot.
            if fresh.state == .ready, fresh.isStale,
               let previous = previousByAgent[provider.kind],
               previous.state == .ready,
               previous.updatedAt > fresh.updatedAt,
               now.timeIntervalSince(previous.updatedAt) < maxStaleAge {
                return AgentUsageSnapshot(
                    agent: previous.agent,
                    state: .ready,
                    planName: previous.planName,
                    windows: previous.windows,
                    credit: previous.credit,
                    diagnostic: .staleFallback,
                    detailMessage: nil,
                    sourceDescription: previous.sourceDescription,
                    updatedAt: previous.updatedAt,
                    isStale: true
                )
            }

            // 2. Preserve recent cached usage on TRANSIENT errors only (respecting TTL and non-transient config errors).
            let isTransient = fresh.diagnostic?.isTransient ?? true
            if fresh.state == .error, isTransient,
               let previous = previousByAgent[provider.kind],
               previous.state == .ready,
               now.timeIntervalSince(previous.updatedAt) < maxStaleAge {
                return AgentUsageSnapshot(
                    agent: previous.agent,
                    state: .ready,
                    planName: previous.planName,
                    windows: previous.windows,
                    credit: previous.credit,
                    diagnostic: fresh.diagnostic ?? .staleFallback,
                    detailMessage: fresh.detailMessage,
                    sourceDescription: previous.sourceDescription,
                    updatedAt: previous.updatedAt,
                    isStale: true
                )
            }

            return fresh
        }

        // Only advance `lastUpdatedAt` if at least one provider returned fresh non-stale data;
        // otherwise retain the previous successful timestamp so the header doesn't misrepresent total failure.
        let freshReadyTimestamps = orderedSnapshots
            .filter { $0.state == .ready && !$0.isStale }
            .map(\.updatedAt)
        let effectiveLastUpdated = freshReadyTimestamps.max()
            ?? previousStore?.lastUpdatedAt
            ?? now

        let storeSnapshot = UsageStoreSnapshot(
            snapshots: orderedSnapshots,
            lastUpdatedAt: effectiveLastUpdated,
            lastAttemptAt: now
        )
        try? cacheStore.save(storeSnapshot)
        return storeSnapshot
    }
}
