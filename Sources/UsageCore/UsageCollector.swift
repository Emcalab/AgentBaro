import Foundation

public final class UsageCollector: Sendable {
    private let providers: [any AgentProvider]
    private let cacheStore: CacheStore

    public init(
        providers: [any AgentProvider] = [
            ClaudeProvider(),
            CodexProvider(),
            AntigravityProvider()
        ],
        cacheStore: CacheStore = CacheStore()
    ) {
        self.providers = providers
        self.cacheStore = cacheStore
    }

    public func loadCached() -> UsageStoreSnapshot? {
        cacheStore.load()
    }

    public func refreshAll() async -> UsageStoreSnapshot {
        let previousByAgent: [AgentKind: AgentUsageSnapshot] = Dictionary(
            uniqueKeysWithValues: (cacheStore.load()?.snapshots ?? []).map { ($0.agent, $0) }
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
                detailMessage: "수집 결과를 받지 못했습니다."
            )

            // Preserve last known usage if a transient error occurs (e.g. offline / CLI timeout)
            if fresh.state == .error,
               let previous = previousByAgent[provider.kind],
               previous.state == .ready {
                return AgentUsageSnapshot(
                    agent: previous.agent,
                    state: .ready,
                    planName: previous.planName,
                    windows: previous.windows,
                    credit: previous.credit,
                    detailMessage: fresh.detailMessage ?? "갱신 실패 (마지막 성공 데이터 표시 중)",
                    sourceDescription: previous.sourceDescription,
                    updatedAt: previous.updatedAt,
                    isStale: true
                )
            }

            return fresh
        }

        let storeSnapshot = UsageStoreSnapshot(snapshots: orderedSnapshots, lastUpdatedAt: Date())
        try? cacheStore.save(storeSnapshot)
        return storeSnapshot
    }
}
