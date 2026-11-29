import SwiftUI

struct ItemEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SavingsItem
    private let isNew: Bool
    private let onSave: (SavingsItem) -> Void

    init(item: SavingsItem?, onSave: @escaping (SavingsItem) -> Void) {
        let initial = item ?? SavingsItem(name: "", amount: 0, debitDay: 1)
        _draft = State(initialValue: initial)
        isNew = item == nil
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(FundsText.schedule) {
                    TextField("예: 공과금 또는 적금", text: $draft.name)
                    TextField("금액", value: $draft.amount, format: .number)
                        .keyboardType(.numberPad)
                }

                Section("완료 단계") {
                    Toggle("자동이체 후 완료 확인", isOn: $draft.requiresAutomaticTransferConfirmation)
                    if draft.requiresAutomaticTransferConfirmation {
                        Picker("자동이체일", selection: automaticTransferSchedule) {
                            ForEach(1...31, id: \.self) { day in
                                Text("매월 \(day)일")
                                    .tag(AutomaticTransferSchedule.day(day))
                            }
                            Text("매월 말일")
                                .tag(AutomaticTransferSchedule.monthEnd)
                        }
                        .pickerStyle(.menu)
                    }
                    Text(draft.requiresAutomaticTransferConfirmation
                         ? "주말·공휴일을 보정한 실제 자동이체일부터 이체·납부 완료 확인이 잠금화면과 Dynamic Island에 표시됩니다."
                         : "입금 완료만 체크하면 이 항목이 완료됩니다.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("매월 일정") {
                    Picker("입금 목표일", selection: $draft.debitDay) {
                        ForEach(1...31, id: \.self) { day in
                            Text("매월 \(day)일").tag(day)
                        }
                    }
                    .pickerStyle(.menu)
                    DatePicker(
                        "알림 시간",
                        selection: reminderTime,
                        displayedComponents: .hourAndMinute
                    )
                }

                Section("완료하지 않았을 때") {
                    Stepper(
                        draft.followUpCount == 0 ? "재알림 없음" : "이후 \(draft.followUpCount)일간 재알림",
                        value: $draft.followUpCount,
                        in: 0...7
                    )
                    Text("각 단계를 체크하면 해당 단계의 남은 알림은 자동으로 취소됩니다.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(isNew ? "자금 일정 추가" : "자금 일정 편집")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        onSave(draft)
                        dismiss()
                    }
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.amount <= 0)
                }
            }
        }
    }

    private var reminderTime: Binding<Date> {
        Binding {
            Calendar.current.date(from: DateComponents(hour: draft.reminderHour, minute: draft.reminderMinute)) ?? .now
        } set: { value in
            let components = Calendar.current.dateComponents([.hour, .minute], from: value)
            draft.reminderHour = components.hour ?? 8
            draft.reminderMinute = components.minute ?? 0
        }
    }

    private var automaticTransferSchedule: Binding<AutomaticTransferSchedule> {
        Binding {
            draft.automaticTransferSchedule
        } set: { value in
            draft.automaticTransferSchedule = value
        }
    }
}
