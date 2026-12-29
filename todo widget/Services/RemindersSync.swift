import AppKit
import EventKit
import OSLog
import SwiftData
import SwiftUI

// 로컬 SwiftData (Todo) ↔ macOS 미리 알림(EKReminder) 양방향 동기화.
//
// RemindersSync 는 앱에서 호출하는 facade 역할만 맡고, EventKit 접근은
// RemindersEventStore, 로컬-원격 병합은 RemindersReconciler 에 위임한다.
@MainActor
@Observable
final class RemindersSync {
    @ObservationIgnored static let shared = RemindersSync()

    @ObservationIgnored let eventStore = RemindersEventStore()
    @ObservationIgnored private let reconciler = RemindersReconciler()
    @ObservationIgnored private weak var modelContext: ModelContext?
    @ObservationIgnored var observer: NSObjectProtocol?
    @ObservationIgnored var isRequestingAccess = false

    var status: RemindersSyncStatus = .unknown
    var lastRequestError: String?

    @ObservationIgnored private(set) var isApplyingRemoteChange = false

    /// 이번 세션에서 한 번이라도 접근이 확인됐는지 (grant 성공 또는 fetch 성공).
    /// 디버그(ad-hoc 서명) 빌드에선 grant 후에도 `authorizationStatus` 가 계속 `.notDetermined`
    /// 로 보고되는 TCC 버그가 있어, 이 플래그가 켜진 뒤엔 일시적 `.notDetermined` 읽기로
    /// 권한을 깎아내리지 않는다 (배너가 계속 다시 뜨는 "권한 풀림" 증상 방지). 세션 한정 —
    /// 새 실행마다 false 로 시작해 실제 권한 상태를 다시 확인한다.
    @ObservationIgnored var accessConfirmed = false

    /// 이번 세션에서 권한 확인 후 EKEventStore 를 한 번 새로 만들었는지.
    /// EKEventStore 는 생성 시점의 권한 상태를 캐시한다. 앱 시작 시 이미 .fullAccess 라도
    /// init 시점에 만들어진 store 가 미리알림/리스트를 0개로 보는 경우가 있어(연동 안 됨),
    /// granted 로 확인되면 경로와 무관하게 store 를 한 번 재생성한다. 세션당 1회.
    @ObservationIgnored var storeActivated = false

    private init() {}

    /// granted 확정 시 호출 — 캐시된(권한 이전) store 를 새로 만들어 캘린더/미리알림이 보이게 한다.
    func activateStoreIfNeeded() {
        guard !storeActivated else { return }
        storeActivated = true
        resetEventStoreAfterPermissionChange()
    }

    func start(with context: ModelContext) {
        modelContext = context
        Task { await bootstrap(requestIfNeeded: false) }
    }

    func refresh() async {
        guard !isRequestingAccess else { return }
        await bootstrap(requestIfNeeded: false)
    }

    func requestAccessFromUser() async {
        await bootstrap(requestIfNeeded: true)
    }

    var defaultListID: String? {
        eventStore.defaultListID
    }

    func availableLists() -> [ReminderList] {
        eventStore.availableLists()
    }

    func createList(named title: String, color: NSColor) async -> String? {
        await eventStore.createList(named: title, color: color)
    }

    func color(forListID listID: String?) -> Color? {
        eventStore.color(forListID: listID)
    }

    func move(_ todo: Todo, toListID listID: String?) async {
        todo.reminderListID = listID
        await push(todo)
    }

    func pullAndReconcile() async {
        guard eventStore.hasAccess, let modelContext else {
            remindersLog.debug("pullAndReconcile skipped — hasAccess=\(self.eventStore.hasAccess, privacy: .public)")
            return
        }

        guard let reminders = await eventStore.fetchAllReminders() else {
            remindersLog.warning("pull skipped — reminders fetch returned nil")
            return
        }
        // fetch 성공 = 접근이 실제로 동작함 (authorizationStatus 가 거짓으로 .notDetermined 를
        // 보고하더라도). 이후 일시적 .notDetermined 읽기로 권한이 풀리지 않게 한다.
        accessConfirmed = true
        remindersLog.info("pull — \(reminders.count) reminders across \(self.eventStore.calendarCount) reminder lists")

        isApplyingRemoteChange = true
        defer { isApplyingRemoteChange = false }

        await reconciler.reconcile(
            reminders: reminders,
            in: modelContext,
            pushUnsyncedTodo: { [weak self] todo in
                await self?.push(todo, skipGuard: true)
            }
        )
    }

    func push(_ todo: Todo) async {
        await push(todo, skipGuard: false)
    }

    func delete(reminderID: String?) async {
        eventStore.delete(reminderID: reminderID)
    }

    private func bootstrap(requestIfNeeded: Bool) async {
        switch await resolveAccess(requestIfNeeded: requestIfNeeded) {
        case .granted:
            break
        case .blocked:
            return
        }

        do {
            try eventStore.ensureDefaultCalendar()
        } catch {
            remindersLog.error("ensureCalendar failed: \(String(describing: error), privacy: .public)")
            return
        }

        installStoreChangeObserverIfNeeded()
        await pullAndReconcile()
    }

    private func push(_ todo: Todo, skipGuard: Bool) async {
        guard eventStore.hasAccess else {
            remindersLog.debug("push skipped — no access (todo='\(todo.title, privacy: .public)')")
            return
        }
        if !skipGuard, isApplyingRemoteChange { return }
        if todo.title.trimmingCharacters(in: .whitespaces).isEmpty { return }

        do {
            try eventStore.save(todo)
        } catch RemindersEventStoreError.missingCalendar {
            remindersLog.warning("push skipped — no resolved calendar (todo='\(todo.title, privacy: .public)')")
        } catch {
            remindersLog.error("store.save failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func installStoreChangeObserverIfNeeded() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            remindersLog.debug("EKEventStoreChanged received")
            Task { @MainActor in await self?.pullAndReconcile() }
        }
    }

    func resetEventStoreAfterPermissionChange() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = nil
        eventStore.recreateStore()
    }
}
