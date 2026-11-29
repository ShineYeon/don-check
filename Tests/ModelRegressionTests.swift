import Foundation

private enum TestFailure: Error, CustomStringConvertible {
    case mismatch(String)

    var description: String {
        switch self {
        case .mismatch(let message): return message
        }
    }
}

@main
enum ModelRegressionTests {
    static func main() throws {
        try testMonthEndDates()
        try testLegacyAutomaticTransferData()
        try testV4RepositoryMigration()
        try testHolidayCalendarMatching()
        try testHolidayEventDateExpansion()
        try testQuietPeriodBeforeNextDepositTarget()
        try testDepositAndTransferAttentionDates()
        try testNoPhantomPreviousCycle()
        try testChecklistPagination()
        print("Model regression tests passed")
    }

    private static var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }()

    private static func testChecklistPagination() throws {
        for count in [0, 1, 2, 3, 7, 20] {
            let first = ChecklistPagination(count: count, requestedPage: 0)
            let indices = (0..<first.pageCount).flatMap {
                Array(ChecklistPagination(count: count, requestedPage: $0).range)
            }
            try expect(indices == Array(0..<count), "페이지를 넘기면 모든 항목을 중복·누락 없이 볼 수 있어야 합니다.")
        }
        let reduced = ChecklistPagination(count: 3, requestedPage: 3)
        try expect(reduced.page == 1 && Array(reduced.range) == [2],
                   "완료 체크로 항목이 줄면 마지막 유효 페이지로 이동해야 합니다.")
        try expect(ChecklistPagination(count: 0, requestedPage: 9).range.isEmpty,
                   "모두 완료한 페이지는 범위를 벗어나면 안 됩니다.")
        try expect(ChecklistPagination(count: 7, requestedPage: -1).page == 0,
                   "첫 페이지 이전으로 이동하면 안 됩니다.")
    }

    private static func date(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        hour: Int = 0,
        minute: Int = 0
    ) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        ))!
    }

    private static func dayKey(_ date: Date) -> String {
        CycleDate.dayKey(for: date, calendar: calendar)
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw TestFailure.mismatch(message) }
    }

    private static func monthEndItem() -> SavingsItem {
        SavingsItem(
            name: "말일 자동이체",
            amount: 100_000,
            debitDay: 1,
            reminderHour: 8,
            reminderMinute: 30,
            requiresAutomaticTransferConfirmation: true,
            automaticTransferDay: 15,
            automaticTransferUsesMonthEnd: true
        )
    }

    private static func testMonthEndDates() throws {
        let item = monthEndItem()

        let leapFebruary = CycleDate.automaticTransferDate(
            for: item,
            cycleStarting: date(2028, 2, 1),
            calendar: calendar
        )
        try expect(dayKey(leapFebruary) == "2028-02-29", "윤년 2월 말일은 29일이어야 합니다.")

        let april = CycleDate.automaticTransferDate(
            for: item,
            cycleStarting: date(2026, 4, 1),
            calendar: calendar
        )
        try expect(dayKey(april) == "2026-04-30", "4월 말일은 30일이어야 합니다.")

        let weekendFebruary = CycleDate.automaticTransferDate(
            for: item,
            cycleStarting: date(2026, 2, 1),
            calendar: calendar
        )
        try expect(dayKey(weekendFebruary) == "2026-03-02", "주말인 2월 말일은 다음 영업일이어야 합니다.")
        try expect(calendar.component(.hour, from: weekendFebruary) == 8, "영업일 보정 후 알림 시각을 유지해야 합니다.")
        try expect(calendar.component(.minute, from: weekendFebruary) == 30, "영업일 보정 후 알림 분을 유지해야 합니다.")

        let holidayAdjusted = CycleDate.automaticTransferDate(
            for: item,
            cycleStarting: date(2026, 2, 1),
            holidays: ["2026-03-02"],
            calendar: calendar
        )
        try expect(dayKey(holidayAdjusted) == "2026-03-03", "말일 이후 공휴일도 건너뛰어야 합니다.")
    }

    private static func testLegacyAutomaticTransferData() throws {
        let legacyItem = SavingsItem(
            name: "기존 항목",
            amount: 50_000,
            debitDay: 5,
            requiresAutomaticTransferConfirmation: true,
            automaticTransferDay: 10
        )
        let encoded = try JSONEncoder().encode(legacyItem)
        var object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        object.removeValue(forKey: "automaticTransferUsesMonthEnd")
        let legacyPayload = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(SavingsItem.self, from: legacyPayload)

        try expect(decoded.automaticTransferSchedule == .day(10), "기존 숫자 자동이체일은 그대로 복원되어야 합니다.")
        try expect(!decoded.automaticTransferUsesMonthEnd, "기존 데이터는 말일 옵션이 기본으로 꺼져야 합니다.")

        let monthEndDecoded = try JSONDecoder().decode(
            SavingsItem.self,
            from: JSONEncoder().encode(monthEndItem())
        )
        try expect(monthEndDecoded.automaticTransferSchedule == .monthEnd, "말일 옵션은 저장 후 복원되어야 합니다.")
    }

    private static func testV4RepositoryMigration() throws {
        let suiteName = "DonCheck.ModelRegressionTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let legacyItem = SavingsItem(
            name: "v4 항목",
            amount: 70_000,
            debitDay: 5,
            requiresAutomaticTransferConfirmation: true,
            automaticTransferDay: 12
        )
        let encoded = try JSONEncoder().encode(ChecklistData(items: [legacyItem]))
        var object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        var items = object["items"] as! [[String: Any]]
        items[0].removeValue(forKey: "automaticTransferUsesMonthEnd")
        object["items"] = items
        defaults.set(try JSONSerialization.data(withJSONObject: object), forKey: "checklist-data-v4")

        let loaded = ChecklistRepository(defaults: defaults).load()

        try expect(loaded.items.first?.automaticTransferSchedule == .day(12), "v4 숫자 자동이체일을 보존해야 합니다.")
        try expect(defaults.data(forKey: "checklist-data-v5") != nil, "migration 결과를 v5 key에 저장해야 합니다.")
    }

    private static func testHolidayCalendarMatching() throws {
        try expect(
            HolidayDateImport.matchesCalendar(title: "대한민국의 휴일"),
            "휴일이라는 한국어 캘린더 이름을 찾아야 합니다."
        )
        try expect(
            HolidayDateImport.matchesCalendar(title: "South Korea Public Holidays"),
            "영문 Public Holidays 캘린더를 찾아야 합니다."
        )
        try expect(
            HolidayDateImport.matchesCalendar(title: "대한민국", sourceTitle: "구독 공휴일"),
            "source 이름도 공휴일 판정에 사용해야 합니다."
        )
        try expect(
            !HolidayDateImport.matchesCalendar(title: "개인 일정"),
            "일반 캘린더를 공휴일로 오인하면 안 됩니다."
        )
    }

    private static func testHolidayEventDateExpansion() throws {
        let timedKeys = HolidayDateImport.dateKeys(
            startDate: date(2026, 5, 5, hour: 9),
            endDate: date(2026, 5, 5, hour: 10),
            calendar: calendar
        )
        try expect(timedKeys == ["2026-05-05"], "종일 플래그가 없는 당일 일정도 날짜를 추출해야 합니다.")

        let multiDayKeys = HolidayDateImport.dateKeys(
            startDate: date(2026, 10, 3),
            endDate: date(2026, 10, 5),
            calendar: calendar
        )
        try expect(
            multiDayKeys == ["2026-10-03", "2026-10-04"],
            "종일 일정의 종료일은 exclusive로 처리해야 합니다."
        )
    }

    private static func testNoPhantomPreviousCycle() throws {
        let newlyAdded = ChecklistData(items: [
            SavingsItem(name: "다음 목표일 대기", amount: 100, debitDay: 25,
                        createdAt: date(2026, 10, 5))
        ], payday: 25)
        try expect(newlyAdded.activeAttentionWindows(at: date(2026, 10, 5), calendar: calendar).isEmpty,
                   "10/5에 만든 항목에 9/25 일정을 소급해서 붙이면 안 됩니다.")
        try expect(newlyAdded.activeAttentionWindows(at: date(2026, 10, 25), calendar: calendar).count == 1,
                   "새 항목도 다음 목표일부터 정확히 한 번 표시해야 합니다.")
        let items = [
            SavingsItem(name: "KB손보", amount: 100, debitDay: 26,
                        requiresAutomaticTransferConfirmation: true, automaticTransferDay: 30,
                        createdAt: date(2026, 10, 25)),
            SavingsItem(name: "테스트", amount: 100, debitDay: 26,
                        createdAt: date(2026, 10, 25))
        ]
        var data = ChecklistData(items: items, payday: 25)
        try expect(data.activeAttentionWindows(at: date(2026, 10, 25), calendar: calendar).isEmpty,
                   "새 항목에 지난달 미완료를 생성하면 안 됩니다.")
        let windows = data.activeAttentionWindows(at: date(2026, 10, 30), calendar: calendar)
        try expect(windows.filter { $0.step == .deposit }.count == 2,
                   "두 항목의 입금은 4개가 아니라 2개여야 합니다.")
        try expect(windows.filter { $0.step == .automaticTransfer }.count == 1,
                   "완료 확인을 켠 KB손보만 이체·납부 대상이어야 합니다.")
        data.items[1].requiresAutomaticTransferConfirmation = true
        data.items[1].automaticTransferDay = 30
        try expect(data.activeAttentionWindows(at: date(2026, 10, 30), calendar: calendar)
            .filter { $0.step == .automaticTransfer }.count == 2,
                   "둘 다 완료 확인을 켜면 이체·납부 대상은 2개여야 합니다.")
        data.completions = items.flatMap { item in
            CompletionStep.allCases.map { step in
                CompletionRecord(itemID: item.id, cycleKey: data.cycleKey(for: date(2026, 10, 30), calendar: calendar),
                                 step: step, completedAt: date(2026, 10, 30))
            }
        }
        try expect(data.activeAttentionWindows(at: date(2026, 10, 30), calendar: calendar).isEmpty,
                   "완료 체크 뒤에는 과거 주기 항목이 되살아나면 안 됩니다.")
    }

    private static func testQuietPeriodBeforeNextDepositTarget() throws {
        // Check every quiet day, including dates before the next payday boundary.
        let item = SavingsItem(name: "월급일 입금", amount: 100_000, debitDay: 25,
                               createdAt: date(2026, 9, 1))
        let previousCycleKey = CycleDate.key(
            for: date(2026, 10, 1),
            payday: 25,
            calendar: calendar
        )
        let data = ChecklistData(
            items: [item],
            completions: [CompletionRecord(
                itemID: item.id,
                cycleKey: previousCycleKey,
                step: .deposit,
                completedAt: date(2026, 10, 1)
            )],
            payday: 25
        )

        for day in 1...24 {
            try expect(
                data.activeAttentionWindows(at: date(2026, 10, day, hour: 23), calendar: calendar).isEmpty,
                "10/\(day): 이전 주기 완료 후 목표일 전까지 알림이 없어야 합니다."
            )
        }
        let targetDayWindows = data.activeAttentionWindows(
            at: date(2026, 10, 25),
            calendar: calendar
        )
        try expect(
            targetDayWindows.count == 1 && targetDayWindows[0].step == .deposit,
            "다음 입금 목표일이 되면 새 주기의 입금 알림 대상이 생겨야 합니다."
        )
    }

    private static func testDepositAndTransferAttentionDates() throws {
        let item = SavingsItem(
            name: "목표일 분리",
            amount: 100_000,
            debitDay: 26,
            requiresAutomaticTransferConfirmation: true,
            automaticTransferDay: 30,
            createdAt: date(2026, 9, 1)
        )
        let previousCycleKey = CycleDate.key(
            for: date(2026, 10, 5),
            payday: 25,
            calendar: calendar
        )
        let data = ChecklistData(
            items: [item],
            completions: CompletionStep.allCases.map { step in
                CompletionRecord(
                    itemID: item.id,
                    cycleKey: previousCycleKey,
                    step: step,
                    completedAt: date(2026, 10, 5)
                )
            },
            payday: 25
        )

        for day in 5...25 {
            try expect(
                data.activeAttentionWindows(at: date(2026, 10, day, hour: 23), calendar: calendar).isEmpty,
                "10/\(day): 월급일과 무관하게 목표일 전에는 알림이 없어야 합니다."
            )
        }
        let depositDayWindows = data.activeAttentionWindows(
            at: date(2026, 10, 26),
            calendar: calendar
        )
        try expect(
            depositDayWindows.map(\.step) == [.deposit],
            "입금 목표일에는 입금 단계만 알림 대상이어야 합니다."
        )
        let transferDaySteps = Set(data.activeAttentionWindows(
            at: date(2026, 10, 30),
            calendar: calendar
        ).map(\.step))
        try expect(
            transferDaySteps == Set(CompletionStep.allCases),
            "자동이체일에는 미완료 입금과 자동이체 단계가 모두 알림 대상이어야 합니다."
        )
    }
}
