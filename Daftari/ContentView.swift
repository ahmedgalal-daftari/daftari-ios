import SwiftUI
import WebKit

struct ContentView: View {
    @StateObject private var shell = WebShell()
    var body: some View {
        WebViewContainer(shell: shell)
            .onAppear { shell.load() }
    }
}

struct WebViewContainer: UIViewRepresentable {
    let shell: WebShell
    func makeUIView(context: Context) -> WKWebView { shell.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
