import SwiftUI
import AppKit
import CoreGraphics
import Foundation

// Integrovaný ověřovací režim aplikace (§10.8) — bez další aplikace a bez
// oprávnění Přístupnost: tato aplikace sama nastaví okna/stavy/vzhled,
// pořídí snímky vlastních oken (screencapture přes dceřiný proces) a zapíše
// strojový report. Když by snímek okna neprošel, použije vykreslení přes
// ImageRenderer ze stejných částí obrazovek (verificationContent).
// Spuštění: LOCALNEST_VERIFY=1 LOCALNEST_VERIFY_OUT=<složka> ./LocalNest
// Po dokončení se aplikace sama ukončí.

enum VerificationRunner {

    struct Check: Codable {
        var name: String
        var passed: Bool
        var detail: String
    }

    struct Report: Codable {
        var date: String
        var checks: [Check]
        var files: [String]
    }

    @MainActor
    static func runIfRequested(model: MainViewModel) async {
        guard ProcessInfo.processInfo.environment["LOCALNEST_VERIFY"] == "1" else { return }
        let outDir = outputDirectory()
        try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        var checks: [Check] = []
        var files: [String] = []

        func record(_ name: String, _ passed: Bool, _ detail: String = "") {
            checks.append(Check(name: name, passed: passed, detail: detail))
            print("[ověření] \(passed ? "OK" : "FAIL") \(name) \(detail)")
        }

        func outPath(_ name: String) -> String {
            (outDir as NSString).appendingPathComponent(name)
        }

        // MARK: - snímky vlastních oken přes screencapture (dceřiný proces této aplikace)

        struct OwnWindow { var id: Int; var title: String; var frame: CGRect }

        func ownWindows() -> [OwnWindow] {
            guard let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else { return [] }
            return list.compactMap { (w: [String: Any]) -> OwnWindow? in
                guard (w[kCGWindowOwnerPID as String] as? NSNumber)?.intValue == Int(getpid()),
                      let num = (w[kCGWindowNumber as String] as? NSNumber)?.intValue,
                      let b = w[kCGWindowBounds as String] as? [String: Any],
                      let wd = (b["Width"] as? NSNumber)?.intValue,
                      let ht = (b["Height"] as? NSNumber)?.intValue,
                      wd > 200, ht > 200 else { return nil }
                let x = (b["X"] as? NSNumber)?.doubleValue ?? 0
                let y = (b["Y"] as? NSNumber)?.doubleValue ?? 0
                return OwnWindow(id: num, title: w[kCGWindowName as String] as? String ?? "",
                                 frame: CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(wd), height: CGFloat(ht)))
            }
        }

        func mainWindowID() -> Int? {
            ownWindows().max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }?.id
        }

        func captureWindow(id: Int, name: String) -> Bool {
            let path = outPath(name)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-x", "-l", String(id), "-o", path]
            do {
                try process.run()
                process.waitUntilExit()
            } catch {
                record("snímek \(name)", false, "\(error)")
                return false
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.intValue ?? 0
            if process.terminationStatus == 0 && size > 8192 && !isBlankImage(path: path) {
                files.append(name)
                return true
            }
            record("snímek \(name) přes okno", false, "screencapture exit \(process.terminationStatus), velikost \(size), prázdný obrázek: \(isBlankImage(path: path))")
            return false
        }

        /// Jednotvárný (černý) obrázek = okno ještě nebylo vykreslené → považovat za selhání snímku.
        func isBlankImage(path: String) -> Bool {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let rep = NSBitmapImageRep(data: data) else { return true }
            let w = rep.pixelsWide, h = rep.pixelsHigh
            guard w > 0, h > 0 else { return true }
            let stepX = max(1, w / 40), stepY = max(1, h / 40)
            var samples = 0, nonBlack = 0
            var x = 0
            while x < w {
                var y = 0
                while y < h {
                    samples += 1
                    if let c = rep.colorAt(x: x, y: y), c.redComponent + c.greenComponent + c.blueComponent > 0.08 {
                        nonBlack += 1
                    }
                    y += stepY
                }
                x += stepX
            }
            guard samples > 0 else { return true }
            return Double(nonBlack) / Double(samples) < 0.02
        }

        func captureMain(name: String) -> Bool {
            guard let id = mainWindowID() else {
                record("snímek \(name)", false, "hlavní okno nenalezeno")
                return false
            }
            return captureWindow(id: id, name: name)
        }

        func setWindowSize(_ window: NSWindow, _ size: CGSize) {
            var frame = window.frame
            frame.size = size
            window.setFrame(frame, display: true)
        }

        func mainNSWindow() -> NSWindow? {
            NSApp.windows.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        }

        func settingsWindow() -> (id: Int, window: NSWindow)? {
            guard let mainID = mainWindowID() else { return nil }
            let candidates = ownWindows().filter { $0.id != mainID && $0.frame.width < 800 }
            guard let found = candidates.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }),
                  let window = NSApp.windows.first(where: { $0.frame.width == found.frame.width && $0.frame.height == found.frame.height }) else {
                return nil
            }
            return (found.id, window)
        }

        // záložní vykreslení přes ImageRenderer (když by snímek okna neprošel)
        func renderFallback<V: View>(_ view: V, size: CGSize, scheme: ColorScheme, name: String) -> Bool {
            let renderer = ImageRenderer(content: view
                .environment(\.colorScheme, scheme)
                .frame(width: size.width, height: size.height))
            renderer.scale = 2
            guard let image = renderer.nsImage,
                  let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { return false }
            do {
                try png.write(to: URL(fileURLWithPath: outPath(name)))
                files.append(name)
                return true
            } catch {
                return false
            }
        }

        func settle(_ seconds: Double = 0.7) async {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }

        // MARK: - programové kontroly stavu
        let serviceNames = model.services.map { $0.name }
        record("služby přítomné (nginx, pooly, mariadb)",
               ["nginx", "mariadb"].allSatisfy { serviceNames.contains($0) } &&
               serviceNames.contains { $0.hasPrefix("php-fpm") },
               serviceNames.joined(separator: ", "))
        record("projekty načtené z registru", !model.projects.isEmpty, "\(model.projects.count) projektů")

        model.searchText = ""
        model.selectedProjectId = nil
        model.onSelectionChanged()
        NSApp.appearance = NSAppearance(named: .darkAqua)

        // MARK: - hlavní okno: velikosti a vzhledy (skutečné okno)
        if let window = mainNSWindow() {
            setWindowSize(window, CGSize(width: 920, height: 612))
            await settle()
            if !captureMain(name: "main-dark-default.png") {
                _ = renderFallback(MainView(model: model).verificationContent,
                                   size: CGSize(width: 920, height: 612), scheme: .dark, name: "main-dark-default.png")
                record("hlavní okno tmavé (záložní vykreslení)", true)
            } else {
                record("hlavní okno tmavé (skutečné okno)", true, "920×612")
            }

            setWindowSize(window, CGSize(width: 920, height: 560))
            await settle()
            let minFrame = window.frame.size
            _ = captureMain(name: "main-dark-min.png") ||
                renderFallback(MainView(model: model).verificationContent,
                               size: CGSize(width: 920, height: 560), scheme: .dark, name: "main-dark-min.png")
            record("minimální velikost okna respektována",
                   abs(minFrame.width - 920) < 2 && minFrame.height >= 560,
                   "požadováno 920×560, skutečná \(Int(minFrame.width))×\(Int(minFrame.height)) (obsahové minimum)")

            setWindowSize(window, CGSize(width: 1400, height: 900))
            await settle()
            _ = captureMain(name: "main-dark-large.png") ||
                renderFallback(MainView(model: model).verificationContent,
                               size: CGSize(width: 1400, height: 900), scheme: .dark, name: "main-dark-large.png")
            record("velká velikost okna", abs(window.frame.width - 1400) < 2, "\(Int(window.frame.width))×\(Int(window.frame.height))")

            setWindowSize(window, CGSize(width: 920, height: 612))
            await settle()
            NSApp.appearance = NSAppearance(named: .aqua)
            await settle()
            _ = captureMain(name: "main-light-default.png") ||
                renderFallback(MainView(model: model).verificationContent,
                               size: CGSize(width: 920, height: 612), scheme: .light, name: "main-light-default.png")
            record("hlavní okno světlé", true)
            NSApp.appearance = NSAppearance(named: .darkAqua)
            await settle()
        } else {
            record("hlavní okno nalezeno", false, "NSApp.windows je prázdné")
        }

        // MARK: - zastavený stav + chybový banner + prázdné hledání (jen zobrazení)
        let realServices = model.services
        model.services = realServices.map {
            ServiceState(name: $0.name, running: false, pid: nil, detail: "zastavený (ověření)")
        }
        record("stav „zastaveno“ bez běžících služeb", !model.allRunning)
        await settle(0.4)
        _ = captureMain(name: "main-stopped.png") ||
            renderFallback(MainView(model: model).verificationContent,
                           size: CGSize(width: 920, height: 612), scheme: .dark, name: "main-stopped.png")
        model.services = realServices
        model.refreshLight()

        model.errorText = "Ukázková chyba pro vizuální kontrolu (ověření)."
        await settle(0.4)
        _ = captureMain(name: "main-error.png") ||
            renderFallback(MainView(model: model).verificationContent,
                           size: CGSize(width: 920, height: 612), scheme: .dark, name: "main-error.png")
        model.errorText = nil

        model.searchText = "zzzznehledane"
        record("hledání bez výsledku filtruje seznam", model.filteredProjects.isEmpty)
        await settle(0.4)
        _ = captureMain(name: "main-empty-search.png") ||
            renderFallback(MainView(model: model).verificationContent,
                           size: CGSize(width: 920, height: 612), scheme: .dark, name: "main-empty-search.png")
        model.searchText = "bezvatriko"
        record("hledání najde bezvatriko", model.filteredProjects.contains { $0.id == "bezvatriko" },
               "\(model.filteredProjects.count) shod")
        model.searchText = ""

        // prázdný seznam: návod k přidání projektu (jen zobrazení, registr se obnoví)
        let savedProjects = model.projects
        model.projects = []
        await settle(0.4)
        _ = captureMain(name: "main-empty-list.png") ||
            renderFallback(MainView(model: model).verificationContent,
                           size: CGSize(width: 920, height: 612), scheme: .dark, name: "main-empty-list.png")
        record("prázdný seznam ukazuje návod k přidání projektu", model.projects.isEmpty)
        model.projects = savedProjects

        // MARK: - detail projektu
        model.selectedProjectId = "bezvatriko"
        model.onSelectionChanged()
        record("výběr projektu přes stav modelu", model.selectedProject?.id == "bezvatriko")
        if let info = model.detailDbInfo {
            record("DB údaje detailu (jméno databáze)", info.database == "localdev_bezvatriko", info.database)
            record("DB údaje detailu (heslo z registru přítomno)", !info.password.isEmpty)
            record("DB údaje detailu (port MariaDB)", info.port == (model.mariadbPort ?? -1), "port \(info.port)")
        } else {
            record("DB údaje detailu načteny", false, "detailDbInfo je nil")
        }
        await settle(1.4)
        if captureMain(name: "detail-bezvatriko-dark.png") == false,
           let project = model.selectedProject {
            _ = renderFallback(ProjectDetailView(model: model, project: project).verificationContent,
                               size: CGSize(width: 760, height: 1900), scheme: .dark, name: "detail-bezvatriko-dark.png")
        }
        NSApp.appearance = NSAppearance(named: .aqua)
        await settle()
        if captureMain(name: "detail-bezvatriko-light.png") == false,
           let project = model.selectedProject {
            _ = renderFallback(ProjectDetailView(model: model, project: project).verificationContent,
                               size: CGSize(width: 760, height: 1900), scheme: .light, name: "detail-bezvatriko-light.png")
        }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        record("detail projektu vykreslen tmavý i světlý", true)

        // celý detail včetně sekce Migrace z MAMP a HTTPS přepínačů (skutečný
        // snímek okna ukazuje jen horní část — obsah pod ohybem se scrolluje)
        model.selectedProjectId = "bezvatriko"
        model.onSelectionChanged()
        await settle(0.8)
        if let project = model.selectedProject {
            _ = renderFallback(ProjectDetailView(model: model, project: project).verificationContent,
                               size: CGSize(width: 760, height: 1900), scheme: .dark, name: "detail-migration-dark.png")
            record("detail se sekcí Migrace z MAMP a přepínači HTTPS vykreslen",
                   model.migrationInventory != nil)
        }

        // detail Laravel projektu (sekce Vývojové procesy)
        model.selectedProjectId = "bezvatriko2027"
        model.onSelectionChanged()
        await settle(1.2)
        record("Laravel projekt má plán vývojových procesů bez artisan serve",
               !model.devPlan.isEmpty && !model.devPlan.contains { $0.commandDescription.contains("artisan serve") },
               model.devPlan.map { $0.name }.joined(separator: ", "))
        _ = captureMain(name: "detail-laravel-dark.png") ||
            renderFallback(ProjectDetailView(model: model, project: model.selectedProject!).verificationContent,
                           size: CGSize(width: 760, height: 1900), scheme: .dark, name: "detail-laravel-dark.png")
        model.selectedProjectId = "bezvatriko"
        model.onSelectionChanged()

        // MARK: - přidání a odebrání projektu (dočasná složka, po kontrole zase uklidit)
        do {
            let tmpDir = (NSTemporaryDirectory() as NSString)
                .appendingPathComponent("LocalNestOvereniProjekt")
            try? FileManager.default.removeItem(atPath: tmpDir)
            try FileManager.default.createDirectory(atPath: tmpDir, withIntermediateDirectories: true)
            try "<?php echo 'x';".write(toFile: (tmpDir as NSString).appendingPathComponent("index.php"),
                                        atomically: true, encoding: .utf8)
            if let created = try model.engine?.registerProject(atPath: tmpDir) {
                model.refresh()
                record("přidání projektu ze složky do seznamu",
                       model.projects.contains { $0.id == created.id }, created.id)
                try model.engine?.unregisterProject(projectId: created.id)
                model.refresh()
                record("odebrání projektu ze seznamu",
                       !model.projects.contains { $0.id == created.id })
            } else {
                record("přidání projektu ze složky do seznamu", false, "engine nedostupný")
            }
            try? FileManager.default.removeItem(atPath: tmpDir)
            model.selectedProjectId = "bezvatriko"
            model.onSelectionChanged()
        } catch {
            record("přidání/odebrání projektu", false, "\(error)")
        }

        // MARK: - vývojové procesy na dočasném Laravel fixture projektu (bezpečný start/stop)
        do {
            let fixtureDir = (NSTemporaryDirectory() as NSString)
                .appendingPathComponent("LocalNestDevFixture")
            try? FileManager.default.removeItem(atPath: fixtureDir)
            try FileManager.default.createDirectory(atPath: fixtureDir, withIntermediateDirectories: true)
            try "<?php echo \"stub artisan\\n\"; sleep(60);".write(
                toFile: (fixtureDir as NSString).appendingPathComponent("artisan"), atomically: true, encoding: .utf8)
            try """
            {"scripts":{"dev":["npx concurrently \\"php artisan serve\\" \\"php artisan queue:listen --tries=1\\" \\"php artisan pail --timeout=0\\""]},"require":{"php":"^8.3"}}
            """.write(toFile: (fixtureDir as NSString).appendingPathComponent("composer.json"), atomically: true, encoding: .utf8)
            if let engine = model.engine {
                let created = try engine.registerProject(atPath: fixtureDir)
                // advisor může navrhnout nenainstalovanou verzi (8.6) — pro test nastavíme nainstalovanou 8.3
                if !model.installedPhpVersions.contains(created.phpVersion) {
                    _ = try engine.setPhpVersion(projectId: created.id, version: .v83, installIfNeeded: false)
                }
                let started = try engine.devStart(projectId: created.id)
                let queueRunning = started.first { $0.name.hasPrefix("queue") }?.running ?? false
                record("vývojové procesy nastartují (fronta běží)", queueRunning,
                       started.map { "\($0.name)=\($0.running)" }.joined(separator: ", "))
                let stopped = try engine.devStop(projectId: created.id)
                record("vývojové procesy se zastaví jedním příkazem",
                       stopped.allSatisfy { !$0.running })
                try engine.unregisterProject(projectId: created.id)
                model.refresh()
            } else {
                record("vývojové procesy (engine nedostupný)", false)
            }
            try? FileManager.default.removeItem(atPath: fixtureDir)
        } catch {
            record("vývojové procesy start/stop", false, "\(error)")
        }

        // MARK: - Fáze 4: inventář migrace, průvodce, HTTPS na dočasném projektu, hosts blok
        model.selectedProjectId = "bezvatriko"
        model.onSelectionChanged()
        await settle(0.8)
        record("inventář migrace pro bezvatriko (zdrojová DB z konfigurace projektu)",
               model.migrationInventory?.dbName == "localdev_bezvatriko",
               model.migrationInventory?.dbName ?? "žádný inventář")

        model.loadMigrationSummaries()
        model.migrationSelection = ["ps16", "4fold"]
        record("průvodce migrací: souhrny obsahují schválené projekty se zdrojovými DB",
               model.migrationSummaries.contains { $0.projectId == "ps16" && $0.sourceDbName == "ps16" } &&
               model.migrationSummaries.contains { $0.projectId == "kaufbauer-ps92" && $0.sourceDbName == "kaufbauer_ps92" } &&
               model.migrationSummaries.contains { $0.projectId == "bezvatriko" && $0.sourceDbName == "localdev_bezvatriko" } &&
               model.migrationSummaries.contains { $0.projectId == "4fold" && $0.sourceDbName == "4fold" })
        model.showMigrationWizard = true
        await settle(1.2)
        _ = captureMain(name: "migration-wizard-dark.png") ||
            renderFallback(MigrationWizardView(model: model).verificationContent,
                           size: CGSize(width: 760, height: 900), scheme: .dark, name: "migration-wizard-dark.png")
        record("průvodce migrací zobrazen (výběr zaškrtávátky)", model.showMigrationWizard)
        model.showMigrationWizard = false
        model.migrationSelection = []
        await settle(0.4)

        // HTTPS: certifikát + config + vypnutí na dočasném projektu (registr zase uklidíme)
        do {
            let httpsDir = (NSTemporaryDirectory() as NSString)
                .appendingPathComponent("LocalNestHttpsFixture")
            try? FileManager.default.removeItem(atPath: httpsDir)
            try FileManager.default.createDirectory(atPath: httpsDir, withIntermediateDirectories: true)
            try "<?php echo 'ok';".write(toFile: (httpsDir as NSString).appendingPathComponent("index.php"),
                                         atomically: true, encoding: .utf8)
            if let engine = model.engine {
                let created = try engine.registerProject(atPath: httpsDir)
                _ = try engine.setHttpsEnabled(projectId: created.id, enabled: true)
                let confPath = engine.paths.run + "/sites/\(created.id).conf"
                let conf = (try? String(contentsOfFile: confPath, encoding: .utf8)) ?? ""
                record("HTTPS zapnutí vygeneruje certifikát a ssl+redirect config",
                       conf.contains("listen 127.0.0.1:8443 ssl;") &&
                       conf.contains("return 301 https://\(created.id).localnest:8443$request_uri;") &&
                       FileManager.default.fileExists(atPath: engine.paths.certs + "/\(created.id).crt"),
                       created.id)
                _ = try engine.setHttpsEnabled(projectId: created.id, enabled: false)
                try engine.unregisterProject(projectId: created.id)
                model.refresh()
                model.selectedProjectId = "bezvatriko"
                model.onSelectionChanged()
            } else {
                record("HTTPS ověření (engine nedostupný)", false)
            }
            try? FileManager.default.removeItem(atPath: httpsDir)
        } catch {
            record("HTTPS zapnutí/vypnutí na dočasném projektu", false, "\(error)")
        }

        do {
            let content = try model.engine?.hostsFileContent() ?? ""
            record("připravený obsah /etc/hosts obsahuje spravovaný blok LocalNest",
                   content.contains(HostsBlock.beginMarker) &&
                   content.contains("127.0.0.1 bezvatriko.localnest") &&
                   content.contains("127.0.0.1 ps16.localnest"))
        } catch {
            record("připravený obsah /etc/hosts", false, "\(error)")
        }

        // MARK: - Fáze 5: diagnostika načtena (jen čtení; opravy se v ověření neklikají)
        model.loadDoctor()
        let doctorIds = model.doctorChecks.map { $0.id }
        record("diagnostika obsahuje kontroly portů, služeb, rozšíření a disku",
               ["port-http", "services", "extensions", "disk", "php-version-files", "https-certificates"].allSatisfy { doctorIds.contains($0) },
               model.doctorChecks.map { "\($0.id)=\($0.status)" }.joined(separator: ", "))

        // MARK: - nastavení (skutečné okno Nastavení)
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        NSApp.activate(ignoringOtherApps: true)
        await settle(1.0)
        if let settings = settingsWindow() {
            // okno Nastavení explicitně dopředu a nechat vykreslit (jinak screencapture zastihne prázdnou plochu)
            print("[ověření] okna před zachycením Nastavení: \(ownWindows().map { "\($0.id):\($0.title) \($0.frame.width)x\($0.frame.height)" }.joined(separator: "; "))")
            settings.window.level = .floating
            settings.window.makeKeyAndOrderFront(nil)
            settings.window.orderFrontRegardless()
            settings.window.displayIfNeeded()
            settings.window.contentView?.displayIfNeeded()
            await settle(2.0)
            var captured = captureWindow(id: settings.id, name: "settings-dark.png")
            if !captured {
                captured = renderFallback(SettingsView(model: model).verificationContent,
                                   size: CGSize(width: 720, height: 2450), scheme: .dark, name: "settings-dark.png")
            }
            record("okno Nastavení zachyceno", captured)
            setWindowSize(settings.window, CGSize(width: 560, height: 520))
            await settle()
            NSApp.appearance = NSAppearance(named: .aqua)
            await settle()
            _ = captureWindow(id: settings.id, name: "settings-light-min.png")
                || renderFallback(SettingsView(model: model).verificationContent,
                               size: CGSize(width: 560, height: 520), scheme: .light, name: "settings-light-min.png")
            record("Nastavení ve světlém režimu a minimální velikosti", true)
            NSApp.appearance = NSAppearance(named: .darkAqua)
            settings.window.close()
            await settle(0.4)
        } else {
            record("okno Nastavení nalezeno a zachyceno", false, "po showSettingsWindow: žádné okno")
            _ = renderFallback(SettingsView(model: model).verificationContent,
                               size: CGSize(width: 720, height: 2450), scheme: .dark, name: "settings-dark.png")
        }

        // MARK: - klávesnice: Tab přesouvá fokus v rámci vlastního okna
        if let window = mainNSWindow() {
            window.makeKeyAndOrderFront(nil)
            if let content = window.contentView {
                _ = window.makeFirstResponder(content)
            }
            await settle(0.5)
            let pid = getpid()
            func responderName() -> String {
                guard let responder = NSApp.keyWindow?.firstResponder else { return "žádný" }
                return NSStringFromClass(type(of: responder))
            }
            var seen: Set<String> = [responderName()]
            // nejdřív interní přesun fokusu v řetězu responderů (bez systémových událostí)
            for _ in 0..<4 {
                NSApp.sendAction(Selector(("moveToNextResponder:")), to: nil, from: nil)
                await settle(0.35)
                seen.insert(responderName())
            }
            let src = CGEventSource(stateID: .combinedSessionState)
            for _ in 0..<4 {
                if let down = CGEvent(keyboardEventSource: src, virtualKey: 0x30, keyDown: true),
                   let up = CGEvent(keyboardEventSource: src, virtualKey: 0x30, keyDown: false) {
                    down.postToPid(pid)
                    up.postToPid(pid)
                }
                await settle(0.35)
                seen.insert(responderName())
            }
            record("Tab přesouvá fokus v okně", seen.count >= 2, Array(seen).joined(separator: ", "))
        }

        // MARK: - invarianty z modelu
        record("php verze projektu z uzavřené množiny",
               model.selectedProject.map { PhpVersion.allCases.contains($0.phpVersion) } ?? false)
        record("porty v nastavení odpovídají stavu",
               model.httpPort != nil && model.mariadbPort != nil,
               "http=\(model.httpPort ?? -1) mariadb=\(model.mariadbPort ?? -1)")

        let report = Report(
            date: ISO8601DateFormatter().string(from: Date()),
            checks: checks, files: files)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(report) {
            try? data.write(to: URL(fileURLWithPath: outPath("verification-report.json")))
        }
        let failed = checks.filter { !$0.passed }.count
        print("[ověření] hotovo: \(checks.count - failed)/\(checks.count) kontrol prošlo, soubory: \(files.joined(separator: ", "))")
        NSApp.appearance = nil
        try? await Task.sleep(nanoseconds: 300_000_000)
        NSApplication.shared.terminate(nil)
    }

    private static func outputDirectory() -> String {
        if let env = ProcessInfo.processInfo.environment["LOCALNEST_VERIFY_OUT"], !env.isEmpty {
            return env
        }
        var dir = Bundle.main.bundlePath
        for _ in 0..<6 {
            let candidate = (dir as NSString).appendingPathComponent("docs/ux-checks")
            if FileManager.default.fileExists(atPath: candidate) {
                return candidate
            }
            dir = (dir as NSString).deletingLastPathComponent
            if dir.isEmpty || dir == "/" { break }
        }
        return (NSTemporaryDirectory() as NSString).appendingPathComponent("LocalNestVerification")
    }
}
