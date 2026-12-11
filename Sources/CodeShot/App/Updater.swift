import AppKit
import Security

/// Atualizações automáticas pelo GitHub Releases.
///
/// Fluxo: consulta a última release → compara versões → baixa `CodeShot-macOS.zip` →
/// confere que o app baixado é válido e assinado pelo MESMO certificado deste app
/// (mesmo "designated requirement") → troca o .app e reabre.
/// Assinatura igual também mantém as permissões do macOS entre versões.
@MainActor
final class Updater {
    static let shared = Updater()

    static let repo = "marquessrafa/CodeShot"
    static let assetName = "CodeShot-macOS.zip"

    private var timer: Timer?
    private var busy = false

    struct Release: Decodable {
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
        struct Asset: Decodable { let name: String; let browser_download_url: String }
    }

    var currentVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    /// Verifica ao abrir (após 20 s) e a cada 6 h, se ativado nos Ajustes.
    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            MainActor.assumeIsolated { self?.autoCheck() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.autoCheck() }
        }
    }

    private func autoCheck() {
        guard Prefs.bool(PK.autoUpdate) else { return }
        Task { await check(userInitiated: false) }
    }

    /// `userInitiated`: mostra "já está atualizado" e erros; senão fica em silêncio.
    func check(userInitiated: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("CodeShot-Updater", forHTTPHeaderField: "User-Agent")
            req.timeoutInterval = 20
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw msg("O GitHub não respondeu.") }
            let rel = try JSONDecoder().decode(Release.self, from: data)
            let latest = rel.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            guard Self.isNewer(latest, than: currentVersion) else {
                if userInitiated { info("O CodeShot está atualizado", "Você já tem a versão mais recente (\(currentVersion)).") }
                return
            }
            if !userInitiated && Prefs.string(PK.skippedVersion) == latest { return }
            guard let asset = rel.assets.first(where: { $0.name == Self.assetName }),
                  let url = URL(string: asset.browser_download_url) else {
                if userInitiated { info("Atualização ainda sendo publicada", "A versão \(latest) existe, mas o arquivo do Mac ainda não está disponível. Tente em alguns minutos.") }
                return
            }
            switch ask(latest: latest, notes: rel.body ?? "") {
            case .install: try await install(from: url, version: latest)
            case .skip: Prefs.set(latest, PK.skippedVersion)
            case .later: break
            }
        } catch {
            if userInitiated { info("Não foi possível atualizar", error.localizedDescription) }
            NSLog("CodeShot updater: \(error)")
        }
    }

    // MARK: Instalação

    private func install(from url: URL, version: String) async throws {
        Toast.show("Baixando CodeShot \(version)…")
        let (zip, resp) = try await URLSession.shared.download(from: url)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw msg("Falha ao baixar a atualização.") }

        let work = FileManager.default.temporaryDirectory.appendingPathComponent("CodeShot-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
        guard let newApp = try FileManager.default.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }) else { throw msg("O pacote baixado não contém o app.") }

        try verifySameSigner(newApp)
        let newVersion = Bundle(url: newApp)?.infoDictionary?["CFBundleShortVersionString"] as? String
        guard newVersion == version else { throw msg("A versão baixada não confere (\(newVersion ?? "?")).") }
        try? run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path])

        // Troca o app depois que este processo sair, e reabre.
        let target = Bundle.main.bundleURL
        let script = """
        while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done
        rm -rf "\(target.path).old"
        mv "\(target.path)" "\(target.path).old" && mv "\(newApp.path)" "\(target.path)" && rm -rf "\(target.path).old" \
          || { rm -rf "\(target.path)"; mv "\(target.path).old" "\(target.path)"; }
        open "\(target.path)"
        rm -rf "\(work.path)"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script]
        try p.run()
        NSApp.terminate(nil)
    }

    /// O app baixado precisa ser válido e satisfazer o requisito de assinatura deste app
    /// (mesmo identificador e mesmo certificado). Isso barra arquivos adulterados.
    private func verifySameSigner(_ app: URL) throws {
        var mine: SecCode?
        var myStatic: SecStaticCode?
        var req: SecRequirement?
        guard SecCodeCopySelf([], &mine) == errSecSuccess, let mine,
              SecCodeCopyStaticCode(mine, [], &myStatic) == errSecSuccess, let myStatic,
              SecCodeCopyDesignatedRequirement(myStatic, [], &req) == errSecSuccess, let req else {
            throw msg("Não foi possível ler a assinatura deste app.")
        }
        var other: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &other) == errSecSuccess, let other else {
            throw msg("Não foi possível ler a assinatura da atualização.")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        let st = SecStaticCodeCheckValidity(other, flags, req)
        guard st == errSecSuccess else {
            throw msg("A atualização não está assinada pelo mesmo certificado do CodeShot (erro \(st)). Instalação cancelada.")
        }
    }

    // MARK: UI

    private enum Choice { case install, later, skip }

    private func ask(latest: String, notes: String) -> Choice {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.icon = NSApp.applicationIconImage
        a.messageText = "Nova versão do CodeShot: \(latest)"
        a.informativeText = "Você tem a \(currentVersion). O CodeShot vai baixar, instalar e reabrir sozinho; seus ajustes, atalhos e permissões continuam."
        if !notes.isEmpty {
            let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 380, height: 160))
            tv.string = notes
            tv.isEditable = false
            tv.font = .systemFont(ofSize: 12)
            let sv = NSScrollView(frame: tv.frame)
            sv.documentView = tv
            sv.hasVerticalScroller = true
            sv.borderType = .bezelBorder
            a.accessoryView = sv
        }
        a.addButton(withTitle: "Atualizar agora")
        a.addButton(withTitle: "Depois")
        a.addButton(withTitle: "Pular esta versão")
        switch a.runModal() {
        case .alertFirstButtonReturn: return .install
        case .alertThirdButtonReturn: return .skip
        default: return .later
        }
    }

    private func info(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.icon = NSApp.applicationIconImage
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    // MARK: Utilidades

    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.split(separator: "-").first.map { $0.split(separator: ".").map { Int($0) ?? 0 } } ?? []
        }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    private func run(_ exe: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw msg("\((exe as NSString).lastPathComponent) falhou (\(p.terminationStatus)).") }
    }

    private func msg(_ s: String) -> NSError { NSError(domain: "CodeShot", code: 1, userInfo: [NSLocalizedDescriptionKey: s]) }
}
