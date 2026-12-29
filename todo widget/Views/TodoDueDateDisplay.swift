import SwiftUI

struct TodoDueDateDisplay: View {
    let dueDate: Date
    let isCompleted: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "calendar")
                .font(.system(size: 10, weight: .regular))

            Text(displayInfo.text)
                .font(displayInfo.font)
                .tracking(-0.05)
        }
        .foregroundStyle(displayInfo.color)
        .padding(.top, 4)
    }

    private var displayInfo: (text: String, color: Color, font: Font) {
        // DayClock.shared.today 를 읽어 Observation 의존성으로 등록 — 자정이 지나면
        // 위젯이 떠 있어도 "내일"→"오늘"→"지남" 으로 다시 그려진다.
        let offset = dayOffset(to: dueDate)

        if isCompleted {
            return (formattedDueDate(offset: offset, overdue: false), DesignTokens.textMetaCompleted, DesignTokens.dateFont)
        }
        if offset == 0 {
            return (formattedDueDate(offset: offset, overdue: false), DesignTokens.systemBlue, DesignTokens.dateFontEmphasized)
        }
        if offset < 0 {
            return (formattedDueDate(offset: offset, overdue: true), DesignTokens.systemRed, DesignTokens.dateFontEmphasized)
        }
        return (formattedDueDate(offset: offset, overdue: false), DesignTokens.textMeta, DesignTokens.dateFont)
    }

    /// 오늘 자정 기준 마감일까지의 정수 일수 차(0=오늘, 1=내일, -1=어제, <0=지남).
    private func dayOffset(to date: Date) -> Int {
        let calendar = Calendar.current
        let dueDay = calendar.startOfDay(for: date)
        return calendar.dateComponents([.day], from: DayClock.shared.today, to: dueDay).day ?? 0
    }

    private func formattedDueDate(offset: Int, overdue: Bool) -> String {
        var text: String
        switch offset {
        case -1, 0, 1: text = relativeDayString(daysFromToday: offset)
        default:       text = formattedDate(dueDate)
        }

        if let time = timeString(dueDate) {
            text += ", \(time)"
        }
        if overdue {
            text += overdueSuffix()
        }
        return text
    }

    private func relativeDayString(daysFromToday days: Int) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .full
        formatter.locale = .userPreferred
        return formatter.localizedString(from: DateComponents(day: days))
    }

    private func overdueSuffix() -> String {
        let code = Locale.userPreferred.language.languageCode?.identifier
        switch code {
        case "ko": return " 지남"
        default: return " overdue"
        }
    }

    private func formattedDate(_ date: Date) -> String {
        let calendar = Calendar.current
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: DayClock.shared.today)
        return DateFormatters.formatter(sameYear: sameYear).string(from: date)
    }

    private func timeString(_ date: Date) -> String? {
        let calendar = Calendar.current
        let components = calendar.dateComponents([.hour, .minute], from: date)
        guard components.hour != 0 || components.minute != 0 else { return nil }
        return date.formatted(.dateTime.hour().minute().locale(.userPreferred))
    }
}
