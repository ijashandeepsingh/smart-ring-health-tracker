import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirmDemo = false
    @State private var confirmErase = false

    private var estimatedMaxHr: Int {
        Int(Formula.estimateMaxHr(age: model.settings.age).rounded())
    }

    private var customMaxBinding: Binding<Bool> {
        Binding(
            get: { model.settings.maxHr != nil },
            set: { on in
                model.settings.maxHr = on ? Formula.estimateMaxHr(age: model.settings.age).rounded() : nil
            }
        )
    }

    private var maxHrBinding: Binding<Double> {
        Binding(
            get: { model.settings.maxHr ?? 190 },
            set: { model.settings.maxHr = $0 }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("You") {
                    Stepper("Age \(model.settings.age)", value: $model.settings.age, in: 10...90)
                }

                Section {
                    Toggle("Use my own max heart rate", isOn: customMaxBinding)
                    if model.settings.maxHr != nil {
                        Stepper("Max \(Int(model.settings.maxHr ?? 190)) bpm",
                                value: maxHrBinding, in: 120...230)
                    }
                } header: {
                    Text("Max heart rate")
                } footer: {
                    Text("Without your own value the app uses 208 − 0.7 × age, which is \(estimatedMaxHr) bpm for you.")
                }

                Section("Data") {
                    Text("\(model.minuteCount) minutes stored on this phone")
                    Button("Prepare export") { model.prepareExport() }
                    if let file = model.exportFile {
                        ShareLink(item: file) {
                            Label("Share \(file.lastPathComponent)", systemImage: "square.and.arrow.up")
                        }
                    }
                    Button("Load demo data") { confirmDemo = true }
                    Button("Erase all data", role: .destructive) { confirmErase = true }
                }
            }
            .navigationTitle("Settings")
            .confirmationDialog("Replace the stored minutes with 21 days of simulated data?",
                                isPresented: $confirmDemo,
                                titleVisibility: .visible) {
                Button("Load demo data", role: .destructive) { model.loadDemo() }
            }
            .confirmationDialog("Erase all stored minutes?",
                                isPresented: $confirmErase,
                                titleVisibility: .visible) {
                Button("Erase", role: .destructive) { model.eraseAll() }
            }
        }
    }
}
