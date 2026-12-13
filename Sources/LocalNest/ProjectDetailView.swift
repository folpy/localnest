import SwiftUI
import AppKit

// Detail projektu: verze/framework/docroot jen výběrem, DB údaje jen kopírováním,
// logy s živým náhledem, otevírání složky/editoru/terminálu výběrem aplikace.

struct ProjectDetailView: View {
    let model: MainViewModel
    let project: Project

    /// Sestava pro integrované ověření (§10.8): stejné sekce bez ScrollView,
    /// který ImageRenderer vykresluje prázdný.
    var verificationContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerSection
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    primaryPanel
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    VStack(spacing: 14) {
                        migrationSection.cardStyle()
                        openSection.cardStyle()
                    }
                    .frame(width: 340, alignment: .topLeading)
                }
                VStack(spacing: 14) {
                    primaryPanel
                    migrationSection.cardStyle()
                    openSection.cardStyle()
                }
            }
            if project.framework == .laravel {
                devSection.cardStyle()
            }
            logsSection.cardStyle()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.961, green: 0.945, blue: 0.918))
        .environment(\.colorScheme, .light)
    }

    var body: some View {
        // Hlavička je pevná nad scrollujícím obsahem — uvnitř ScrollView končí
        // při prvním zobrazení schovaná pod toolbarou detailu (ověřeno screenshotem).
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                headerSection
                    .padding(.horizontal, 16)
                    // horní odsazení přes výšku toolbaru detailu — hlavička by jinak začínala pod ní schovaná
                    .padding(.top, 64)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .top, spacing: 14) {
                                primaryPanel
                                    .frame(maxWidth: .infinity, alignment: .topLeading)
                                VStack(spacing: 14) {
                                    migrationSection.cardStyle()
                                    openSection.cardStyle()
                                }
                                .frame(width: 340, alignment: .topLeading)
                            }
                            VStack(spacing: 14) {
                                primaryPanel
                                migrationSection.cardStyle()
                                openSection.cardStyle()
                            }
                        }
                        if project.framework == .laravel {
                            devSection.cardStyle()
                        }
                        logsSection
                            .cardStyle()
                            .id("detailLogs")
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .onChange(of: model.scrollToLogsSignal) { _, _ in
                proxy.scrollTo("detailLogs", anchor: .top)
            }
        }
        .onDisappear { model.stopLogTimer() }
        .background(Color(red: 0.961, green: 0.945, blue: 0.918))
        .environment(\.colorScheme, .light)
    }

    private var headerActions: some View {
        HStack(spacing: 8) {
            Button { model.openProjectUrl(project) } label: {
                Label("Otevřít web", systemImage: "globe")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(model.httpPort == nil && !model.port80Running)
            headerIconButton(systemName: "folder", help: "Otevřít složku") {
                model.openProjectFolder(project)
            }
            headerIconButton(systemName: "doc.text.magnifyingglass", help: "Zobrazit logy") {
                model.showLogs()
            }
        }
    }

    /// Kulaté ikonkové tlačítko hlavičky detailu (popisek nese tooltip + přístupnost).
    private func headerIconButton(systemName: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 36, height: 36)
        }
        .buttonStyle(.plain)
        .background(Circle().fill(Color.secondary.opacity(0.12)).frame(width: 36, height: 36))
        .foregroundStyle(Color(red: 0.161, green: 0.145, blue: 0.141))
        .frame(width: 36, height: 36)
        .help(help)
        .accessibilityLabel(help)
    }

    private var urlPill: some View {
        HStack(spacing: 5) {
            Image(systemName: project.httpsEnabled ? "lock.fill" : "globe")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(model.projectUrlText(project))
                .font(.caption)
                .foregroundStyle(Color(red: 0.431, green: 0.404, blue: 0.373))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color.secondary.opacity(0.12)))
    }

    /// Hlavička detailu vždy na jednom řádku: název+cesta+adresa vlevo,
    /// akce (web textově, složka/logy jako ikony) vpravo.
    private var headerSection: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(project.id)
                    .font(.system(size: 22, weight: .semibold))
                    .lineLimit(1)
                Text(project.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                urlPill
            }
            Spacer()
            headerActions
        }
    }

    /// Nadpis sekce s malou ikonou pro rychlejší orientaci v detailu.
    private func sectionHeader(icon: String, title: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.nestBrand)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
        }
    }

    /// Hlavní panel detailu: nastavení + databáze v jedné kartě oddělené linkou
    /// (méně samostatných karet, přehlednější celek v každé šířce okna).
    private var primaryPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            configurationSection
            Divider()
            databaseSection
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .stroke(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.75))
    }

    private var configurationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(icon: "slider.horizontal.3", title: "Nastavení projektu")

            HStack {
                Text("PHP verze")
                    .frame(width: 120, alignment: .leading)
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
                .frame(width: 220, alignment: .leading)
                .disabled(model.busy)
                if !model.installedPhpVersions.contains(project.phpVersion) {
                    Text("Verze není nainstalovaná — po výběru se nainstaluje")
                        .font(.caption).foregroundStyle(.orange)
                }
                Spacer()
            }

            HStack {
                Text("Framework")
                    .frame(width: 120, alignment: .leading)
                Picker("Framework", selection: Binding(
                    get: { project.framework },
                    set: { model.setFramework(projectId: project.id, framework: $0) }
                )) {
                    ForEach(FrameworkType.allCases, id: \.self) { framework in
                        Text(framework.label).tag(framework)
                    }
                }
                .labelsHidden()
                .frame(width: 220, alignment: .leading)
                .disabled(model.busy)
                Spacer()
            }

            HStack {
                Text("Docroot")
                    .frame(width: 120, alignment: .leading)
                Picker("Docroot", selection: Binding(
                    get: { project.docroot },
                    set: { model.setDocroot(projectId: project.id, docroot: $0) }
                )) {
                    ForEach(model.docrootCandidates(project: project), id: \.self) { candidate in
                        Text(candidate == "." ? "Kořen projektu" : candidate).tag(candidate)
                    }
                }
                .labelsHidden()
                .frame(width: 220, alignment: .leading)
                .disabled(model.busy)
                Button("Jiná složka…") { model.chooseDocrootFolder(project: project) }
                    .disabled(model.busy)
                Spacer()
            }

            HStack {
                Text("HTTPS")
                    .frame(width: 120, alignment: .leading)
                Toggle("HTTPS", isOn: Binding(
                    get: { project.httpsEnabled },
                    set: { model.setHttpsEnabled($0) }
                ))
                .labelsHidden()
                .disabled(model.busy)
                Text(project.httpsEnabled ? "zapnuto" : "vypnuto")
                    .foregroundStyle(.secondary)
                if project.httpsEnabled {
                    Text("https://\(project.host):\(model.settings.httpsPort ?? 8443)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }

            HStack {
                Text("Přesměrování")
                    .frame(width: 120, alignment: .leading)
                Toggle("Přesměrovat HTTP na HTTPS", isOn: Binding(
                    get: { project.httpsRedirect },
                    set: { model.setHttpsRedirect($0) }
                ))
                .labelsHidden()
                .disabled(model.busy || !project.httpsEnabled)
                Text("HTTP → HTTPS")
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    private var databaseSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader(icon: "cylinder.fill", title: "Databáze")

            // Instance je dnes jen údaj: všechny projekty sdílejí výchozí
            // MariaDB 11.4 (izolovaná instance se nikdy nenasadila) — proto
            // žádný výběr, jen hodnota jako u ostatních řádků.
            HStack(spacing: 8) {
                Text("Instance")
                    .frame(width: 150, alignment: .leading)
                    .foregroundStyle(.secondary)
                Text("default-11.4 (výchozí)")
                Spacer()
            }

            if let info = model.detailDbInfo {
                dbRow("Databáze", info.database)
                dbRow("Uživatel", info.user)
                HStack(spacing: 8) {
                    Text("Heslo")
                        .frame(width: 150, alignment: .leading)
                        .foregroundStyle(.secondary)
                    Text(model.showPassword ? info.password : "••••••••••••")
                        .font(.system(.body, design: .monospaced))
                    Button("Zobrazit") { model.showPassword.toggle() }
                        .buttonStyle(.borderless)
                    Spacer()
                    Button("Kopírovat heslo") { model.copyToClipboard(info.password) }
                }
                dbRow("Host a port", "127.0.0.1:\(info.port)")
                dbRow("Socket", info.socket)
                HStack(spacing: 8) {
                    Button("Kopírovat všechny údaje") {
                        model.copyToClipboard("""
                        Host: \(info.host)
                        Port: \(info.port)
                        Socket: \(info.socket)
                        Databáze: \(info.database)
                        Uživatel: \(info.user)
                        Heslo: \(info.password)
                        """)
                    }
                    Spacer()
                    dbStateText
                }
            } else {
                Text("Údaje se načítají…")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var dbStateText: some View {
        let mariadbRunning = model.services.first { $0.name == "mariadb" }?.running ?? false
        if !mariadbRunning {
            return Text("MariaDB neběží").font(.caption).foregroundStyle(.secondary)
        } else if model.databasesExisting.contains(project.database.name) {
            return Text("Databáze existuje").font(.caption).foregroundStyle(.green)
        } else {
            return Text("Databáze zatím nebyla vytvořena (vznikne při startu)") .font(.caption).foregroundStyle(.orange)
        }
    }

    private func dbRow(_ label: String, _ value: String) -> some View {
        // Bez vlastního tlačítka Kopírovat na každém řádku (přehlednost):
        // hodnoty jdou kopírovat výběrem textu, heslo a všechny údaje mají tlačítka zvlášť.
        HStack(spacing: 8) {
            Text(label)
                .frame(width: 150, alignment: .leading)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.body, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer()
        }
    }

    /// Migrace databáze z MAMP: inventář ze zdrojového konfigu projektu, export/import dumpu.
    /// Aplikace konfigurační soubory projektů needituje (§9 Fáze 4) — jen ukáže, co zkontrolovat.
    private var migrationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader(icon: "arrow.triangle.2.circlepath", title: "Migrace z MAMP")

            if let inv = model.migrationInventory {
                migrationRow("Zdrojová databáze", "\(inv.dbUser)@\(inv.dbHost)/\(inv.dbName)")
                migrationRow("Konfigurace projektu", inv.configFile)
                migrationRow("Cílová databáze", project.database.name)
                Text("Po importu zkontrolujte údaje v konfiguračním souboru projektu a případně je nastavte podle sekce Databáze výše — aplikace soubory projektů sama needituje. Export z MAMP probíhá jen čtením, MAMP se přitom nezastavuje.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("Exportovat databázi z MAMP") { model.exportMigrationDump() }
                        .disabled(model.busy)
                    Button("Importovat dump…") { model.importMigrationDumpViaDialog() }
                        .disabled(model.busy)
                    Spacer()
                }
            } else if let error = model.migrationInventoryError {
                Text(error)
                    .foregroundStyle(.orange)
                Text("Údaje k databázi se nepodařilo přečíst z konfigurace projektu (hledá se settings.inc.php / parameters.php / wp-config.php / .env).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Načítám inventář migrace…")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func migrationRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .frame(width: 150, alignment: .leading)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.body, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer()
        }
    }

    private var openSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(icon: "folder", title: "Otevřít")

            HStack(spacing: 8) {
                Text("Editor")
                    .frame(width: 120, alignment: .leading)
                Picker("Editor", selection: Binding(
                    get: { model.editorAppName },
                    set: { model.editorAppName = $0 }
                )) {
                    ForEach(model.detectedApps, id: \.path) { app in
                        Text(app.name).tag(app.name)
                    }
                }
                .labelsHidden()
                .frame(width: 220, alignment: .leading)
                Button("Otevřít v editoru") { model.openWithApp(model.editorAppName, folderPath: project.path) }
                Spacer()
            }

            HStack(spacing: 8) {
                Text("Terminál")
                    .frame(width: 120, alignment: .leading)
                Picker("Terminál", selection: Binding(
                    get: { model.terminalAppName },
                    set: { model.terminalAppName = $0 }
                )) {
                    ForEach(model.detectedApps, id: \.path) { app in
                        Text(app.name).tag(app.name)
                    }
                }
                .labelsHidden()
                .frame(width: 220, alignment: .leading)
                Button("Otevřít terminál") { model.openWithApp(model.terminalAppName, folderPath: project.path) }
                Spacer()
            }
        }
    }

    /// Vývojové procesy Laravel projektu (fronta, Vite, Pail, Reverb) pod správnou PHP verzí.
    private var devSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(icon: "terminal", title: "Vývojové procesy")

            if model.devPlan.isEmpty {
                Text("Projekt nemá definované vývojové procesy (chybí scripts.dev v composer.json).")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.devPlan, id: \.name) { spec in
                    let state = model.devStates.first { $0.name == spec.name }
                    let running = state?.running ?? false
                    HStack(spacing: 8) {
                        Circle()
                            .fill(running ? Color.green : Color.secondary)
                            .frame(width: 9, height: 9)
                        Text(spec.label)
                        Spacer()
                        Text(running ? "BĚŽÍ" : "STOP")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(running ? Color.green : Color.secondary)
                        if let pid = state?.pid, running {
                            Text("PID \(pid)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                let anyRunning = model.devStates.contains { $0.running }
                HStack(spacing: 8) {
                    if anyRunning {
                        Button(role: .destructive) { model.stopDevProcesses() } label: {
                            Label("Zastavit vývojové procesy", systemImage: "stop.fill")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .disabled(model.busy)
                    } else {
                        Button { model.startDevProcesses() } label: {
                            Label("Spustit vývojové procesy", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(model.busy)
                    }
                    Spacer()
                }
                Text("Web obsluhuje LocalNest (Nginx + PHP-FPM), samostatný „artisan serve“ se nespouští.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var logsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                sectionHeader(icon: "doc.text.magnifyingglass", title: "Logy")
                Picker("Druh logu", selection: Binding(
                    get: { model.logKind },
                    set: { model.logKind = $0; model.reloadLog() }
                )) {
                    Text("Přístup").tag("access")
                    Text("Chyby").tag("error")
                }
                .pickerStyle(.segmented)
                .frame(width: 180)
                .labelsHidden()
                Spacer()
                Button("Obnovit") { model.reloadLog() }
                Button("Složka logů") { model.openLogsFolder() }
            }
            ScrollView {
                Text(model.logText.isEmpty ? "(log je prázdný)" : model.logText)
                    .font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(8)
            }
            .frame(height: 220)
            .background(Color.secondary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.35), lineWidth: 0.75)
            )
            Text("Živý náhled — obnovuje se každé 2 sekundy.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }
}

private extension View {
    /// Karta sekce detailu: zaoblené rohy + tenký rámeček, vhodná pro světlý i tmavý režim.
    func cardStyle() -> some View {
        self
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.75)
            )
    }
}
