import SwiftUI

struct ContentView: View {
    @State private var activeEndpoint = AppConfig.primaryEndpoint
    @State private var loadState: WebLoadState = .loading
    @State private var reloadID = UUID()
    @State private var sharedFileURL: URL?
    @State private var sharedFileID = UUID()

    var body: some View {
        ZStack {
            CodexWebView(
                url: activeEndpoint,
                reloadID: reloadID,
                sharedFileURL: sharedFileURL,
                sharedFileID: sharedFileID,
                loadState: $loadState
            )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()

            if loadState.isBlocking {
                statusOverlay
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: loadState)
        .preferredColorScheme(.dark)
        .background(Color.black)
        .onOpenURL { url in
            sharedFileURL = url
            sharedFileID = UUID()
        }
    }

    private var statusOverlay: some View {
        VStack(spacing: 14) {
            Image(systemName: loadState.symbolName)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(loadState.tint)

            VStack(spacing: 6) {
                Text(loadState.title)
                    .font(.headline)
                Text(loadState.message(for: activeEndpoint))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if case .failed = loadState {
                VStack(spacing: 8) {
                    Button {
                        loadState = .loading
                        reloadID = UUID()
                    } label: {
                        Label("Retry", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)

                    ForEach(AppConfig.fallbackEndpoints, id: \.self) { endpoint in
                        Button {
                            activeEndpoint = endpoint
                            loadState = .loading
                            reloadID = UUID()
                        } label: {
                            Label(endpoint.absoluteString, systemImage: "network")
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding()
    }
}

#Preview {
    ContentView()
}
