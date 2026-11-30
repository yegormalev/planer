import Foundation
import Security

// Данные планера: чтение из облака Supabase, общий кэш приложения и виджета, отметки «сделано».
// Используется только публичный ключ, тот же, что лежит в sync-config.js веб-планера.

enum PlanerConfig {
    static let supabaseURL = "https://uruceyyixkhbhenjbpkf.supabase.co"
    static let publicKey = "sb_publishable_uB3a6COqDFubUyOGRnqDWA_h5E_D9sJ"
    static let webURL = URL(string: "https://yegormalev.github.io/planer/")!
    static let widgetKind = "PlanerTodayWidget"
}

// MARK: - Модель

struct PlanCategory {
    let id: String
    let name: String
    let hex: UInt32

    static let all: [PlanCategory] = [
        PlanCategory(id: "work", name: "Работа", hex: 0x4f6ef7),
        PlanCategory(id: "study", name: "Учёба", hex: 0x9b5de5),
        PlanCategory(id: "meet", name: "Встречи", hex: 0xf08a3c),
        PlanCategory(id: "self", name: "Саморазвитие", hex: 0x0ea5a4),
        PlanCategory(id: "sport", name: "Спорт", hex: 0xef476f),
        PlanCategory(id: "food", name: "Питание", hex: 0x2fb574),
        PlanCategory(id: "other", name: "Другое", hex: 0x8792a2)
    ]

    static func find(_ id: String) -> PlanCategory {
        all.first { $0.id == id } ?? all[all.count - 1]
    }
}

enum Day {
    /// Дата в том же виде, что и в веб-планере: 2026-11-30, по местному времени.
    static func string(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func minutes(_ hhmm: String?) -> Int? {
        guard let hhmm else { return nil }
        let p = hhmm.split(separator: ":")
        guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]) else { return nil }
        return h * 60 + m
    }

    static func minutes(of date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    static func date(on day: Date, minutes: Int) -> Date {
        Calendar.current.startOfDay(for: day).addingTimeInterval(Double(minutes) * 60)
    }

    static func hhmm(_ minutes: Int) -> String {
        let m = ((minutes % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", m / 60, m % 60)
    }
}

struct PlanItem: Identifiable, Hashable {
    let id: String
    let title: String
    let date: String
    let dateTo: String?
    let startMin: Int?
    let endMin: Int?
    let cat: String
    let isMeeting: Bool
    let busy: Bool
    var done: Bool
    let subsTotal: Int
    let subsDone: Int

    var category: PlanCategory { PlanCategory.find(cat) }

    var timeText: String {
        if let s = startMin {
            if let e = endMin { return "\(Day.hhmm(s))–\(Day.hhmm(e))" }
            return Day.hhmm(s)
        }
        return busy ? "весь день" : ""
    }

    func covers(_ day: String) -> Bool {
        date <= day && day <= (dateTo ?? date)
    }

    init(id: String, title: String, date: String, start: Int? = nil, end: Int? = nil, cat: String = "other", done: Bool = false) {
        self.id = id
        self.title = title
        self.date = date
        self.dateTo = nil
        self.startMin = start
        self.endMin = end
        self.cat = cat
        self.isMeeting = false
        self.busy = false
        self.done = done
        self.subsTotal = 0
        self.subsDone = 0
    }

    init?(json d: [String: Any]) {
        guard let id = PlanItem.idString(d["id"]), let date = d["date"] as? String, !date.isEmpty else { return nil }
        self.id = id
        self.date = date
        let title = (d["title"] as? String) ?? ""
        self.title = title.isEmpty ? "Без названия" : title
        let to = d["dateTo"] as? String
        self.dateTo = (to?.isEmpty ?? true) ? nil : to
        let start = Day.minutes(d["time"] as? String)
        self.startMin = start
        if let e = Day.minutes(d["end"] as? String) {
            self.endMin = e
        } else if let s = start, let dur = (d["dur"] as? NSNumber)?.doubleValue, dur > 0 {
            self.endMin = s + Int((dur * 60).rounded())
        } else {
            self.endMin = nil
        }
        self.cat = (d["cat"] as? String) ?? "other"
        self.isMeeting = (d["type"] as? String) == "meeting"
        self.busy = (d["busy"] as? Bool) ?? false
        self.done = (d["done"] as? Bool) ?? false
        let subs = (d["subs"] as? [[String: Any]]) ?? []
        self.subsTotal = subs.count
        self.subsDone = subs.filter { ($0["done"] as? Bool) ?? false }.count
    }

    static func idString(_ v: Any?) -> String? {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }
}

struct DaySnapshot {
    var day: String
    var items: [PlanItem]
    var signedIn: Bool
    var hasData: Bool
    var updated: Date?

    var total: Int { items.count }
    var doneCount: Int { items.filter { $0.done }.count }
    var progress: Double { total == 0 ? 0 : Double(doneCount) / Double(total) }

    /// Сначала несделанные по времени, затем сделанные.
    var ordered: [PlanItem] { items.filter { !$0.done } + items.filter { $0.done } }

    func current(at now: Date) -> PlanItem? {
        let m = Day.minutes(of: now)
        return items.first { i in
            guard !i.done, let s = i.startMin else { return false }
            return s <= m && m < (i.endMin ?? s + 30)
        }
    }

    func next(at now: Date) -> PlanItem? {
        let m = Day.minutes(of: now)
        return items.first { i in
            guard !i.done, let s = i.startMin else { return false }
            return s > m
        }
    }

    static func sample(_ now: Date = Date()) -> DaySnapshot {
        let d = Day.string(now)
        let m = Day.minutes(of: now)
        return DaySnapshot(day: d, items: [
            PlanItem(id: "s1", title: "Бокс", date: d, start: 8 * 60, end: 9 * 60 + 30, cat: "sport", done: true),
            PlanItem(id: "s2", title: "Созвон с командой", date: d, start: min(m + 25, 1380), end: min(m + 70, 1439), cat: "meet"),
            PlanItem(id: "s3", title: "Час саморазвития", date: d, start: min(m + 120, 1400), cat: "self"),
            PlanItem(id: "s4", title: "Разобрать почту", date: d, cat: "work", done: true),
            PlanItem(id: "s5", title: "Купить продукты по списку", date: d, cat: "food")
        ], signedIn: true, hasData: true, updated: now)
    }
}

// MARK: - Общее хранилище приложения и виджета

struct PlanerSession: Codable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Double
    var userID: String
    var email: String
}

enum PlanerStore {
    /// Общая папка берётся из прав подписи (App Group), поэтому идентификатор команды в коде не нужен.
    static let groupID: String? = {
        guard let task = SecTaskCreateFromSelf(nil) else { return nil }
        let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil)
        return (value as? [String])?.first
    }()

    static let directory: URL? = {
        guard let id = groupID, let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) else { return nil }
        let dir = base.appendingPathComponent("Planer", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static func url(_ name: String) -> URL? { directory?.appendingPathComponent(name) }

    private static func read(_ name: String) -> Data? {
        guard let u = url(name) else { return nil }
        return try? Data(contentsOf: u)
    }

    private static func write(_ name: String, _ data: Data?) {
        guard let u = url(name) else { return }
        if let data {
            try? data.write(to: u, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: u)
        }
    }

    // Сессия входа
    static var session: PlanerSession? {
        get { read("session.json").flatMap { try? JSONDecoder().decode(PlanerSession.self, from: $0) } }
        set { write("session.json", newValue.flatMap { try? JSONEncoder().encode($0) }) }
    }

    // Отметки, которые ещё не дошли до облака: id дела и новое значение «сделано»
    static var pending: [String: Bool] {
        get { read("pending.json").flatMap { try? JSONDecoder().decode([String: Bool].self, from: $0) } ?? [:] }
        set {
            let data = try? JSONEncoder().encode(newValue)
            write("pending.json", newValue.isEmpty ? nil : data)
        }
    }

    static func clearPending(_ applied: [String: Bool]) {
        var p = pending
        for (k, v) in applied where p[k] == v { p[k] = nil }
        pending = p
    }

    // Кэш списка дел из облака
    static func saveItems(_ items: [Any]) {
        write("items.json", try? JSONSerialization.data(withJSONObject: items))
    }

    static func loadItems() -> [[String: Any]]? {
        guard let data = read("items.json") else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
    }

    static var updated: Date? {
        guard let u = url("items.json") else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date
    }

    static func wipe() {
        session = nil
        pending = [:]
        write("items.json", nil)
    }

    static func snapshot(for date: Date = Date()) -> DaySnapshot {
        let day = Day.string(date)
        let raw = loadItems()
        let pend = pending
        var items = (raw ?? []).compactMap { PlanItem(json: $0) }.filter { $0.covers(day) }
        for i in items.indices {
            if let v = pend[items[i].id] { items[i].done = v }
        }
        items.sort { a, b in
            let ka = a.date + (a.startMin.map { Day.hhmm($0) } ?? "99:99")
            let kb = b.date + (b.startMin.map { Day.hhmm($0) } ?? "99:99")
            return ka < kb
        }
        return DaySnapshot(day: day, items: items, signedIn: session != nil, hasData: raw != nil, updated: updated)
    }
}

// MARK: - Сеть

enum PlanerError: LocalizedError {
    case notSignedIn
    case auth(String)
    case network
    case server(Int)
    case noSharedFolder

    var errorDescription: String? {
        switch self {
        case .notSignedIn: return "Сессия закончилась. Войдите снова."
        case .auth(let m): return m
        case .network: return "Нет связи с облаком. Проверьте интернет."
        case .server(let code): return "Сервер ответил ошибкой \(code)."
        case .noSharedFolder: return "Нет общей папки приложения и виджета. Проверьте, что в Xcode выбрана команда (Team) у обеих целей."
        }
    }
}

enum PlanerAPI {
    private static let http: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 20
        return URLSession(configuration: c)
    }()

    private static func call(_ path: String, method: String = "GET", json: Any? = nil, token: String? = nil, prefer: String? = nil) async throws -> (status: Int, body: Data) {
        guard let url = URL(string: PlanerConfig.supabaseURL + path) else { throw PlanerError.network }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.setValue(PlanerConfig.publicKey, forHTTPHeaderField: "apikey")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let prefer { r.setValue(prefer, forHTTPHeaderField: "Prefer") }
        if let json { r.httpBody = try JSONSerialization.data(withJSONObject: json, options: [.withoutEscapingSlashes]) }
        do {
            let (data, resp) = try await http.data(for: r)
            return ((resp as? HTTPURLResponse)?.statusCode ?? 0, data)
        } catch {
            throw PlanerError.network
        }
    }

    private static func object(_ data: Data) -> [String: Any] {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
    }

    private static func session(from j: [String: Any]) -> PlanerSession? {
        guard let at = j["access_token"] as? String, let rt = j["refresh_token"] as? String,
              let user = j["user"] as? [String: Any], let uid = user["id"] as? String else { return nil }
        let ttl = (j["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        return PlanerSession(accessToken: at, refreshToken: rt, expiresAt: Date().timeIntervalSince1970 + ttl,
                             userID: uid, email: (user["email"] as? String) ?? "")
    }

    static func signIn(email: String, password: String) async throws {
        guard PlanerStore.directory != nil else { throw PlanerError.noSharedFolder }
        let r = try await call("/auth/v1/token?grant_type=password", method: "POST", json: ["email": email, "password": password])
        let j = object(r.body)
        guard (200..<300).contains(r.status), let s = session(from: j) else {
            let text = [j["msg"], j["error_description"], j["message"], j["error_code"]].compactMap { $0 as? String }.joined(separator: " ").lowercased()
            if text.contains("invalid") { throw PlanerError.auth("Неверная почта или пароль") }
            if text.contains("not confirmed") { throw PlanerError.auth("Почта не подтверждена. Откройте письмо от Supabase и нажмите ссылку в нём.") }
            if r.status == 429 { throw PlanerError.auth("Слишком много попыток. Подождите минуту и повторите.") }
            throw PlanerError.server(r.status)
        }
        if let old = PlanerStore.session, old.userID != s.userID { PlanerStore.wipe() }
        PlanerStore.session = s
    }

    static func signOut() async {
        if let s = PlanerStore.session {
            _ = try? await call("/auth/v1/logout", method: "POST", token: s.accessToken)
        }
        PlanerStore.wipe()
    }

    private static func validSession() async throws -> PlanerSession {
        guard let s = PlanerStore.session else { throw PlanerError.notSignedIn }
        if s.expiresAt - 60 > Date().timeIntervalSince1970 { return s }
        let r = try await call("/auth/v1/token?grant_type=refresh_token", method: "POST", json: ["refresh_token": s.refreshToken])
        if let fresh = session(from: object(r.body)), (200..<300).contains(r.status) {
            PlanerStore.session = fresh
            return fresh
        }
        // Приложение и виджет могли обновить ключ одновременно: тогда свежий уже лежит в общей папке.
        if let other = PlanerStore.session, other.refreshToken != s.refreshToken, other.expiresAt - 60 > Date().timeIntervalSince1970 { return other }
        if (400..<500).contains(r.status) {
            PlanerStore.session = nil
            throw PlanerError.notSignedIn
        }
        throw PlanerError.server(r.status)
    }

    /// Применяет отметки к документу планера так же, как веб-версия: у сделанного дела закрываются и подпункты.
    private static func apply(_ pending: [String: Bool], to doc: inout [String: Any]) -> Bool {
        guard var items = doc["items"] as? [Any] else { return false }
        var changed = false
        for n in items.indices {
            guard var it = items[n] as? [String: Any], let id = PlanItem.idString(it["id"]), let want = pending[id] else { continue }
            if ((it["done"] as? Bool) ?? false) == want { continue }
            it["done"] = want
            if want, let subs = it["subs"] as? [[String: Any]] {
                it["subs"] = subs.map { s -> [String: Any] in
                    var s = s
                    s["done"] = true
                    return s
                }
            }
            items[n] = it
            changed = true
        }
        if changed { doc["items"] = items }
        return changed
    }

    /// Забирает данные из облака и отправляет туда накопленные отметки.
    /// Запись идёт с проверкой номера версии, как в веб-планере, поэтому чужие изменения не затираются.
    static func sync() async throws {
        let s = try await validSession()
        let filter = "user_id=eq." + s.userID
        for _ in 0..<3 {
            let r = try await call("/rest/v1/planer?select=data,rev&" + filter, token: s.accessToken)
            guard r.status == 200 else {
                if r.status == 401 { throw PlanerError.notSignedIn }
                throw PlanerError.server(r.status)
            }
            guard let rows = (try? JSONSerialization.jsonObject(with: r.body)) as? [[String: Any]] else { throw PlanerError.server(r.status) }
            guard let row = rows.first, var doc = row["data"] as? [String: Any], let rev = (row["rev"] as? NSNumber)?.int64Value else {
                PlanerStore.saveItems([])          // в облаке ещё пусто: планер не открывали под этим аккаунтом
                return
            }
            let pending = PlanerStore.pending
            if pending.isEmpty || !apply(pending, to: &doc) {
                PlanerStore.saveItems((doc["items"] as? [Any]) ?? [])
                PlanerStore.clearPending(pending)
                return
            }
            let body: [String: Any] = ["data": doc, "rev": rev + 1, "updated_at": ISO8601DateFormatter().string(from: Date())]
            let up = try await call("/rest/v1/planer?\(filter)&rev=eq.\(rev)&select=rev", method: "PATCH", json: body,
                                    token: s.accessToken, prefer: "return=representation")
            guard (200..<300).contains(up.status) else { throw PlanerError.server(up.status) }
            let written = ((try? JSONSerialization.jsonObject(with: up.body)) as? [Any]) ?? []
            if !written.isEmpty {
                PlanerStore.saveItems((doc["items"] as? [Any]) ?? [])
                PlanerStore.clearPending(pending)
                return
            }
            // Другое устройство успело записать раньше: читаем заново и повторяем.
        }
        throw PlanerError.network
    }
}
