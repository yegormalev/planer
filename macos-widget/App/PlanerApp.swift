import SwiftUI
import WidgetKit

// Приложение-спутник: вход в аккаунт планера и список дел на сегодня.
// Оно же передаёт вход виджету через общую папку.

@main
struct PlanerApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environment(\.locale, planerLocale)
                .frame(minWidth: 380, idealWidth: 420, minHeight: 520, idealHeight: 640)
        }
        .windowResizability(.contentMinSize)
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var snap = PlanerStore.snapshot()
    @Published var busy = false
    @Published var error: String?

    func reload() {
        withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
            snap = PlanerStore.snapshot()
        }
    }

    func signIn(email: String, password: String) async {
        busy = true
        error = nil
        do {
            try await PlanerAPI.signIn(email: email.trimmingCharacters(in: .whitespaces).lowercased(), password: password)
            try await PlanerAPI.sync()
        } catch {
            self.error = error.localizedDescription
        }
        busy = false
        reload()
        WidgetCenter.shared.reloadAllTimelines()
    }

    func refresh() async {
        guard PlanerStore.session != nil, !busy else { return }
        busy = true
        do {
            try await PlanerAPI.sync()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        busy = false
        reload()
        WidgetCenter.shared.reloadAllTimelines()
    }

    func toggle(_ item: PlanItem) {
        var p = PlanerStore.pending
        p[item.id] = !item.done
        PlanerStore.pending = p
        reload()
        Task { await refresh() }
    }

    func signOut() async {
        await PlanerAPI.signOut()
        error = nil
        reload()
        WidgetCenter.shared.reloadAllTimelines()
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            Backdrop()
            if model.snap.signedIn {
                TodayView().transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                LoginView().transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: model.snap.signedIn)
        .task {
            while !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
        .onChange(of: phase) { _, new in
            if new == .active { Task { await model.refresh() } }
        }
    }
}

struct Backdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            (scheme == .dark ? Color(hex: 0x0d0f14) : Color(hex: 0xf2f3f8))
            Circle()
                .fill(Palette.accent2.opacity(scheme == .dark ? 0.22 : 0.14))
                .frame(width: 420, height: 420)
                .blur(radius: 110)
                .offset(x: 160, y: -260)
        }
        .ignoresSafeArea()
    }
}

struct Card<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(scheme == .dark ? Color(hex: 0x181b23) : Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(scheme == .dark ? 0.3 : 0.06), radius: 14, y: 6)
    }
}

struct LoginView: View {
    @EnvironmentObject private var model: AppModel
    @State private var email = ""
    @State private var password = ""

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "checklist")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(Palette.gradient)
            Text("Планер")
                .font(.system(size: 26, weight: .bold))
            Text("Войдите под той же почтой и паролем, что и в планере на телефоне. После входа добавьте виджет на рабочий стол.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Card {
                VStack(spacing: 10) {
                    TextField("Почта", text: $email)
                        .textContentType(.username)
                    SecureField("Пароль", text: $password)
                        .textContentType(.password)
                        .onSubmit(submit)
                    if let error = model.error {
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .transition(.opacity)
                    }
                    Button(action: submit) {
                        HStack(spacing: 8) {
                            if model.busy { ProgressView().controlSize(.small) }
                            Text(model.busy ? "Вхожу" : "Войти")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(.white)
                        .background(Palette.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(model.busy || email.isEmpty || password.count < 6)
                    .opacity(email.isEmpty || password.count < 6 ? 0.6 : 1)
                }
                .textFieldStyle(.roundedBorder)
            }
            if PlanerStore.directory == nil {
                Text(PlanerError.noSharedFolder.localizedDescription)
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(28)
        .frame(maxWidth: 380)
        .animation(.easeInOut(duration: 0.25), value: model.error)
    }

    private func submit() {
        guard !model.busy, !email.isEmpty, password.count >= 6 else { return }
        Task { await model.signIn(email: email, password: password) }
    }
}

struct TodayView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openURL) private var openURL

    private var snap: DaySnapshot { model.snap }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let error = model.error {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
            }
            ScrollView {
                Card {
                    if snap.items.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("На сегодня дел нет")
                                .font(.system(size: 14, weight: .semibold))
                            Text("Добавьте дело в планере, и оно появится здесь и в виджете.")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 11) {
                            ForEach(snap.ordered) { item in
                                Button {
                                    model.toggle(item)
                                } label: {
                                    HStack(spacing: 9) {
                                        CheckGlyph(done: item.done, color: item.color, size: 19)
                                        ItemLabel(item: item, isCurrent: item.id == snap.current(at: Date())?.id, fontSize: 14)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 2)
                .padding(.bottom, 8)
            }
            footer
        }
        .padding(20)
    }

    private var header: some View {
        HStack(spacing: 14) {
            RingCounter(done: snap.doneCount, total: snap.total, lineWidth: 9, fontSize: 22)
                .frame(width: 78, height: 78)
            VStack(alignment: .leading, spacing: 3) {
                Text(planerDateTitle(Date()))
                    .font(.system(size: 20, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(snap.total == 0 ? "Свободный день" : snap.doneCount == snap.total ? "Всё сделано" : "Осталось: \(snap.total - snap.doneCount) из \(snap.total)")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 0)
            Button {
                Task { await model.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .semibold))
                    .rotationEffect(.degrees(model.busy ? 360 : 0))
                    .animation(model.busy ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default, value: model.busy)
                    .frame(width: 30, height: 30)
                    .background(Color.primary.opacity(0.07), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Обновить")
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Чтобы добавить виджет: нажмите правой кнопкой на рабочий стол, выберите «Изменить виджеты» и найдите «Планер».")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Открыть планер") { openURL(PlanerConfig.webURL) }
                Spacer()
                if let email = PlanerStore.session?.email, !email.isEmpty {
                    Text(email)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Button("Выйти") { Task { await model.signOut() } }
            }
        }
    }
}
