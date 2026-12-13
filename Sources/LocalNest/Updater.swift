import Sparkle

/// Automatické aktualizace přes Sparkle (stejný vzor jako Lumichat; bez
/// Developer ID/notarizace – pravost aktualizací hlídá EdDSA podpis archivu,
/// veřejný klíč je v Info.plistu, appcast na GitHubu folpy/localnest).
final class AppUpdater: NSObject {
    static let shared = AppUpdater()

    private let controller: SPUStandardUpdaterController

    override init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        super.init()
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }
}
