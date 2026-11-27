import SwiftUI

struct LogView: View {
    @EnvironmentObject var state: AppState

    /// Ein einziger Text, damit sich mehrere Zeilen am Stück markieren und kopieren lassen
    private var text: String {
        state.log.suffix(3000).map(\.line).joined(separator: "\n")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Protokoll").font(.caption.bold())
                Spacer()
                Button("Kopieren") { state.copyLog() }
                Button("Protokoll speichern …") { state.saveLog() }
                Button("Leeren") { state.log.removeAll() }
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    Text(text)
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(8)
                    Color.clear.frame(height: 1).id("end")
                }
                .background(Color(nsColor: .textBackgroundColor))
                .onChange(of: state.log.count) { _ in
                    proxy.scrollTo("end", anchor: .bottom)
                }
            }
        }
    }
}
