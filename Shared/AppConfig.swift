import Foundation

enum AppConfig {
    static let appGroupIdentifier = "group.com.heeyeon.DonCheck"
    static let notificationPrefix = "doncheck."
}

// Shared vocabulary for the app, widgets, and notification actions.
enum FundsText {
    static let schedule = "자금 일정"
    static let currentCycle = "이번 자금 주기"
    static let transfer = "이체·납부"
    static let transferComplete = "이체·납부 완료"
    static let remainingAmount = "남은 준비 금액"
}
