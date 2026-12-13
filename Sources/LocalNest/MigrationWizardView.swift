import SwiftUI

// Průvodce migrací z MAMP (Fáze 4): výběr projektů zaškrtávátky, export dumpů
// z MAMP a import do cílových databází LocalNest — bez jediného napsaného údaje
// (§10.7). Konfigurační soubory projektů aplikace needituje; co je potřeba
// zkontrolovat, ukazuje detail projektu (sekce Migrace z MAMP).

struct MigrationWizardView: View {
    let model: MainViewModel

    /// Sestava pro integrované ověření (§10.8) přes ImageRenderer: bez ScrollView
    /// (ten renderer vykresluje prázdný) — místo něj pevný počet prvních řádků.
    var verificationContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBlock
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(model.migrationSummaries.prefix(9)), id: \.projectId) { summary in
                    migrationRow(summary)
                }
                if model.migrationSummaries.count > 9 {
                    Text("… a další projekty (celkem \(model.migrationSummaries.count))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            footerBlock
        }
        .padding(16)
        .frame(width: 760, height: 900)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBlock
            Divider()
            if model.migrationSummaries.isEmpty {
                Text("Žádné projekty k migraci.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(model.migrationSummaries, id: \.projectId) { summary in
                            migrationRow(summary)
                        }
                    }
                }
            }
            Divider()
            footerBlock
        }
        .padding(16)
        .background(Color(red: 0.961, green: 0.945, blue: 0.918))
        .frame(minWidth: 640, minHeight: 480)
    }

    private var headerBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Migrace z MAMP")
                .font(.title2.weight(.semibold))
            Text("1. Zaškrtněte projekty.  2. Exportovat vybrané z MAMP vytvoří dumpy (MAMP se přitom nezastavuje).  3. Importovat exportované dumpy je naimportuje do databází LocalNest. Po importu zkontrolujte v každém projektu DB údaje podle detailu — aplikace konfigurační soubory projektů sama needituje.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footerBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = model.errorText {
                Text(error)
                    .foregroundStyle(.red)
                    .lineLimit(3)
            }
            HStack(spacing: 8) {
                Button("Exportovat vybrané z MAMP") { model.exportSelectedMigrations() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.busy || model.migrationSelection.isEmpty)
                Button("Importovat exportované dumpy") { model.importExportedMigrations() }
                    .buttonStyle(.bordered)
                    .disabled(model.busy || model.migrationSelection.isEmpty)
                Spacer()
                Button("Zavřít") { model.showMigrationWizard = false }
                    .disabled(model.busy)
            }
            Text("Vybráno: \(model.migrationSelection.count) z \(model.migrationSummaries.count) projektů\(model.busy ? " — \(model.message)" : "")")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func migrationRow(_ summary: MigrationProjectSummary) -> some View {
        let selected = model.migrationSelection.contains(summary.projectId)
        return HStack(alignment: .top, spacing: 10) {
            Toggle("Vybrat \(summary.projectId)", isOn: Binding(
                get: { selected },
                set: { on in
                    if on { model.migrationSelection.insert(summary.projectId) }
                    else { model.migrationSelection.remove(summary.projectId) }
                }
            ))
            .labelsHidden()
            .disabled(model.busy)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(summary.projectId)
                        .font(.headline)
                    Text(summary.framework)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("PHP \(summary.phpVersion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let sourceName = summary.sourceDbName {
                    Text("\(summary.sourceDbUser ?? "?")@\(summary.sourceDbHost ?? "?")/\(sourceName) → \(summary.targetDatabase)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text(summary.inventoryError ?? "Inventář se nepodařil")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    if let size = summary.dumpSizeBytes {
                        Label("dump \(size / 1024 / 1024) MB", systemImage: "doc.fill")
                    } else {
                        Label("dump zatím není", systemImage: "doc")
                    }
                    if let tables = summary.targetTables {
                        Label(tables == 0 ? "cíl prázdný" : "v cíli \(tables) tabulek", systemImage: "tablecells")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(selected ? Color.nestBrand.opacity(0.08) : Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(selected ? Color.nestBrand : Color(nsColor: .separatorColor).opacity(0.55),
                        lineWidth: selected ? 1.5 : 0.75)
        )
    }
}
