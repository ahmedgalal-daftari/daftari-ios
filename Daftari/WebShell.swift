import Foundation
import CryptoKit
import WebKit
import UIKit
import AuthenticationServices

/// Loads the Daftari web app and hands it a Google ID token obtained through the
/// system auth sheet, because Google blocks its OAuth page inside embedded webviews.
final class WebShell: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    static let site = URL(string: "https://daftari-308f3.web.app/")!
    static let googleClientID = "325680077877-sp2tseabn7onqijiuikappd5t1egnuva.apps.googleusercontent.com"
    static let redirectScheme = "com.googleusercontent.apps.325680077877-sp2tseabn7onqijiuikappd5t1egnuva"

    let webView: WKWebView
    @Published var showSignInBar = false
    private var session: ASWebAuthenticationSession?

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let controller = WKUserContentController()
        let bridge = """
        window.daftariNative = {
          isNative: true,
          signInWithIdToken: function (idToken, accessToken) {
            window.dispatchEvent(new CustomEvent('daftari-native-token', { detail: { idToken: idToken, accessToken: accessToken } }));
            return true;
          }
        };
        """
        controller.addUserScript(WKUserScript(source: bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController = controller
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
    }

    func load() { webView.load(URLRequest(url: Self.site)) }

    func startGoogleSignIn() {
        guard !Self.googleClientID.hasPrefix("REPLACE_WITH") else { return }
        var comps = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        let verifier = PKCE.verifier()
        comps.queryItems = [
            .init(name: "client_id", value: Self.googleClientID),
            .init(name: "redirect_uri", value: "\(Self.redirectScheme):/oauth2redirect"),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: "openid email profile"),
            .init(name: "code_challenge", value: PKCE.challenge(for: verifier)),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "prompt", value: "select_account")
        ]
        let auth = ASWebAuthenticationSession(url: comps.url!, callbackURLScheme: Self.redirectScheme) { [weak self] callback, error in
            guard let self, let callback, error == nil else { return }
            guard let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "code" })?.value else { return }
            TokenExchange.exchange(code: code, verifier: verifier) { result in
                DispatchQueue.main.async {
                    if case .success(let tokens) = result { self.deliver(tokens) }
                }
            }
        }
        auth.presentationContextProvider = self
        session = auth
        auth.start()
    }

    private func deliver(_ tokens: [String: Any]) {
        guard let idToken = tokens["id_token"] as? String else { return }
        let access = (tokens["access_token"] as? String) ?? ""
        let js = "window.daftariNative && window.daftariNative.signInWithIdToken(\(jsString(idToken)), \(jsString(access)));"
        webView.evaluateJavaScript(js)
        showSignInBar = false
    }

    private func jsString(_ value: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: [value])
        let text = String(data: data, encoding: .utf8) ?? "[\"\"]"
        return String(text.dropFirst().dropLast())
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        webView.window ?? ASPresentationAnchor()
    }
}

extension WebShell: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { return decisionHandler(.allow) }
        let allowed = ["daftari-test.web.app", "daftari-308f3.web.app", "daftari-27.web.app",
                       "accounts.google.com", "daftari-308f3.firebaseapp.com"]
        if let host = url.host, allowed.contains(host) { return decisionHandler(.allow) }
        if navigationAction.navigationType == .linkActivated {
            UIApplication.shared.open(url)
            return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }
}

enum PKCE {
    static func verifier() -> String {
        let key = SymmetricKey(size: .bits256)
        return key.withUnsafeBytes { Data($0) }.base64URLEncoded()
    }
    static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded()
    }
}

private extension Data {
    func base64URLEncoded() -> String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
