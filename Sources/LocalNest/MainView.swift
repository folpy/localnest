import SwiftUI
import UniformTypeIdentifiers

// Hlavní okno: záhlaví se stavem služeb + seznam projektů (vlevo) + detail (vpravo).
// Jediné textové pole v celé aplikaci je vyhledávání v seznamu (§10.7 výjimka).
// Projekt lze přidat tlačítkem (dialog) i přetažením složky na okno.

extension Color {
    /// Akcent aplikace LocalNest (tmavší indigo, varianta D doladěná) —
    /// prominentní tlačítka a texty výběrů; tmavší kvůli kontrastu na světlém pozadí.
    static let nestBrand = Color(red: 0.239, green: 0.306, blue: 0.659)
}

// Obsah okna je vynuceně světlý, titulková lišta ale bez split view
// následovala tmavý režim systému a byla tmavá. Vzhled okna proto
// nastavíme na světlý a zároveň skryjeme název (nese ho vlastní hlavička).
private struct HideSystemToolbar: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        apply(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        apply(to: nsView)
    }

    private func apply(to view: NSView) {
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.appearance = NSAppearance(named: .aqua)
            window.titlebarAppearsTransparent = true
            window.backgroundColor = .controlBackgroundColor
            window.title = ""
        }
    }
}

struct MainView: View {
    let model: MainViewModel

    var body: some View {
        mainContent
            .background(HideSystemToolbar())
            // Prázdný toolbar jen proto, aby titulková lišta následovala
            // světlé prostředí aplikace místo tmavého režimu systému.
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Color.clear.frame(width: 0, height: 0)
                }
            }
    }

    private var mainContent: some View {
        VStack(spacing: 0) {
            header
            // Žádný oddělovač pod hlavičkou: kreslil se jako tlustá černá
            // čára přes celé okno. Hlavička bez linky splývá se sidebarrem.
            // Prosté HStack místo NavigationSplitView: split view na macOS
            // nad detailem kreslí prázdný proužek toolbaru s tlustou černou
            // linkou přes celé okno (ověřeno screenshotem) — tady nic takového není.
            HStack(spacing: 0) {
                sidebar
                    .frame(width: 380)
                    .frame(maxHeight: .infinity)
                Rectangle()
                    .fill(Color(nsColor: .separatorColor).opacity(0.45))
                    .frame(width: 0.75)
                if let project = model.selectedProject {
                    ProjectDetailView(model: model, project: project)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    detailPlaceholder
                }
            }
        }
        .tint(.nestBrand)
        .environment(\.colorScheme, .light)
        .sheet(isPresented: Binding(
            get: { model.showMigrationWizard },
            set: { model.showMigrationWizard = $0 }
        )) {
            MigrationWizardView(model: model)
        }
        .onDrop(of: [UTType.fileURL], isTargeted: Binding(
            get: { model.dropTargeted },
            set: { model.dropTargeted = $0 }
        )) { providers in
            handleDrop(providers: providers)
        }
        .overlay {
            if model.dropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.accentColor, lineWidth: 2)
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Kulaté ikonkové tlačítko ovládání služeb (stejné akce jako dřívější
    /// textová tlačítka Start/Stop/Restart; popisek nese tooltip + přístupnost).
    private func serviceIconButton(systemName: String, fontSize: CGFloat = 13, help: String, isProminent: Bool,
                                   disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: fontSize, weight: .semibold))
                .frame(width: 32, height: 32)
        }
        .buttonStyle(.plain)
        .background(Circle().fill(isProminent ? Color.nestBrand : Color.secondary.opacity(0.12))
            .frame(width: 32, height: 32))
        .foregroundStyle(isProminent ? Color.white : Color.primary)
        .frame(width: 32, height: 32)
        .opacity(disabled ? 0.45 : 1)
        .disabled(disabled)
        .help(help)
        .accessibilityLabel(help)
    }

    private var detailPlaceholder: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color.nestBrand.opacity(0.10))
                    .frame(width: 76, height: 76)
                Image(systemName: "folder")
                    .font(.system(size: 30))
                    .foregroundStyle(Color.nestBrand)
            }
            Text("Vyberte projekt v seznamu vlevo")
                .foregroundStyle(.secondary)
            Button("Přidat projekt") { model.addProjectViaDialog() }
                .buttonStyle(.bordered)
                .disabled(model.busy)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.961, green: 0.945, blue: 0.918))
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            handled = true
            provider.loadObject(ofClass: NSURL.self) { object, _ in
                guard let url = object as? URL else { return }
                DispatchQueue.main.async { model.addProject(at: url) }
            }
        }
        return handled
    }

    /// Sestava pro integrované ověření (§10.8): stejný obsah bez NavigationSplitView,
    /// kterou ImageRenderer neumí vykreslit.
    var verificationContent: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                sidebar
                    .frame(width: 380)
                Divider()
                if let project = model.selectedProject {
                    ProjectDetailView(model: model, project: project)
                } else {
                    detailPlaceholder
                }
            }
        }
        .tint(.nestBrand)
        .environment(\.colorScheme, .light)
    }

    /// Krátký popisek služby do hlavičky (nesmí se lámat na víc řádků).
    static func shortServiceName(_ name: String) -> String {
        if name.hasPrefix("php-fpm-") { return "PHP " + String(name.dropFirst("php-fpm-".count)) }
        if name == "mariadb" { return "MariaDB" }
        return name
    }

    /// Stavové pilulky služeb (tečka + jméno; slovní stav nese přístupnostní popisek).
    private var serviceChips: some View {
        HStack(spacing: 10) {
            ForEach(model.services, id: \.name) { service in
                HStack(spacing: 5) {
                    Circle()
                        .fill(service.running ? Color.green : Color.secondary)
                        .frame(width: 8, height: 8)
                    Text(Self.shortServiceName(service.name))
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.secondary.opacity(0.12)))
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel("\(Self.shortServiceName(service.name)): \(service.running ? "běží" : "stop")")
            }
        }
    }

    private var headerSearchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Hledat projekt", text: Binding(
                get: { model.searchText },
                set: { model.searchText = $0 }
            ))
            .textFieldStyle(.plain)
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
    }

    private var headerServiceIcons: some View {
        HStack(spacing: 6) {
            serviceIconButton(systemName: "play.fill", fontSize: 11.5, help: "Start", isProminent: true,
                              disabled: model.busy || model.allRunning) { model.start() }
            serviceIconButton(systemName: "stop.fill", fontSize: 10.5, help: "Stop", isProminent: false,
                              disabled: model.busy) { model.stop() }
            serviceIconButton(systemName: "arrow.clockwise", fontSize: 13.5, help: "Restart", isProminent: false,
                              disabled: model.busy) { model.restart() }
            serviceIconButton(systemName: "arrow.triangle.2.circlepath", fontSize: 12.5, help: "Obnovit stav", isProminent: false,
                              disabled: model.busy) { model.refresh() }
        }
    }

    private var addProjectButton: some View {
        Button {
            model.addProjectViaDialog()
        } label: {
            Label("Přidat projekt", systemImage: "plus")
                .lineLimit(1)
        }
        .buttonStyle(.borderedProminent)
        .fixedSize(horizontal: true, vertical: false)
        .disabled(model.busy)
        .help("Přidat projekt ze složky (dialog) — nebo složku přetáhněte na okno")
    }

    /// Lišta služeb (varianta D doladěná): stavové pilulky vlevo, ikonky služeb
    /// a Přidat projekt vpravo. Název aplikace ani hledání tu nejsou — název
    /// nese systémová lišta okna a hledání je nahoře v seznamu projektů.
    /// Průvodce migrací žije v Nastavení.
    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                serviceChips
                Spacer()
                headerServiceIcons
                addProjectButton
            }
            if model.busy || model.errorText != nil {
                HStack(spacing: 8) {
                    if model.busy {
                        ProgressView()
                            .controlSize(.small)
                        Text(model.message)
                            .lineLimit(1)
                    } else if let error = model.errorText {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(error)
                            .foregroundStyle(.red)
                            .lineLimit(2)
                    }
                    Spacer()
                }
                .frame(minHeight: 18)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var sidebar: some View {
        VStack(spacing: 8) {
            headerSearchField
                .frame(maxWidth: .infinity)
                .background(Capsule().fill(Color.secondary.opacity(0.12)))
                .padding(.horizontal, 8)
            if model.projects.isEmpty {
                emptyListGuidance
            } else if model.filteredProjects.isEmpty {
                Text("Nic neodpovídá hledání.")
                    .foregroundStyle(.secondary)
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: Binding(
                    get: { model.selectedProjectId },
                    set: { model.selectedProjectId = $0; model.onSelectionChanged() }
                )) {
                    ForEach(model.filteredProjects) { project in
                        projectRow(project)
                            .tag(project.id)
                            .listRowBackground(Color.white)
                            .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
                            .listRowSeparator(.hidden)
                    }
                }
                // .plain místo .sidebar: sidebar styl mimo split view
                // kreslí šedý pás nad prvním řádkem (ověřeno screenshotem).
                .listStyle(.plain)
            }

            Text("\(model.filteredProjects.count) z \(model.projects.count) projektů")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.bottom, 6)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var emptyListGuidance: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text("Zatím tu nejsou žádné projekty.")
                .font(.headline)
            Text("Přidejte projekt tlačítkem „Přidat projekt“ výše, nebo přetáhněte jeho složku na okno aplikace.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Přidat projekt") { model.addProjectViaDialog() }
                .disabled(model.busy)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func projectRow(_ project: Project) -> some View {
        let isSelected = model.selectedProjectId == project.id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(project.id)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.white : Color(red: 0.161, green: 0.145, blue: 0.141))
                Spacer()
                dbStatusLabel(project, selected: isSelected)
            }
            HStack(spacing: 8) {
                Text(project.host)
                    .font(.system(size: 11.5))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.75) : Color(red: 0.431, green: 0.404, blue: 0.373))
                    .lineLimit(1)
                Spacer()
                phpPicker(project, selected: isSelected)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? Color.nestBrand : Color.white)
        )
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor).opacity(0.45))
                .frame(height: 0.5)
                .padding(.horizontal, 10)
        }
    }

    private func dbStatusLabel(_ project: Project, selected: Bool) -> some View {
        let mariadbRunning = model.mariadbRunningCached
        // Ikona i text ve stejné barvě (Label by ikonu tónoval akcentem aplikace);
        // na tmavém vybraném řádku světlejší odstíny, jinak tmavé kvuli kontrastu.
        let (icon, text, color): (String, String, Color) =
            !mariadbRunning
                ? ("circle.slash", "DB neběží",
                   selected ? Color.white.opacity(0.65) : Color(red: 0.431, green: 0.404, blue: 0.373))
                : model.databasesExisting.contains(project.database.name)
                    ? ("checkmark.circle.fill", "DB připravena",
                       selected ? Color(red: 0.53, green: 0.93, blue: 0.66) : Color(red: 0.09, green: 0.45, blue: 0.20))
                    : ("exclamationmark.circle.fill", "DB chybí",
                       selected ? Color(red: 0.99, green: 0.75, blue: 0.45) : Color(red: 0.80, green: 0.38, blue: 0.04))
        return HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(color)
            Text(text)
                .font(.caption.weight(.medium))
                .foregroundStyle(color)
        }
    }

    /// Výběr verze v řádku vlastní pilulkou s popoverem: systémový popup
    /// Picker na vybraném (tmavém) řádku splýval s pozadím a verze nebyla
    /// vidět, a Menu s vlastním popiskem na macOS text verze vůbec
    /// nevykreslí (zůstane jen šipka). Pilulka proto barvy volí podle
    /// výběru řádku a seznam verzí otevírá popover.
    func phpPicker(_ project: Project, selected: Bool) -> some View {
        Button {
            model.pickerProjectId = project.id
        } label: {
            HStack(spacing: 4) {
                Text(project.phpVersion.rawValue)
                    .font(.system(size: 13, weight: .medium))
                Spacer(minLength: 2)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(selected ? Color.white : Color.nestBrand)
            .padding(.horizontal, 8)
            .frame(width: 86, height: 26)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(selected ? Color.white.opacity(0.18) : Color.secondary.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .disabled(model.busy)
        .help("PHP verze projektu (chybějící se po výběru nainstaluje)")
        .accessibilityLabel("PHP verze projektu \(project.id), aktuálně \(project.phpVersion.rawValue)")
        .popover(isPresented: Binding(
            get: { model.pickerProjectId == project.id },
            set: { if !$0 && model.pickerProjectId == project.id { model.pickerProjectId = nil } }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("PHP verze")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(red: 0.431, green: 0.404, blue: 0.373))
                    .padding(.horizontal, 8)
                    .padding(.bottom, 2)
                ForEach(PhpVersion.allCases, id: \.self) { version in
                    Button {
                        model.pickerProjectId = nil
                        model.setPhpVersion(projectId: project.id, version: version)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark")
                                .foregroundStyle(Color.nestBrand)
                                .frame(width: 14)
                                .opacity(version == project.phpVersion ? 1 : 0)
                            Text(version.label)
                                .foregroundStyle(Color(red: 0.161, green: 0.145, blue: 0.141))
                            Spacer()
                            if !model.installedPhpVersions.contains(version) {
                                Text("nenainstalováno")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color(red: 0.431, green: 0.404, blue: 0.373))
                            }
                        }
                        .padding(.horizontal, 8)
                        .frame(width: 224, height: 28)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
            .background(Color.white)
            .environment(\.colorScheme, .light)
        }
    }
}
