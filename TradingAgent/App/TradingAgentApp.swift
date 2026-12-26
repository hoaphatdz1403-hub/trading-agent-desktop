import SwiftUI

@main
struct TradingAgentApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Trading Agent", id: "main") {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 1040, idealWidth: 1240, maxWidth: .infinity, minHeight: 665, idealHeight: 800)
        }
        .defaultSize(width: 1240, height: 800)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Настройки…") { model.showSettings = true }
                    .keyboardShortcut(",", modifiers: [.command])
                    .disabled(model.isRunning || model.exporting || model.showSettings)
            }
            CommandMenu("Анализ") {
                Button(model.mode == .quotes ? "Показать котировки" : "Запустить анализ") { model.startAnalysis() }
                    .keyboardShortcut(.return, modifiers: [.command])
                    .disabled(model.isRunning || model.exporting || model.showSettings)
                Button("Отменить") { model.cancel() }
                    .keyboardShortcut(".", modifiers: [.command])
                    .disabled(!model.isRunning)
                Button("Учебный разбор ОФЗ 26238") { model.openDemoOFZ() }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
                    .disabled(model.isRunning || model.exporting || model.showSettings)
            }
        }
    }
}
