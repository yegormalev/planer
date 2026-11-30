import WidgetKit
import SwiftUI
import AppIntents

// Виджет «Сегодня»: дела дня из облака планера, отметки прямо на рабочем столе.

// MARK: - Действия

struct ToggleItemIntent: AppIntent {
    static var title: LocalizedStringResource = "Отметить дело"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Дело")
    var itemID: String

    @Parameter(title: "Сделано")
    var done: Bool

    init() {}

    init(itemID: String, done: Bool) {
        self.itemID = itemID
        self.done = done
    }

    func perform() async throws -> some IntentResult {
        var p = PlanerStore.pending
        p[itemID] = done
        PlanerStore.pending = p           // отметка видна сразу, даже без интернета
        try? await PlanerAPI.sync()       // если сети нет, уйдёт в облако при следующем обновлении
        return .result()
    }
}

struct RefreshIntent: AppIntent {
    static var title: LocalizedStringResource = "Обновить планер"
    static var isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        try? await PlanerAPI.sync()
        return .result()
    }
}

// MARK: - Настройки виджета

enum WidgetTheme: String, AppEnum {
    case system
    case light
    case dark
    case clear

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Оформление"
    static var caseDisplayRepresentations: [WidgetTheme: DisplayRepresentation] = [
        .system: "Как в системе",
        .light: "Светлое",
        .dark: "Тёмное",
        .clear: "Прозрачное"
    ]
}

struct PlanerWidgetConfig: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Настройки виджета"
    static var description = IntentDescription("Оформление виджета планера.")

    @Parameter(title: "Оформление", default: .system)
    var theme: WidgetTheme
}

// MARK: - Расписание обновлений

struct PlanerEntry: TimelineEntry {
    let date: Date
    let snap: DaySnapshot
    var theme: WidgetTheme = .system
}

struct PlanerProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> PlanerEntry {
        PlanerEntry(date: Date(), snap: .sample())
    }

    func snapshot(for configuration: PlanerWidgetConfig, in context: Context) async -> PlanerEntry {
        let now = Date()
        let snap = PlanerStore.snapshot(for: now)
        return PlanerEntry(date: now, snap: context.isPreview && !snap.signedIn ? .sample(now) : snap, theme: configuration.theme)
    }

    func timeline(for configuration: PlanerWidgetConfig, in context: Context) async -> Timeline<PlanerEntry> {
        try? await PlanerAPI.sync()
        let now = Date()
        let snap = PlanerStore.snapshot(for: now)
        let reload = min(now.addingTimeInterval(15 * 60),
                         Calendar.current.startOfDay(for: now).addingTimeInterval(86400 + 5))
        // Отдельный кадр на начало и конец каждого дела, чтобы «Сейчас» и «Далее» менялись вовремя.
        var moments: Set<Date> = []
        for item in snap.items where !item.done {
            for m in [item.startMin, item.endMin ?? item.startMin.map({ $0 + 30 })] {
                guard let m else { continue }
                let d = Day.date(on: now, minutes: m)
                if d > now && d < reload { moments.insert(d) }
            }
        }
        let entries = ([now] + moments.sorted()).map { PlanerEntry(date: $0, snap: snap, theme: configuration.theme) }
        return Timeline(entries: entries, policy: .after(reload))
    }
}

// MARK: - Виджеты

struct PlanerWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: PlanerConfig.widgetKind, intent: PlanerWidgetConfig.self, provider: PlanerProvider()) { entry in
            Themed(theme: entry.theme) { PlanerWidgetView(entry: entry) }
        }
        .configurationDisplayName("Планер: сегодня")
        .description("Дела на сегодня с отметками, урок дня и быстрая заметка.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct NotesWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: PlanerConfig.notesWidgetKind, intent: PlanerWidgetConfig.self, provider: PlanerProvider()) { entry in
            Themed(theme: entry.theme) { NotesWidgetView(entry: entry) }
        }
        .configurationDisplayName("Планер: заметки")
        .description("Последние заметки и кнопка новой заметки.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct PlanerWidgetBundle: WidgetBundle {
    var body: some Widget {
        PlanerWidget()
        NotesWidget()
    }
}

/// Применяет выбранное оформление: цвета текста и фон виджета.
struct Themed<Content: View>: View {
    @Environment(\.colorScheme) private var system
    let theme: WidgetTheme
    private let content: Content

    init(theme: WidgetTheme, @ViewBuilder content: () -> Content) {
        self.theme = theme
        self.content = content()
    }

    private var scheme: ColorScheme {
        switch theme {
        case .system: return system
        case .light: return .light
        case .dark, .clear: return .dark
        }
    }

    var body: some View {
        content
            .shadow(color: Color.black.opacity(theme == .clear ? 0.45 : 0), radius: 3, y: 1)   // на прозрачном фоне текст читается поверх обоев
            .environment(\.colorScheme, scheme)
            .environment(\.locale, planerLocale)
            .containerBackground(for: .widget) {
                if theme == .clear {
                    Color.clear
                } else {
                    WidgetBackdrop(scheme: scheme)
                }
            }
    }
}

struct WidgetBackdrop: View {
    let scheme: ColorScheme

    var body: some View {
        ZStack {
            LinearGradient(colors: scheme == .dark ? [Color(hex: 0x1b1e2a), Color(hex: 0x0d0f14)] : [Color.white, Color(hex: 0xeeefff)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle()
                .fill(Palette.accent2.opacity(scheme == .dark ? 0.28 : 0.16))
                .frame(width: 180, height: 180)
                .blur(radius: 50)
                .offset(x: 90, y: -80)
        }
    }
}

/// Кнопка-плашка внизу виджета.
struct Pill<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 5) { content }
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Palette.accent.opacity(0.2), in: Capsule())
    }
}

struct NotesWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PlanerEntry

    var body: some View {
        let small = family == .systemSmall
        let notes = Array(entry.snap.notes.prefix(small ? 3 : 4))
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Заметки")
                    .font(.system(size: 13, weight: .bold))
                Spacer()
                Link(destination: PlanerLink.note) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(Palette.accent.opacity(0.2), in: Circle())
                }
            }
            if !entry.snap.signedIn {
                Text("Откройте приложение «Планер» и войдите.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else if notes.isEmpty {
                Text("Заметок пока нет. Нажмите, чтобы написать первую.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(notes) { note in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(Color(hex: PlanCategory.find(note.cat).hex))
                            .frame(width: 3, height: 15)
                        Text(note.headline)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .layoutPriority(1)
                        if !small && !note.body.isEmpty {
                            Text(note.body)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .transition(.asymmetric(insertion: .push(from: .top), removal: .opacity))
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.spring(response: 0.5, dampingFraction: 0.82), value: notes.map { $0.id })
        .widgetURL(PlanerLink.note)       // в маленьком виджете нажатие в любом месте открывает новую заметку
    }
}

struct PlanerWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PlanerEntry

    private var snap: DaySnapshot { entry.snap }

    var body: some View {
        Group {
            if !snap.signedIn {
                Notice(icon: "person.crop.circle.badge.plus", title: "Войдите в планер", text: "Откройте приложение «Планер» на этом Mac и войдите под своей почтой.")
            } else if !snap.hasData {
                Notice(icon: "arrow.triangle.2.circlepath", title: "Загружаю дела", text: "Нужен интернет. Данные появятся через минуту.")
            } else {
                switch family {
                case .systemSmall: small
                case .systemMedium: medium
                default: large
                }
            }
        }
    }

    // Маленький: кольцо дня и ближайшее дело
    private var small: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                RingCounter(done: snap.doneCount, total: snap.total, lineWidth: 7, fontSize: 19)
                    .frame(width: 62, height: 62)
                    .widgetAccentable()
                Spacer()
                refreshButton
            }
            Spacer(minLength: 0)
            if let item = snap.current(at: entry.date) ?? snap.next(at: entry.date) ?? snap.ordered.first(where: { !$0.done }) {
                Text(caption(for: item))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Palette.accent)
                    .textCase(.uppercase)
                Text(item.title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2)
                    .id(item.id)
                    .transition(.push(from: .bottom))
                if !item.timeText.isEmpty {
                    Text(item.timeText)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(snap.total == 0 ? "Дел нет" : "Всё сделано")
                    .font(.system(size: 14, weight: .semibold))
                Text(snap.total == 0 ? "Свободный день" : "Отличный день")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // Средний: кольцо слева, список справа
    private var medium: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                RingCounter(done: snap.doneCount, total: snap.total, lineWidth: 8, fontSize: 21)
                    .frame(width: 72, height: 72)
                    .widgetAccentable()
                Spacer(minLength: 0)
                Text(planerDateTitle(entry.date))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 84, alignment: .leading)
            VStack(alignment: .leading, spacing: 7) {
                list(limit: 3, fontSize: 13)
                    .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
                    .clipped()
                quickBar(compact: true)
                    .layoutPriority(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // Большой: шапка, ближайшее дело с обратным отсчётом, длинный список
    private var large: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                RingCounter(done: snap.doneCount, total: snap.total, lineWidth: 7, fontSize: 17)
                    .frame(width: 56, height: 56)
                    .widgetAccentable()
                VStack(alignment: .leading, spacing: 2) {
                    Text(planerDateTitle(entry.date))
                        .font(.system(size: 16, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(summary)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                Spacer(minLength: 0)
                refreshButton
            }
            nowBanner
            // Список сжимается первым, чтобы нижняя строка с уроком и заметкой всегда помещалась.
            list(limit: nowBannerItem == nil ? 7 : 5, fontSize: 13)
                .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
                .clipped()
            quickBar(compact: false)
                .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // Нижняя строка: урок дня и быстрая заметка
    private func quickBar(compact: Bool) -> some View {
        HStack(spacing: 6) {
            if let lesson = snap.lesson {
                Link(destination: PlanerLink.open(lesson.url)) {
                    Pill {
                        Image(systemName: "graduationcap.fill")
                        Text(compact ? lesson.title : "\(lesson.caption): \(lesson.title)")
                    }
                }
            }
            Spacer(minLength: 0)
            Link(destination: PlanerLink.note) {
                Pill {
                    Image(systemName: "square.and.pencil")
                    if !compact || snap.lesson == nil { Text("Заметка") }
                }
            }
        }
    }

    private var summary: String {
        if snap.total == 0 { return "На сегодня дел нет" }
        let left = snap.total - snap.doneCount
        return left == 0 ? "Всё сделано" : "Осталось: \(left) из \(snap.total)"
    }

    private var nowBannerItem: PlanItem? {
        snap.current(at: entry.date) ?? snap.next(at: entry.date)
    }

    @ViewBuilder
    private var nowBanner: some View {
        if let item = nowBannerItem {
            let isNow = snap.current(at: entry.date)?.id == item.id
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(isNow ? "Сейчас" : "Далее")
                        .font(.system(size: 9, weight: .bold))
                        .textCase(.uppercase)
                        .opacity(0.85)
                    Text(item.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if let target = countdownTarget(item, isNow: isNow), target > entry.date {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(isNow ? "до конца" : "через")
                            .font(.system(size: 9, weight: .bold))
                            .textCase(.uppercase)
                            .opacity(0.85)
                        // Системный таймер: единственная анимация виджета, которая идёт непрерывно.
                        Text(timerInterval: entry.date...target, countsDown: true)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .multilineTextAlignment(.trailing)
                            .frame(width: 64, alignment: .trailing)
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Palette.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .id(item.id + (isNow ? "-now" : "-next"))
            .transition(.push(from: .trailing))
        }
    }

    private func countdownTarget(_ item: PlanItem, isNow: Bool) -> Date? {
        guard let s = item.startMin else { return nil }
        return Day.date(on: entry.date, minutes: isNow ? (item.endMin ?? s + 30) : s)
    }

    private func caption(for item: PlanItem) -> String {
        if snap.current(at: entry.date)?.id == item.id { return "Сейчас" }
        if snap.next(at: entry.date)?.id == item.id { return "Далее" }
        return "Сегодня"
    }

    private func list(limit: Int, fontSize: CGFloat) -> some View {
        let all = snap.ordered
        let shown = Array(all.prefix(all.count > limit ? limit - 1 : limit))
        let currentID = snap.current(at: entry.date)?.id
        return VStack(alignment: .leading, spacing: 7) {
            if all.isEmpty {
                Spacer(minLength: 0)
                Notice(icon: "sparkles", title: "На сегодня дел нет", text: "Добавьте дело в планере, и оно появится здесь.")
                Spacer(minLength: 0)
            } else {
                ForEach(shown) { item in
                    HStack(spacing: 7) {
                        Button(intent: ToggleItemIntent(itemID: item.id, done: !item.done)) {
                            CheckGlyph(done: item.done, color: item.color, size: fontSize + 4)
                        }
                        .buttonStyle(.plain)
                        ItemLabel(item: item, isCurrent: item.id == currentID, fontSize: fontSize)
                    }
                    .transition(.asymmetric(insertion: .push(from: .bottom), removal: .opacity))
                }
                if all.count > shown.count {
                    Text("и ещё \(all.count - shown.count)")
                        .font(.system(size: fontSize - 2, weight: .medium))
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.spring(response: 0.5, dampingFraction: 0.82), value: all.map { $0.id + ($0.done ? "1" : "0") })
    }

    private var refreshButton: some View {
        Button(intent: RefreshIntent()) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Color.primary.opacity(0.07), in: Circle())
        }
        .buttonStyle(.plain)
    }
}

struct Notice: View {
    let icon: String
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Palette.gradient)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
