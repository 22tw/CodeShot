import AppKit

/// Nomenclatura customizável por tokens `{TOKEN}`.
enum FileNaming {
    struct Token: Identifiable {
        let id: String   // texto inserido, ex. "{YYYY}"
        let title: String
    }

    static let tokens: [Token] = [
        Token(id: "{YYYY}", title: "Ano"),
        Token(id: "{YY}", title: "Ano (2 díg.)"),
        Token(id: "{MM}", title: "Mês (num.)"),
        Token(id: "{MMMM}", title: "Mês (nome)"),
        Token(id: "{DD}", title: "Dia"),
        Token(id: "{ddd}", title: "Dia da semana"),
        Token(id: "{hh}", title: "Hora"),
        Token(id: "{mm}", title: "Minutos"),
        Token(id: "{ss}", title: "Segundos"),
        Token(id: "{app}", title: "Nome do app"),
        Token(id: "{window}", title: "Título da janela"),
        Token(id: "{n}", title: "Auto-incremento"),
        Token(id: "{rand}", title: "Aleatório"),
    ]

    struct Context {
        var date = Date()
        var appName: String = NSWorkspace.shared.frontmostApplication?.localizedName ?? "App"
        var windowTitle: String = ""
    }

    /// Gera o nome (sem extensão). `consumeCounter` incrementa o contador `{n}`.
    static func make(pattern: String? = nil, context: Context = Context(), consumeCounter: Bool = true) -> String {
        let pat = pattern ?? Prefs.string(PK.fileNamePattern)
        let cal: Calendar = {
            var c = Calendar(identifier: .gregorian)
            if Prefs.bool(PK.fileNameUTC) { c.timeZone = TimeZone(identifier: "UTC")! }
            return c
        }()
        let comp = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: context.date)
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "pt_BR")
        fmt.timeZone = cal.timeZone
        func f(_ s: String) -> String { fmt.dateFormat = s; return fmt.string(from: context.date) }

        let counter = max(1, Prefs.int(PK.fileNameCounter))
        var usedCounter = false
        var out = pat
        let rand = String((0..<6).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! })
        let map: [(String, String)] = [
            ("{YYYY}", String(format: "%04d", comp.year ?? 0)),
            ("{YY}", String(format: "%02d", (comp.year ?? 0) % 100)),
            ("{MMMM}", f("MMMM")),
            ("{MM}", String(format: "%02d", comp.month ?? 0)),
            ("{DD}", String(format: "%02d", comp.day ?? 0)),
            ("{ddd}", f("EEE")),
            ("{hh}", String(format: "%02d", comp.hour ?? 0)),
            ("{mm}", String(format: "%02d", comp.minute ?? 0)),
            ("{ss}", String(format: "%02d", comp.second ?? 0)),
            ("{app}", context.appName),
            ("{window}", context.windowTitle),
            ("{rand}", rand),
        ]
        for (k, v) in map { out = out.replacingOccurrences(of: k, with: v) }
        if out.contains("{n}") {
            out = out.replacingOccurrences(of: "{n}", with: String(counter))
            usedCounter = true
        }
        if usedCounter && consumeCounter { Prefs.set(counter + 1, PK.fileNameCounter) }
        if Prefs.bool(PK.fileNameRemoveIllegal) {
            let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
            out = out.components(separatedBy: illegal).joined(separator: "-")
        }
        out = out.trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? "CodeShot" : out
    }

    /// Retorna uma URL livre (acrescenta " 2", " 3"… se já existir).
    static func uniqueURL(in dir: URL, base: String, ext: String) -> URL {
        var url = dir.appendingPathComponent(base).appendingPathExtension(ext)
        var i = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(base) \(i)").appendingPathExtension(ext)
            i += 1
        }
        return url
    }
}
