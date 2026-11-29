import Foundation
import UserNotifications

enum NotificationScheduler {
    private struct AttentionKey: Hashable {
        let itemID: UUID
        let cycleKey: String
        let step: CompletionStep
    }

    static let depositCompleteAction = "DONCHECK_DEPOSIT_COMPLETE"
    static let automaticTransferCompleteAction = "DONCHECK_TRANSFER_COMPLETE"
    static let depositCategory = "DONCHECK_DEPOSIT_ITEM"
    static let automaticTransferCategory = "DONCHECK_TRANSFER_ITEM"
    static let legacyCompleteAction = "DONCHECK_COMPLETE"
    static let legacyCategory = "DONCHECK_ITEM"

    static func registerCategories() {
        let depositComplete = UNNotificationAction(
            identifier: depositCompleteAction,
            title: "입금 완료",
            options: []
        )
        let automaticTransferComplete = UNNotificationAction(
            identifier: automaticTransferCompleteAction,
            title: FundsText.transferComplete,
            options: []
        )
        let legacyComplete = UNNotificationAction(
            identifier: legacyCompleteAction,
            title: "입금 완료",
            options: []
        )
        let depositNotificationCategory = UNNotificationCategory(
            identifier: depositCategory,
            actions: [depositComplete],
            intentIdentifiers: [],
            options: []
        )
        let automaticTransferNotificationCategory = UNNotificationCategory(
            identifier: automaticTransferCategory,
            actions: [automaticTransferComplete],
            intentIdentifiers: [],
            options: []
        )
        let legacyNotificationCategory = UNNotificationCategory(
            identifier: legacyCategory,
            actions: [legacyComplete],
            intentIdentifiers: [],
            options: []
        )
        UNUserNotificationCenter.current().setNotificationCategories([
            depositNotificationCategory,
            automaticTransferNotificationCategory,
            legacyNotificationCategory
        ])
    }

    static func requestAuthorization() async -> Bool {
        registerCategories()
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func rescheduleAll(_ data: ChecklistData, now: Date = .now) async {
        let center = UNUserNotificationCenter.current()
        let existing = await center.pendingNotificationRequests()
        let ownIDs = existing.map(\.identifier).filter { $0.hasPrefix(AppConfig.notificationPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: ownIDs)

        let calendar = Calendar.current
        var candidates: [(Date, UNNotificationRequest)] = []
        let currentKey = data.cycleKey(for: now, calendar: calendar)
        for window in data.attentionWindows(around: now, calendar: calendar) {
            guard let item = data.items.first(where: { $0.id == window.itemID }),
                  let cycleStart = CycleDate.date(for: window.cycleKey, calendar: calendar)
            else { continue }
            let due = window.step == .deposit
                ? CycleDate.dueDate(for: item, cycleStarting: cycleStart, calendar: calendar)
                : CycleDate.automaticTransferDate(
                    for: item, cycleStarting: cycleStart,
                    holidays: data.holidayDateSet, calendar: calendar
                )
            candidates += requests(
                for: item, due: due, cycleKey: window.cycleKey, step: window.step,
                includeFollowUps: window.cycleKey == currentKey, now: now, calendar: calendar
            )
        }

        // iOS retains a limited number of pending local alerts. Keep the nearest ones.
        for (_, request) in candidates.sorted(by: { $0.0 < $1.0 }).prefix(60) {
            try? await center.add(request)
        }

        let activeWindows = data.activeAttentionWindows(at: now, calendar: calendar)
        let activeKeys = Set(activeWindows.map {
            AttentionKey(itemID: $0.itemID, cycleKey: $0.cycleKey, step: $0.step)
        })
        let delivered = await center.deliveredNotifications()
        let staleDeliveredIDs = delivered.compactMap { notification -> String? in
            let request = notification.request
            guard request.identifier.hasPrefix(AppConfig.notificationPrefix) else { return nil }
            guard let itemIDString = request.content.userInfo["itemID"] as? String,
                  let itemID = UUID(uuidString: itemIDString),
                  let cycleKey = request.content.userInfo["cycleKey"] as? String else {
                return request.identifier
            }
            let step = (request.content.userInfo["step"] as? String)
                .flatMap(CompletionStep.init(rawValue:)) ?? .deposit
            let key = AttentionKey(itemID: itemID, cycleKey: cycleKey, step: step)
            return activeKeys.contains(key) ? nil : request.identifier
        }
        center.removeDeliveredNotifications(withIdentifiers: staleDeliveredIDs)

        let remaining = Set(activeWindows.map(\.itemID)).count
        try? await center.setBadgeCount(remaining)
    }

    static func cancel(itemID: UUID, cycleKey: String, step: CompletionStep) async {
        let center = UNUserNotificationCenter.current()
        let prefix = identifierPrefix(itemID: itemID, cycleKey: cycleKey, step: step)
        let pending = await center.pendingNotificationRequests()
        let pendingIDs = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
        let delivered = await center.deliveredNotifications()
        let deliveredIDs = delivered.compactMap { notification -> String? in
            let request = notification.request
            if request.identifier.hasPrefix(prefix) {
                return request.identifier
            }
            let rawStep = request.content.userInfo["step"] as? String
            if step == .deposit,
               rawStep == nil,
               request.identifier.hasPrefix(itemCyclePrefix(itemID: itemID, cycleKey: cycleKey)) {
                return request.identifier
            }
            return nil
        }
        center.removePendingNotificationRequests(withIdentifiers: pendingIDs)
        center.removeDeliveredNotifications(withIdentifiers: deliveredIDs)
    }

    static func removeAllDeliveredNotifications() async {
        let center = UNUserNotificationCenter.current()
        let delivered = await center.deliveredNotifications()
        let ownIDs = delivered
            .map { $0.request.identifier }
            .filter { $0.hasPrefix(AppConfig.notificationPrefix) }
        center.removeDeliveredNotifications(withIdentifiers: ownIDs)
    }

    private static func requests(
        for item: SavingsItem,
        due: Date,
        cycleKey: String,
        step: CompletionStep,
        includeFollowUps: Bool,
        now: Date,
        calendar: Calendar
    ) -> [(Date, UNNotificationRequest)] {
        var dates: [(String, Date, String)] = []

        let dueBody = step == .deposit
            ? "오늘 입금 목표를 확인하세요"
            : "이체·납부가 완료됐는지 확인하세요"
        dates.append(("due", due, dueBody))

        if includeFollowUps && item.followUpCount > 0 {
            for day in 1...item.followUpCount {
                if let followUp = calendar.date(byAdding: .day, value: day, to: due) {
                    let body = step == .deposit
                        ? "아직 입금 완료하지 않은 항목이에요"
                        : "아직 이체·납부 완료를 확인하지 않은 항목이에요"
                    dates.append(("followup-\(day)", followUp, body))
                }
            }
        }

        return dates.compactMap { kind, date, body in
            guard date > now else { return nil }
            let content = UNMutableNotificationContent()
            content.title = item.name
            content.body = body
            content.sound = .default
            content.categoryIdentifier = step == .deposit
                ? depositCategory
                : automaticTransferCategory
            content.threadIdentifier = item.id.uuidString
            content.interruptionLevel = .timeSensitive
            content.userInfo = [
                "itemID": item.id.uuidString,
                "cycleKey": cycleKey,
                "step": step.rawValue
            ]

            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let request = UNNotificationRequest(
                identifier: identifierPrefix(itemID: item.id, cycleKey: cycleKey, step: step) + kind,
                content: content,
                trigger: trigger
            )
            return (date, request)
        }
    }

    private static func identifierPrefix(itemID: UUID, cycleKey: String, step: CompletionStep) -> String {
        itemCyclePrefix(itemID: itemID, cycleKey: cycleKey) + "\(step.rawValue)."
    }

    private static func itemCyclePrefix(itemID: UUID, cycleKey: String) -> String {
        "\(AppConfig.notificationPrefix)\(itemID.uuidString).\(cycleKey)."
    }
}
