import SwiftUI

// Hlavní okno: záhlaví se stavem služeb + seznam projektů (vlevo) + detail (vpravo).
// Jediné textové pole v celé aplikaci je vyhledávání v seznamu (§10.7 výjimka).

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
                    Text("Vyberte projekt v seznamu vlevo")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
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
                    Text("Vyberte projekt v seznamu vlevo")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("LocalNest")
                    .font(.title2.weight(.semibold))
                ForEach(model.services, id: \.name) { service in
                    HStack(spacing: 4) {
                        Circle()
                            .fill(service.running ? Color.green : Color.secondary)
                            .frame(width: 8, height: 8)
                        Text(service.name)
                            .font(.caption)
                        Text(service.running ? "běží" : "stop")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Start") { model.start() }
                    .disabled(model.busy || model.allRunning)
                Button("Stop") { model.stop() }
                    .disabled(model.busy)
                Button("Restart") { model.restart() }
                    .disabled(model.busy)
                Button("Obnovit stav") { model.refresh() }
                    .disabled(model.busy)
            }
            HStack(spacing: 8) {
                if model.busy {
                    ProgressView()
                        .controlSize(.small)
                    Text(model.message)
                } else if let error = model.errorText {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                } else {
                    Text(model.message)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let port = model.httpPort {
                    Text("http://127.0.0.1:\(port)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            .frame(minHeight: 20)
        }
        .padding(12)
    }

    private var sidebar: some View {
        VStack(spacing: 8) {
            TextField("Hledat projekt", text: Binding(
                get: { model.searchText },
                set: { model.searchText = $0 }
            ))
            .textFieldStyle(.roundedBorder)
            .padding(.horizontal, 8)

            if model.filteredProjects.isEmpty {
                Text(model.projects.isEmpty ? "Žádné projekty. Přidejte kořenovou složku v Nastavení." : "Nic neodpovídá hledání.")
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
                    }
                }
                .listStyle(.sidebar)
            }

            Text("\(model.filteredProjects.count) z \(model.projects.count) projektů")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.bottom, 6)
        }
    }

    private func projectRow(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 4) {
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
                Text(project.framework.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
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
        .frame(width: 175)
        .disabled(model.busy)
        .help("PHP verze projektu (chybějící se po výběru nainstaluje)")
    }
}
