import SwiftUI

// Общие элементы оформления приложения и виджета. Цвета взяты из веб-планера.

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xff) / 255,
                  green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255,
                  opacity: 1)
    }
}

enum Palette {
    static let accent = Color(hex: 0x6a6af4)
    static let accent2 = Color(hex: 0x9a6cf8)
    static let ok = Color(hex: 0x2fb574)

    static var gradient: LinearGradient {
        LinearGradient(colors: [accent, accent2], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

extension PlanItem {
    var color: Color { Color(hex: category.hex) }
}

/// Кольцо прогресса дня. Заполнение плавно доезжает до нового значения.
struct ProgressRing: View {
    var progress: Double
    var lineWidth: CGFloat = 8

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.1), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(progress, 0.0001), 1))
                .stroke(progress >= 1 ? AnyShapeStyle(Palette.ok) : AnyShapeStyle(Palette.gradient),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.spring(response: 0.7, dampingFraction: 0.75), value: progress)
        }
    }
}

/// Кольцо с числом сделанных дел внутри.
struct RingCounter: View {
    var done: Int
    var total: Int
    var lineWidth: CGFloat = 8
    var fontSize: CGFloat = 20

    var body: some View {
        ZStack {
            ProgressRing(progress: total == 0 ? 0 : Double(done) / Double(total), lineWidth: lineWidth)
            if total > 0 && done == total {
                Image(systemName: "checkmark")
                    .font(.system(size: fontSize, weight: .bold))
                    .foregroundStyle(Palette.ok)
                    .transition(.scale.combined(with: .opacity))
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text("\(done)")
                        .font(.system(size: fontSize, weight: .bold, design: .rounded))
                        .contentTransition(.numericText(value: Double(done)))
                    Text("/\(total)")
                        .font(.system(size: fontSize * 0.55, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.7), value: done)
    }
}

/// Кружок-галочка. Смена состояния перерисовывается символьной анимацией.
struct CheckGlyph: View {
    var done: Bool
    var color: Color
    var size: CGFloat = 17

    var body: some View {
        Image(systemName: done ? "checkmark.circle.fill" : "circle")
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(done ? AnyShapeStyle(color) : AnyShapeStyle(Color.secondary.opacity(0.7)))
            .contentTransition(.symbolEffect(.replace))
            .animation(.spring(response: 0.35, dampingFraction: 0.6), value: done)
    }
}

/// Название дела и время. Сделанное дело зачёркивается и бледнеет.
struct ItemLabel: View {
    let item: PlanItem
    var isCurrent: Bool = false
    var fontSize: CGFloat = 13

    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(item.color)
                .frame(width: 3, height: fontSize + 3)
            Text(item.title)
                .font(.system(size: fontSize, weight: isCurrent ? .semibold : .regular))
                .strikethrough(item.done, color: .secondary)
                .lineLimit(1)
            if item.subsTotal > 0 {
                Text("\(item.subsDone)/\(item.subsTotal)")
                    .font(.system(size: fontSize - 3, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if !item.timeText.isEmpty {
                Text(item.timeText)
                    .font(.system(size: fontSize - 2, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isCurrent ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(Color.secondary))
                    .lineLimit(1)
                    .layoutPriority(1)
            }
        }
        .opacity(item.done ? 0.5 : 1)
        .animation(.easeInOut(duration: 0.3), value: item.done)
    }
}

let planerLocale = Locale(identifier: "ru_RU")

func planerDateTitle(_ date: Date) -> String {
    let f = DateFormatter()
    f.locale = planerLocale
    f.dateFormat = "EEEE, d MMMM"
    let s = f.string(from: date)
    return s.prefix(1).uppercased() + s.dropFirst()
}
