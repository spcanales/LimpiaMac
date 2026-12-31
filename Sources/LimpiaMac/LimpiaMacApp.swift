import SwiftUI

@main
struct LimpiaMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("LimpiaMac", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 960, minHeight: 680)
                .preferredColorScheme(.light)
                .onAppear { delegate.model = model; model.refreshSystemMetrics() }
        }
        .defaultSize(width: 1160, height: 790)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Limpieza") {
                Button("Analizar") {
                    if model.section == .duplicates { model.analyzeDuplicates() }
                    else { model.section = .cleanup; model.analyze() }
                }
                    .keyboardShortcut("r").disabled(model.busy || model.purging || model.showDiskAccessGuide)
                Button("Cancelar operacion") { model.cancel() }
                    .keyboardShortcut(".").disabled(!model.busy)
                Divider()
                Button("Acceso al disco…") { model.showDiskAccessGuide = true }
                    .disabled(model.busy || model.purging || model.showDiskAccessGuide)
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.busy || model.purging else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Hay una operacion en curso"
        alert.informativeText = "Espera a que termine o cancela el analisis o la limpieza desde la ventana."
        alert.addButton(withTitle: "Volver")
        alert.runModal()
        return .terminateCancel
    }
}
