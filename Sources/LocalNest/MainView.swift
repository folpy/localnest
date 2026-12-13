import SwiftUI
import UniformTypeIdentifiers

// Hlavní okno: záhlaví se stavem služeb + seznam projektů (vlevo) + detail (vpravo).
// Jediné textové pole v celé aplikaci je vyhledávání v seznamu (§10.7 výjimka).
// Projekt lze přidat tlačítkem (dialog) i přetažením složky na okno.

extension Color {
    /// Barva aplikace LocalNest (tyrkysová) — prominentní tlačítka a zvýraznění.
    static let nestBrand = Color(red: 0.05, green: 0.58, blue: 0.52)
}

struct MainView: View {
    let model: MainViewModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            NavigationSplitView {
                sidebar
                    .navigationSplitViewColumnWidth(min: 320, ideal: 380)
            } detail: {
                if let project = model.selectedProject {
                    ProjectDetailView(model: model, project: project)
                } else {
                    detailPlaceholder
                }
            }
        }
        .tint(.nestBrand)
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
    private func serviceIconButton(systemName: String, help: String, isProminent: Bool,
                                   disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .background(Circle().fill(isProminent ? Color.nestBrand : Color.secondary.opacity(0.12)))
        .foregroundStyle(isProminent ? Color.white : Color.primary)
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
    }

    /// Krátký popisek služby do hlavičky (nesmí se lámat na víc řádků).
    static func shortServiceName(_ name: String) -> String {
        if name.hasPrefix("php-fpm-") { return "PHP " + String(name.dropFirst("php-fpm-".count)) }
        if name == "mariadb" { return "MariaDB" }
        return name
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("LocalNest")
                    .font(.system(size: 17, weight: .semibold))
                ForEach(model.services, id: \.name) { service in
                    HStack(spacing: 5) {
                        Circle()
                            .fill(service.running ? Color.green : Color.secondary)
                            .frame(width: 8, height: 8)
                        Text(Self.shortServiceName(service.name))
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Text(service.running ? "běží" : "stop")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.secondary.opacity(0.12)))
                    .fixedSize(horizontal: true, vertical: false)
                }
                Spacer()
                Button("Migrace z MAMP…") {
                    model.loadMigrationSummaries()
                    model.showMigrationWizard = true
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(model.busy)
                .help("Průvodce migrací databází z MAMP (výběr projektů, export, import)")
                Button {
                    model.addProjectViaDialog()
                } label: {
                    Label("Přidat projekt", systemImage: "plus.folder.fill")
                        .lineLimit(1)
                }
                .buttonStyle(.borderedProminent)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(model.busy)
                .help("Přidat projekt ze složky (dialog) — nebo složku přetáhněte na okno")
            }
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
                } else {
                    Text(model.message)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                serviceIconButton(systemName: "play.fill", help: "Start", isProminent: true,
                                  disabled: model.busy || model.allRunning) { model.start() }
                serviceIconButton(systemName: "stop.fill", help: "Stop", isProminent: false,
                                  disabled: model.busy) { model.stop() }
                serviceIconButton(systemName: "arrow.clockwise", help: "Restart", isProminent: false,
                                  disabled: model.busy) { model.restart() }
                serviceIconButton(systemName: "arrow.triangle.2.circlepath", help: "Obnovit stav", isProminent: false,
                                  disabled: model.busy) { model.refresh() }
            }
            .frame(minHeight: 20)
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var sidebar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Hledat projekt", text: Binding(
                    get: { model.searchText },
                    set: { model.searchText = $0 }
                ))
                .textFieldStyle(.plain)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.secondary.opacity(0.12))
            )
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
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
                            .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.sidebar)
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
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(project.id)
                    .font(.headline)
                Spacer()
                dbStatusLabel(project)
            }
            Text(project.host)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                phpPicker(project)
                Spacer()
                frameworkBadge(project.framework)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? Color.nestBrand.opacity(0.12) : Color.clear)
        )
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor).opacity(0.45))
                .frame(height: 0.5)
                .padding(.horizontal, 10)
        }
    }

    /// Barevný štítek frameworku v řádku projektu (jen vzhled, hodnota se nemění).
    private func frameworkBadge(_ framework: FrameworkType) -> some View {
        let color: Color
        switch framework {
        case .prestashop: color = Color(red: 0.17, green: 0.42, blue: 0.69)
        case .wordpress: color = Color(red: 0.11, green: 0.50, blue: 0.62)
        case .laravel: color = Color(red: 0.89, green: 0.20, blue: 0.17)
        case .generic, .unknown: color = Color.secondary.opacity(0.55)
        }
        return Text(framework.label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(color))
    }

    private func dbStatusLabel(_ project: Project) -> some View {
        let mariadbRunning = model.services.first { $0.name == "mariadb" }?.running ?? false
        return Group {
            if !mariadbRunning {
                Label("DB neběží", systemImage: "circle.slash")
                    .font(.caption).foregroundStyle(.secondary)
            } else if model.databasesExisting.contains(project.database.name) {
                Label("DB připravena", systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(.green)
            } else {
                Label("DB chybí", systemImage: "exclamationmark.circle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    func phpPicker(_ project: Project) -> some View {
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
        .frame(width: 150)
        .disabled(model.busy)
        .help("PHP verze projektu (chybějící se po výběru nainstaluje)")
    }
}
