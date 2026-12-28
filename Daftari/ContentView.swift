import SwiftUI
import WebKit

struct ContentView: View {
    @StateObject private var shell = WebShell()
    var body: some View {
        WebViewContainer(shell: shell)
            .overlay(alignment: .top) {
                if shell.showSignInBar {
                    HStack(spacing: 10) {
                        Text("Sign in with Google").font(.footnote)
                        Spacer()
                        Button("Sign in") { shell.startGoogleSignIn() }.font(.footnote.bold())
                    }
                    .padding(10)
                    .background(.thinMaterial)
                }
            }
            .onAppear { shell.load() }
    }
}

struct WebViewContainer: UIViewRepresentable {
    let shell: WebShell
    func makeUIView(context: Context) -> WKWebView { shell.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
