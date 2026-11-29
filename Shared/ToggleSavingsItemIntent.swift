import ActivityKit
import AppIntents
import Foundation
import WidgetKit

struct ChangeChecklistPageIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "자금 일정 페이지 변경"

    @Parameter(title: "Live Activity ID") var activityID: String
    @Parameter(title: "페이지") var page: Int

    init() {}

    init(activityID: String, page: Int) {
        self.activityID = activityID
        self.page = page
    }

    func perform() async throws -> some IntentResult {
        guard let activity = Activity<SavingsChecklistAttributes>.activities.first(where: {
            $0.id == activityID && ($0.activityState == .active || $0.activityState == .stale)
        }) else { return .result() }
        var state = activity.content.state
        state.page = page
        state.page = state.pagination.page
        await activity.update(ActivityContent(state: state, staleDate: activity.content.staleDate))
        return .result()
    }
}

struct ToggleSavingsItemIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "자금 일정 완료 변경"
    static var description = IntentDescription("현재 자금 주기 항목의 완료 상태를 변경합니다.")

    @Parameter(title: "항목 ID") var itemID: String
    @Parameter(title: "주기") var cycleKey: String
    @Parameter(title: "완료 단계") var step: String
    @Parameter(title: "완료") var nextValue: Bool

    init() {}

    init(itemID: String, cycleKey: String, step: CompletionStep, nextValue: Bool) {
        self.itemID = itemID
        self.cycleKey = cycleKey
        self.step = step.rawValue
        self.nextValue = nextValue
    }

    func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: itemID),
              let completionStep = CompletionStep(rawValue: step) else { return .result() }
        let data = ChecklistRepository.shared.setCompletion(
            itemID: id,
            cycleKey: cycleKey,
            step: completionStep,
            isComplete: nextValue
        )
        if nextValue {
            await NotificationScheduler.cancel(itemID: id, cycleKey: cycleKey, step: completionStep)
        }
        await NotificationScheduler.rescheduleAll(data)
        await LiveActivityManager.refresh(data)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
