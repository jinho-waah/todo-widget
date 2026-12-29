import Foundation
import Observation

// 자정(또는 시간대·시스템 시계 변경)을 가로채 "오늘"에 의존하는 뷰를 다시 그리게 하는 시계.
//
// 이 앱은 LSUIElement 위젯이라 종일 떠 있는다. SwiftUI 는 추적 중인 의존성이 바뀔 때만
// body 를 재평가하므로, 화면을 켜 둔 채 자정이 지나도 `isDateInTomorrow` 같은 상대 날짜
// 표기("내일")가 갱신되지 않는다 — 어제 계산한 "내일" 이 그대로 남는다.
//
// 날짜에 의존하는 뷰가 `DayClock.shared.today` 를 읽으면 Observation 이 의존성으로 등록하고,
// 날이 바뀌는 순간 정확히 그 뷰들만 다시 그린다.
//
// 부수효과 싱글톤(RemindersSync/CalendarService/WidgetWindowChannel)과 달리 이건 읽기 전용
// 시계라, DateFormatters/`.userPreferred` 처럼 뷰가 직접 읽어도 된다(스토어 경유 불필요).
@MainActor
@Observable
final class DayClock {
    @ObservationIgnored static let shared = DayClock()

    /// 현재 날짜의 자정(startOfDay). 날이 바뀔 때마다 갱신되며, 이 값을 읽는 뷰는 자동 재렌더된다.
    private(set) var today: Date

    @ObservationIgnored private var observer: NSObjectProtocol?

    private init() {
        today = Calendar.current.startOfDay(for: Date())
        // NSCalendarDayChanged: 자정 롤오버·시간대·시스템 시계 변경 시 발송(기기가 자정에
        // 잠들어 있었다면 깨어날 때). 임의 스레드로 올 수 있어 메인 액터로 hop 한 뒤 갱신한다.
        observer = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged,
            object: nil,
            queue: nil
        ) { _ in
            Task { @MainActor in DayClock.shared.refresh() }
        }
    }

    /// 실제로 날짜가 바뀌었을 때만 갱신해 불필요한 무효화를 막는다.
    /// 절전/잠금으로 자정 알림을 놓쳤을 수 있으니 앱 활성화 시 직접 호출해도 안전(멱등).
    func refresh() {
        let start = Calendar.current.startOfDay(for: Date())
        if start != today { today = start }
    }
}
