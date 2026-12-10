import SwiftUI

/// Routes between the app's screens with soft cross-fades.
struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            switch model.phase {
            case .setup:
                SetupView()
                    .transition(.opacity)
            case .analyzing:
                WorkingView(mode: .analyzing)
                    .transition(.opacity)
            case .shots, .style, .title, .edit:
                FlowView()
                    .transition(.opacity)
            case .rendering:
                WorkingView(mode: .rendering)
                    .transition(.opacity)
            case .finished:
                PreviewView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: model.phase)
        .tint(Theme.accent)
    }
}
