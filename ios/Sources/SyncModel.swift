import Foundation
import Observation
import PulsHealthSync

/// One server, every Health type, the whole history. All HealthKit reading,
/// uploading and retrying is done by `HealthSyncEngine`; this drives it and
/// mirrors its state for the screens.
@MainActor
@Observable
final class SyncModel {
    private(set) var isLoaded = false
    private(set) var serverURL: URL?
    private(set) var hasToken = false
    private(set) var statuses: [TypeSyncStatus] = []
    private(set) var wakes: [WakeRecord] = []
    private(set) var isConnecting = false
    private(set) var isSyncing = false
    private(set) var isDisconnecting = false
    /// The saved state could not be read (iPhone not unlocked since a restart).
    private(set) var stateUnreadable = false
    var message: String?

    @ObservationIgnored private let engine: HealthSyncEngine
    @ObservationIgnored private let scheduler: BackgroundSyncScheduler
    @ObservationIgnored private var startTask: Task<Void, Never>?
    /// The sync this app started itself, so that disconnecting can cancel it.
    @ObservationIgnored private var syncTask: Task<Bool, Never>?
    /// When the iOS 26 history task was handed to the system, until it ends.
    private var historyTaskSubmittedAt: Date?

    init() {
        let engine = HealthSyncEngine()
        self.engine = engine
        scheduler = BackgroundSyncScheduler(engine: engine)
    }

    // MARK: - State for the screens

    var isConnected: Bool { serverURL != nil && hasToken }

    var isBusy: Bool {
        isConnecting || isDisconnecting || isSyncing || historyTaskSubmittedAt != nil
            || statuses.contains { $0.activity.isRunning }
    }

    /// Rings are left out: without an Apple Watch they never report completion.
    private var historyTypes: [TypeSyncStatus] {
        statuses.filter { !HealthTypeCatalog.isActivitySummary($0.id) }
    }
    var historyDone: Int { historyTypes.count { $0.state.backfillComplete } }
    var historyTotal: Int { historyTypes.count }
    var historyComplete: Bool { historyTotal > 0 && historyDone == historyTotal }

    /// Health data cannot be read once the iPhone locks, which stops a long
    /// history upload. Only while one runs, so a dead server costs no battery.
    var keepsScreenOn: Bool { isConnected && isBusy && !historyComplete }

    var samplesUploaded: Int { statuses.reduce(0) { $0 + $1.state.totalSamplesExported } }
    var lastSync: Date? { statuses.compactMap(\.state.lastSyncAt).max() }
    var failures: [TypeSyncStatus] { statuses.filter { $0.state.lastError != nil } }

    // MARK: - Lifecycle

    func registerBackgroundTasks() {
        scheduler.register()
        if #available(iOS 26.0, *) { scheduler.registerContinuedBackfill() }
    }

    /// Safe to call repeatedly; everyone waits for the same first load.
    func start() async {
        if startTask == nil {
            startTask = Task { await self.load() }
        }
        await startTask?.value
    }

    private func load() async {
        stateUnreadable = await engine.store.isReadOnly
        if !stateUnreadable {
            // An iOS update can add Health types; pick them up.
            let saved = await engine.store.configuration
            if saved.serverURL != nil, saved.authToken != nil {
                let everything = Self.selectingEverything(saved)
                if everything != saved { await engine.configure(everything) }
                // Only disconnecting pauses. If the app was closed halfway,
                // the server is still paired, so carry on with it.
                if saved.isPaused { await engine.setPaused(false) }
                await engine.startObserving()
                await scheduler.ensureScheduled()
            }
        }
        await refresh()
        isLoaded = true
        Task { [weak self, engine] in
            for await _ in await engine.changes() { await self?.refresh() }
        }
    }

    func didEnterBackground() async {
        await start()
        guard isConnected else { return }
        await scheduler.ensureScheduled()
        await engine.store.persistNow()
    }

    private func refresh() async {
        let config = await engine.store.configuration
        let snapshot = await engine.snapshot()
        let recentWakes = await engine.wakeLog.recent(limit: 100)
        serverURL = config.serverURL
        hasToken = config.authToken != nil
        statuses = snapshot
        wakes = recentWakes.sorted { $0.startedAt > $1.startedAt }
        settleHistoryTask(launchTimedOut: false)
    }

    // MARK: - Connecting

    /// Every type this iOS offers, daily totals and averages for all that have
    /// them, and no date cut-off in practice.
    private static func selectingEverything(_ current: SyncConfiguration) -> SyncConfiguration {
        var config = current
        let calendar = Calendar(identifier: .gregorian)
        config.enabledTypes = Set(HealthTypeCatalog.all.map(\.identifier))
        // Readings can be entered or imported with old dates.
        config.startDate = DateComponents(calendar: calendar, year: 1990, month: 1, day: 1).date
            ?? .distantPast
        config.includeWorkoutRoutes = true
        config.includeWorkoutEnhancedData = true
        var daily = AggregateList(config.aggregates)
        daily.addDailyDefaults(for: config.enabledTypes)
        // Daily values are computed bucket by bucket, so they start with the
        // Health app itself (2014) instead of walking decades of empty days.
        let healthLaunch = DateComponents(calendar: calendar, year: 2014, month: 1, day: 1).date
        config.aggregates = daily.configs.map { aggregate in
            var aggregate = aggregate
            aggregate.startDate = aggregate.startDate ?? healthLaunch
            return aggregate
        }
        return config
    }

    func connect(pairingCode: String) async {
        switch PairingPayload.parse(pairingCode) {
        case .success(let pairing):
            await connect(url: pairing.serverURL, token: pairing.token, userID: pairing.userID)
        case .failure(let failure):
            message = failure.localizedDescription
        }
    }

    func connect(address: String, token: String) async {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            message = "Enter the server's token."
            return
        }
        switch ServerURLValidation.validate(address) {
        case .success(let url):
            await connect(url: url, token: token, userID: PulsDefaultUser.id)
        case .failure(let failure):
            message = failure.localizedDescription
        }
    }

    private func connect(url: URL, token: String, userID: String) async {
        await start()
        guard !stateUnreadable else { return }
        guard !isBusy else {
            message = "Health Sync is still finishing the last sync. Try again in a moment."
            return
        }
        isConnecting = true
        let connected = await setUp(url: url, token: token, userID: userID)
        isConnecting = false
        if connected { await sync(userInitiated: true) }
    }

    private func setUp(url: URL, token: String, userID: String) async -> Bool {
        let test = await ConnectionTester(baseURL: url, authToken: token, userID: userID).run()
        guard test.isSuccess else {
            message = test.message
            return false
        }
        var config = Self.selectingEverything(await engine.store.configuration)
        config.serverURL = url
        config.authToken = token
        config.userID = userID
        guard await engine.configure(config, confirmServerIdentity: true) else {
            message = "The connection could not be saved. Try again."
            return false
        }
        await requestHealthAccess()
        // Observing triggers a wake of its own; keep it off the types the
        // history upload is about to take.
        await engine.expectBackfill()
        await engine.startObserving()
        await scheduler.ensureScheduled()
        await refresh()
        return true
    }

    func requestHealthAccess() async {
        do {
            if try await engine.requestAuthorization() == .declined {
                message = "Health access was not allowed, so there is nothing to upload yet. You can allow it with Review Health Access."
            }
        } catch {
            message = error.localizedDescription
        }
    }

    /// Forgets the server on this iPhone. What was uploaded stays on the server.
    ///
    /// Works during a sync too: with a server that is gone, every type retries
    /// in turn and a sync can run for many minutes.
    func disconnect() async {
        guard !isConnecting, !isDisconnecting,
              let id = await engine.store.activeDestinationID else { return }
        isDisconnecting = true
        defer { isDisconnecting = false }
        // Pausing refuses every further upload, whoever started it, and stops
        // observing. Cancelling also ends the request that is waiting now.
        await engine.setPaused(true)
        syncTask?.cancel()
        do {
            try await unpairWhenIdle(id: id)
            _ = await syncTask?.value
            await engine.disableBackgroundDelivery()
            historyTaskSubmittedAt = nil
        } catch {
            message = error.localizedDescription
            await engine.setPaused(false)
            await engine.startObserving()
        }
        await refresh()
    }

    /// The engine refuses to unpair until the last running type has stopped. A
    /// request it cannot cancel times out after 60 seconds.
    private func unpairWhenIdle(id: UUID) async throws {
        let deadline = ContinuousClock.now + .seconds(90)
        while true {
            do {
                return try await engine.unpairDestination(id: id)
            } catch SavedDestinationError.busy where ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(300))
            }
        }
    }

    // MARK: - Syncing

    func sync(userInitiated: Bool) async {
        await start()
        guard isConnected, !isBusy else { return }
        // iOS 26 keeps a long upload the person started going after they leave
        // the app, with its own progress display.
        if userInitiated, !historyComplete, #available(iOS 26.0, *), submitHistoryTask() { return }

        isSyncing = true
        defer { isSyncing = false }
        // A backfill uploads several types at once; both resume where they stopped.
        let reason: SyncReason = historyComplete ? .incremental : .backfill
        let engine = self.engine
        let wake = await engine.beginWake(userInitiated ? .manual : .foreground)
        let task = Task {
            await BackgroundExecution.run("Health Sync") {
                await WakeScope.$current.withValue(wake) {
                    await engine.syncAllEnabled(reason: reason)
                }
            }
        }
        syncTask = task
        // Disconnecting may have begun while the wake was being recorded.
        if isDisconnecting { task.cancel() }
        let finished = await task.value
        syncTask = nil
        await engine.store.persistNow()
        await engine.finishWake(wake, outcome: finished ? .completed : .expired)
        await refresh()
    }

    @available(iOS 26.0, *)
    private func submitHistoryTask() -> Bool {
        guard scheduler.startContinuedBackfill() else { return false }
        let submittedAt = Date()
        historyTaskSubmittedAt = submittedAt
        Task { [weak self] in
            // In case iOS drops the task without running it.
            try? await Task.sleep(for: .seconds(120))
            guard let self, self.historyTaskSubmittedAt == submittedAt else { return }
            await self.refresh()
            self.settleHistoryTask(launchTimedOut: true)
        }
        return true
    }

    private func settleHistoryTask(launchTimedOut: Bool) {
        guard let submittedAt = historyTaskSubmittedAt else { return }
        let runs = wakes.filter { $0.trigger == .backgroundContinued && $0.startedAt >= submittedAt }
        let ended = runs.contains { $0.outcome != .running }
        if ended || (launchTimedOut && runs.isEmpty) { historyTaskSubmittedAt = nil }
    }
}
