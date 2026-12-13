import SwiftUI
import AppKit

// Vstupní bod aplikace LocalNest (vzor Lumichat: sdílený @Observable view model
// bez @State maker). Okna: hlavní seznam+detail, Nastavení, menu bar.

private let sharedViewModel: MainViewModel = MainViewModel()

@main
struct LocalNestApp: App {
    // Drží updater při životě po celou dobu běhu aplikace.
    private let updater = AppUpdater.shared

    var body: some Scene {
        WindowGroup(id: "main") {
            MainView(model: sharedViewModel)
                .frame(minWidth: 920, minHeight: 560)
                // Integrovaný ověřovací režim (§10.8): LOCALNEST_VERIFY=1 pořídí
                // snímky a report a aplikaci ukončí (viz Verification.swift).
                .task { await VerificationRunner.runIfRequested(model: sharedViewModel) }
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Zkontrolovat aktualizace…") {
                    updater.checkForUpdates()
                }
            }
        }

        // kvalifikováno, protože jádro má vlastní typ Settings (uložené nastavení aplikace)
        SwiftUI.Settings {
            SettingsView(model: sharedViewModel)
                .frame(minWidth: 560, minHeight: 520)
        }

        MenuBarExtra {
            MenuBarContent(model: sharedViewModel)
        } label: {
            Image(systemName: "server.rack")
        }
    }
}

struct MenuBarContent: View {
    let model: MainViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.allRunning ? "Služby běží" : "Služby neběží")
                .font(.headline)
            ForEach(model.services, id: \.name) { service in
                HStack(spacing: 6) {
                    Circle()
                        .fill(service.running ? Color.green : Color.secondary)
                        .frame(width: 8, height: 8)
                    Text(service.name)
                    Spacer()
                    Text(service.running ? "Běží" : "Stop")
                        .foregroundStyle(.secondary)
                }
            }
            if let port = model.httpPort {
                Text("http://127.0.0.1:\(port)")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }
            Divider()
            Button("Start") { model.start() }
                .disabled(model.busy || model.allRunning)
            Button("Stop") { model.stop() }
                .disabled(model.busy)
            Button("Restartovat") { model.restart() }
                .disabled(model.busy)
            Button("Otevřít LocalNest") {
                NSApp.activate(ignoringOtherApps: true)
                for window in NSApp.windows where window.title != "LocalNest Settings" {
                    window.makeKeyAndOrderFront(nil)
                }
            }
            Button("Nastavení…") {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
            Divider()
            Button("Ukončit LocalNest") { model.quit() }
        }
        .padding(10)
        .frame(minWidth: 240)
        .onAppear { model.refreshLight() }
    }
}
