import SwiftUI
import AppKit
#if canImport(LocalNestCore)
import LocalNestCore
#endif

// Minimální GUI Fáze 1: stav služeb + Start/Stop/Restart + přehled projektů.
// Plné obrazovky a kontrola UX/UI přijdou ve Fázi 3 (§10.8). Už teď ale platí:
// žádné textové pole pro nastavení (§10.7) — jen tlačítka a zobrazení stavu.
// Bez @State (swiftc build bez Xcode) — stav drží @Observable view model, vzor Lumichat.

@Observable
final class MainViewModel {
    var services: [ServiceState] = []
    var projects: [Project] = []
    var installedPhpVersions: [PhpVersion] = []
    var httpPort: Int?
    var mariadbPort: Int?
    var busy: Bool = false
    var message: String = "Připraveno"
    var errorText: String?

    private let engine: LocalNestEngine?

    init() {
        do {
            engine = LocalNestEngine(paths: .live, manifest: try ManifestFile.load())
        } catch {
            engine = nil
            errorText = "\(error)"
            message = "Aplikaci se nepodařilo spustit"
        }
        refresh()
    }

    var allRunning: Bool { !services.isEmpty && services.allSatisfy { $0.running } }

    func refresh() {
        guard let engine else { return }
        let projects = (try? engine.loadAll(extraRoots: fixtureRoots())) ?? []
        let status = engine.status(projects: projects)
        self.projects = projects
        self.installedPhpVersions = engine.installedPhpVersions()
        self.services = status.services
        self.httpPort = status.httpPort
        self.mariadbPort = status.mariadbPort
    }

    private func fixtureRoots() -> [String] {
        var dir = Bundle.main.bundlePath
        for _ in 0..<6 {
            let candidate = (dir as NSString).appendingPathComponent("Fixtures")
            if FileManager.default.fileExists(atPath: (candidate as NSString).appendingPathComponent("hello-php/index.php")) {
                return [candidate]
            }
            dir = (dir as NSString).deletingLastPathComponent
            if dir.isEmpty || dir == "/" { break }
        }
        return []
    }

    /// Přiřazení PHP verze projektu výběrem z pickeru (§10.7). Chybějící verze
    /// se nejdřív nainstaluje; přepnutí proběhne reloadem bez restartu stacku.
    func setPhpVersion(projectId: String, version: PhpVersion) {
        guard let engine else { return }
        busy = true
        errorText = nil
        message = "Nastavuji PHP \(version.rawValue) pro \(projectId)…"
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                _ = try engine.setPhpVersion(projectId: projectId, version: version,
                                             extraRoots: self.fixtureRoots(), progress: { _ in })
                DispatchQueue.main.async {
                    self.busy = false
                    self.message = "Hotovo"
                    self.refresh()
                }
            } catch {
                DispatchQueue.main.async {
                    self.busy = false
                    self.errorText = "\(error)"
                    self.message = "Nastala chyba"
                    self.refresh()
                }
            }
        }
    }

    func start() { run(message: "Startuji…") { try $0.startAll(progress: { _ in }) } }
    func stop() { run(message: "Zastavuji…") { try $0.stopAll() } }
    func restart() { run(message: "Restartuji…") { _ = try $0.restartAll(progress: { _ in }) } }

    private func run(message: String, operation: @escaping (LocalNestEngine) throws -> Void) {
        guard let engine else { return }
        busy = true
        errorText = nil
        self.message = message
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try operation(engine)
                DispatchQueue.main.async {
                    self.busy = false
                    self.message = "Hotovo"
                    self.refresh()
                }
            } catch {
                DispatchQueue.main.async {
                    self.busy = false
                    self.errorText = "\(error)"
                    self.message = "Nastala chyba"
                    self.refresh()
                }
            }
        }
    }

    func quit() {
        if let engine { try? engine.stopAll() }
        NSApplication.shared.terminate(nil)
    }
}

private let sharedViewModel = MainViewModel()

@main
struct LocalNestApp: App {
    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView(model: sharedViewModel)
                .frame(minWidth: 620, minHeight: 440)
        }
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            VStack(alignment: .leading, spacing: 8) {
                Text(sharedViewModel.allRunning ? "Služby běží" : "Služby neběží")
                    .font(.headline)
                if let port = sharedViewModel.httpPort {
                    Text("HTTP http://127.0.0.1:\(port)")
                        .foregroundStyle(.secondary)
                }
                Divider()
                Button("Start") { sharedViewModel.start() }
                    .disabled(sharedViewModel.busy)
                Button("Stop") { sharedViewModel.stop() }
                    .disabled(sharedViewModel.busy)
                Button("Ukončit LocalNest") { sharedViewModel.quit() }
            }
            .padding(8)
            .frame(minWidth: 220)
        } label: {
            Image(systemName: sharedViewModel.allRunning ? "server.rack" : "server.rack")
        }
    }
}

struct ContentView: View {
    let model: MainViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("LocalNest")
                    .font(.title2.weight(.semibold))
                Spacer()
                Text(model.allRunning ? "Běží" : "Zastaveno")
                    .foregroundStyle(model.allRunning ? .green : .secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                ForEach(model.services, id: \.name) { service in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(service.running ? Color.green : Color.secondary)
                            .frame(width: 9, height: 9)
                        Text(service.name)
                            .frame(width: 130, alignment: .leading)
                        Text(service.running ? "Běží" : "Zastaveno")
                            .foregroundStyle(.secondary)
                        if let pid = service.pid {
                            Text("PID \(pid)")
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(service.detail)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(10)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))

            HStack(spacing: 8) {
                Button("Start") { model.start() }
                    .disabled(model.busy)
                Button("Stop") { model.stop() }
                    .disabled(model.busy)
                Button("Restart") { model.restart() }
                    .disabled(model.busy)
                Button("Obnovit stav") { model.refresh() }
                    .disabled(model.busy)
                Spacer()
                if let port = model.httpPort {
                    Text("http://127.0.0.1:\(port)").foregroundStyle(.secondary)
                }
            }

            if model.busy {
                ProgressView(model.message)
            } else if let error = model.errorText {
                Text(error).foregroundStyle(.red)
            } else {
                Text(model.message).foregroundStyle(.secondary)
            }

            Divider()

            Text("Projekty (\(model.projects.count))")
                .font(.headline)
            List(model.projects) { project in
                HStack(spacing: 8) {
                    Text(project.id).frame(width: 180, alignment: .leading)
                    Text(project.host).foregroundStyle(.secondary)
                    Spacer()
                    Picker("PHP verze", selection: Binding(
                        get: { project.phpVersion },
                        set: { model.setPhpVersion(projectId: project.id, version: $0) }
                    )) {
                        ForEach(PhpVersion.allCases, id: \.self) { version in
                            Text(version.label + (model.installedPhpVersions.contains(version) ? "" : " (nenainstalováno)"))
                                .tag(version)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                    .disabled(model.busy)
                    Text(project.framework.label).foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 140)

            Text("Kořenové složky se spravují ve Fázi 3 — nastavení se provádí jen výběrem, nikdy psaním.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(16)
    }
}
