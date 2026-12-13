import SwiftUI
import AppKit

// Nastavení aplikace — výhradně výběrové prvky (§10.7): přepínače, pickery
// a systémové dialogy. Žádné textové pole pro nastavení v této obrazovce není.

struct SettingsView: View {
    let model: MainViewModel

    /// Sestava pro integrované ověření (§10.8): stejné sekce bez Form,
    /// který ImageRenderer vykresluje prázdný.
    var verificationContent: some View {
        // Jedna společná karta pro všechny sekce: ve skutečném okně je to
        // grouped Form, v sestavě ověření by Section jinak rozpadla na karty řádků.
        VStack(alignment: .leading, spacing: 20) {
            servicesSection
            migrationSection
            portsSection
            hostsSection
            limitsSection
            phpSection
            foldersSection
            doctorSection
            uninstallSection
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .stroke(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.75))
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.961, green: 0.945, blue: 0.918))
    }

    var body: some View {
        Form {
            servicesSection
            migrationSection
            portsSection
            hostsSection
            limitsSection
            phpSection
            foldersSection
            doctorSection
            uninstallSection
        }
        .formStyle(.grouped)
        .environment(\.colorScheme, .light)
        .tint(.nestBrand)
        .onAppear { model.refreshLight() }
        .confirmationDialog(
            "Odebrat PHP \(model.pendingRemoveVersion?.rawValue ?? "")?",
            isPresented: Binding(
                get: { model.pendingRemoveVersion != nil },
                set: { if !$0 { model.pendingRemoveVersion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Odebrat verzi", role: .destructive) {
                if let version = model.pendingRemoveVersion {
                    model.removePhp(version: version)
                }
                model.pendingRemoveVersion = nil
            }
            Button("Zrušit", role: .cancel) { model.pendingRemoveVersion = nil }
        } message: {
            Text("Adresář verze na disku se smaže. Projekty na ní přiřazené bude potřeba přepnout na jinou verzi.")
        }
    }

    private var servicesSection: some View {
        Section("Služby") {
            Toggle("Spouštět LocalNest při přihlášení", isOn: Binding(
                get: { model.startOnLogin },
                set: { model.setStartOnLogin($0) }
            ))
            Toggle("Spouštět služby automaticky po startu aplikace", isOn: Binding(
                get: { model.settings.autoStartServices },
                set: { model.setAutoStartServices($0) }
            ))
            Picker("Režim PHP-FPM poolů", selection: Binding(
                get: { model.settings.fpmMode },
                set: { model.setFpmMode($0) }
            )) {
                ForEach(FpmMode.allCases, id: \.self) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.busy)
        }
    }

    /// Průvodce migrací žije od varianty D tady v Nastavení (dříve tlačítko v hlavním okně).
    private var migrationSection: some View {
        Section("Migrace z MAMP") {
            Text("Průvodce migrací databází z MAMP: výběr projektů, export a import.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Otevřít průvodce migrací…") { model.openMigrationWizard() }
                .disabled(model.busy)
        }
    }

    private var portsSection: some View {
        Section("Porty") {
            Picker("HTTP port", selection: Binding(
                get: { model.httpPort ?? PortPicker.httpPresets[0] },
                set: { model.setPorts(http: $0, mariadb: model.mariadbPort ?? PortPicker.mariadbPresets[0]) }
            )) {
                ForEach(model.portOptions(presets: PortPicker.httpPresets, current: model.httpPort), id: \.self) { port in
                    Text("\(port)").tag(port)
                }
            }
            .disabled(model.busy)
            Picker("Port HTTPS", selection: Binding(
                get: { model.settings.httpsPort ?? PortPicker.httpsPresets[0] },
                set: { model.setHttpsPort($0) }
            )) {
                ForEach(model.portOptions(presets: PortPicker.httpsPresets, current: model.settings.httpsPort), id: \.self) { port in
                    Text("\(port)").tag(port)
                }
            }
            .disabled(model.busy)
            Picker("Port MariaDB", selection: Binding(
                get: { model.mariadbPort ?? PortPicker.mariadbPresets[0] },
                set: { model.setPorts(http: model.httpPort ?? PortPicker.httpPresets[0], mariadb: $0) }
            )) {
                ForEach(model.portOptions(presets: PortPicker.mariadbPresets, current: model.mariadbPort), id: \.self) { port in
                    Text("\(port)").tag(port)
                }
            }
            .disabled(model.busy)
            Text("Nabízí se jen předvolby a právě volné porty. Změna portu MariaDB restartuje databázovou službu.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var hostsSection: some View {
        Section("Domény (hosts)") {
            Text(model.hostsBlockInstalled
                 ? "Blok LocalNest je v /etc/hosts zapsaný — adresy typu projekt.localnest se překládají na tento počítač."
                 : "Bez zápisu do hosts fungují adresy přes 127.0.0.1:<port>. Zápis přidá řádky „127.0.0.1 <projekt>.localnest“ do spravovaného bloku aplikace; před úpravou vznikne záloha v datové složce aplikace.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if !model.hostsBlockInstalled {
                Button("Přidat domény do /etc/hosts…") { model.installHostsBlock() }
                    .disabled(model.busy)
            } else {
                Button("Odebrat domény LocalNest z hosts…", role: .destructive) { model.removeHostsBlock() }
                    .disabled(model.busy)
            }
            Text(model.port80Running
                 ? "Adresy bez portu (80/443) běží — projekty jsou dostupné jen názvem, bez čísla portu."
                 : "Adresy bez portu neběží — s nimi půjde projekt otevřít jen názvem, bez čísla portu za adresou.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if !model.port80Running {
                Button("Zapnout adresy bez portu (80)…") { model.startPort80() }
                    .disabled(model.busy)
            } else {
                Button("Vypnout adresy bez portu…", role: .destructive) { model.stopPort80() }
                    .disabled(model.busy)
            }
            Text("Po změně portů v nastavení restartujte adresy bez portu (vypnout a znovu zapnout).")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private var limitsSection: some View {
        Section("Limity PHP") {
            Picker("Paměť (memory_limit)", selection: Binding(
                get: { model.settings.memoryPreset },
                set: { model.setProfile(memory: $0, upload: model.settings.uploadPreset, time: model.settings.timePreset) }
            )) {
                ForEach(MemoryPreset.allCases, id: \.self) { preset in
                    Text(preset.label).tag(preset)
                }
            }
            .disabled(model.busy)
            Picker("Nahrávání (upload)", selection: Binding(
                get: { model.settings.uploadPreset },
                set: { model.setProfile(memory: model.settings.memoryPreset, upload: $0, time: model.settings.timePreset) }
            )) {
                ForEach(UploadPreset.allCases, id: \.self) { preset in
                    Text(preset.label).tag(preset)
                }
            }
            .disabled(model.busy)
            Picker("Čas běhu skriptu", selection: Binding(
                get: { model.settings.timePreset },
                set: { model.setProfile(memory: model.settings.memoryPreset, upload: model.settings.uploadPreset, time: $0) }
            )) {
                ForEach(TimePreset.allCases, id: \.self) { preset in
                    Text(preset.label).tag(preset)
                }
            }
            .disabled(model.busy)
        }
    }

    private var phpSection: some View {
        Section("PHP verze a rozšíření") {
            ForEach(PhpVersion.allCases, id: \.self) { version in
                HStack(spacing: 8) {
                    Text("PHP \(version.rawValue)")
                    if version.isLegacy {
                        Text("stará verze — jen lokálně")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    if model.installedPhpVersions.contains(version) {
                        Text("nainstalováno")
                            .foregroundStyle(.secondary)
                        Button("Odebrat") { model.pendingRemoveVersion = version }
                            .disabled(model.busy)
                    } else {
                        Button("Instalovat") { model.installPhp(version: version) }
                            .disabled(model.busy)
                    }
                }
            }

            if !model.installedPhpVersions.isEmpty {
                Picker("Verze pro rozšíření", selection: Binding(
                    get: { model.extensionVersion },
                    set: { model.extensionVersion = $0 }
                )) {
                    ForEach(model.installedPhpVersions, id: \.self) { version in
                        Text(version.label).tag(version)
                    }
                }
                .disabled(model.busy)

                let available = model.availableExtensions(for: model.extensionVersion)
                if available.isEmpty {
                    Text("Pro tuto verzi nejsou k dispozici žádná sdílená rozšíření.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(available, id: \.self) { name in
                        Toggle(name, isOn: Binding(
                            get: { model.enabledExtensionsList(for: model.extensionVersion).contains(name) },
                            set: { model.setExtension(version: model.extensionVersion, name: name, enabled: $0) }
                        ))
                        .disabled(model.busy)
                    }
                }
                Text("Staticky vestavěná rozšíření (většina) nelze vypnout.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var doctorSection: some View {
        Section("Diagnostika") {
            if model.doctorChecks.isEmpty {
                Text("Diagnostika zatím nebyla spuštěna.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.doctorChecks, id: \.id) { check in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Image(systemName: check.status == "ok" ? "checkmark.circle.fill"
                                          : (check.status == "warning" ? "exclamationmark.triangle.fill" : "xmark.octagon.fill"))
                                .foregroundStyle(check.status == "ok" ? Color.green
                                                 : (check.status == "warning" ? Color.orange : Color.red))
                            Text(check.title)
                                .font(.body.weight(.medium))
                            Text(check.status == "ok" ? "OK" : (check.status == "warning" ? "Varování" : "Chyba"))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            doctorFixButton(check)
                        }
                        Text(check.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Button("Spustit diagnostiku") { model.loadDoctor() }
                .disabled(model.busy)
        }
    }

    @ViewBuilder
    private func doctorFixButton(_ check: DoctorCheck) -> some View {
        switch check.id {
        case "services":
            if check.status != "ok" {
                Button("Spustit služby") { model.start() }
                    .disabled(model.busy)
            }
        case "php-version-files":
            if check.status != "ok" {
                Button("Doplnit soubory") { model.repairPhpVersionFiles() }
                    .disabled(model.busy)
            }
        case "https-certificates":
            if check.status != "ok" {
                Button("Vygenerovat certifikáty") { model.repairHttpsCertificates() }
                    .disabled(model.busy)
            }
        default:
            EmptyView()
        }
    }

    private var uninstallSection: some View {
        Section("Odinstalace") {
            Text("Odebere stažené binárky PHP, MariaDB a Nginx (necelý 1 GB). Projekty, databáze, nastavení ani certifikáty se tím nemění — runtime se stáhne znovu při příštím startu.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if model.pendingUninstallRuntime {
                HStack(spacing: 8) {
                    Text("Opravdu odebrat runtime data?")
                        .foregroundStyle(.red)
                    Spacer()
                    Button("Odebrat runtime data", role: .destructive) { model.uninstallRuntimeData() }
                        .disabled(model.busy)
                    Button("Zrušit") { model.pendingUninstallRuntime = false }
                        .disabled(model.busy)
                }
            } else {
                Button("Odinstalovat runtime data…", role: .destructive) { model.pendingUninstallRuntime = true }
                    .disabled(model.busy)
            }
        }
    }

    private var foldersSection: some View {
        Section("Složky a data") {
            if model.settings.rootFolders.isEmpty {
                LabeledContent("Kořenové složky", value: "výchozí ~/Sites/dev")
            } else {
                ForEach(model.settings.rootFolders, id: \.self) { folder in
                    HStack {
                        Text(folder)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Odebrat") { model.removeRootFolder(folder) }
                            .disabled(model.busy)
                    }
                }
            }
            Button("Přidat složku…") { model.chooseRootFolder() }
                .disabled(model.busy)

            Picker("Umístění dat aplikace", selection: Binding(
                get: { model.customDataLocation() == nil ? "standard" : "custom" },
                set: { newValue in
                    if newValue == "custom" {
                        model.chooseDataFolder()
                    } else {
                        model.useStandardDataLocation()
                    }
                }
            )) {
                Text("Standardní (Application Support)").tag("standard")
                Text("Jiná složka…").tag("custom")
            }
            .disabled(model.busy)

            if model.dataLocationPendingRestart {
                HStack(spacing: 8) {
                    Text("Nové umístění se použije po restartu aplikace (data se přesunou automaticky).")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Restartovat aplikaci") { model.restartApplication() }
                }
            }
            if let custom = model.customDataLocation() {
                Text("Vlastní umístění: \(custom)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
