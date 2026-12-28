import Foundation
import CryptoKit
import WebKit
import UIKit
import AuthenticationServices

/// Loads the Daftari web app and hands it a Google ID token obtained through the
/// system auth sheet, because Google blocks its OAuth page inside embedded webviews.
/// The page starts sign-in itself by calling `daftariNative.startSignIn()`; failures
/// come back to the page as a `daftari-native-auth-error` DOM event.
final class WebShell: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    static let site = URL(string: "https://daftari-308f3.web.app/")!
    static let googleClientID = "325680077877-sp2tseabn7onqijiuikappd5t1egnuva.apps.googleusercontent.com"
    static let redirectScheme = "com.googleusercontent.apps.325680077877-sp2tseabn7onqijiuikappd5t1egnuva"
    static let signInHandler = "daftariSignIn"

    let webView: WKWebView
    private var session: ASWebAuthenticationSession?
    private var handler: ScriptBridge?
    private var speech: SpeechBridge?

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let controller = WKUserContentController()
        let bridgeScript = """
        window.daftariNative = {
          isNative: true,
          startSignIn: function () {
            try { window.webkit.messageHandlers.daftariSignIn.postMessage('signin'); return true; }
            catch (e) { return false; }
          },
          signInWithIdToken: function (idToken, accessToken) {
            window.dispatchEvent(new CustomEvent('daftari-native-token', { detail: { idToken: idToken, accessToken: accessToken } }));
            return true;
          }
        };
        """
        controller.addUserScript(WKUserScript(source: bridgeScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController = controller
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        let scriptHandler = ScriptBridge(target: self)
        handler = scriptHandler
        controller.add(scriptHandler, name: Self.signInHandler)
        let speechBridge = SpeechBridge(shell: self)
        speech = speechBridge
        controller.add(speechBridge, name: SpeechBridge.handlerName)
        controller.addUserScript(WKUserScript(source: Self.speechShim, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
    }

    func load() { webView.load(URLRequest(url: Self.site)) }

    func runJS(_ js: String) { webView.evaluateJavaScript(js) }

    /// Maps the standard SpeechRecognition API onto the native bridge, so the page's
    /// own mic buttons work inside the app exactly as they do in a browser.
    static let speechShim = """
    (function () {
      try {
        if (!window.webkit || !window.webkit.messageHandlers || !window.webkit.messageHandlers.daftariSpeech) return;
        var handlers = window.webkit.messageHandlers;
        var instances = {};
        var seq = 0;
        function post(payload) { try { handlers.daftariSpeech.postMessage(payload); } catch (e) {} }
        function NativeSpeechRecognition() {
          this.lang = 'ar-SA';
          this.continuous = false;
          this.interimResults = false;
          this.maxAlternatives = 1;
          this.onresult = null;
          this.onerror = null;
          this.onend = null;
          this.onstart = null;
          this._id = 'sr' + (++seq);
          instances[this._id] = this;
        }
        NativeSpeechRecognition.prototype.start = function () {
          post({ action: 'start', id: this._id, lang: this.lang || 'ar-SA', interim: this.interimResults === true });
          if (typeof this.onstart === 'function') { try { this.onstart({}); } catch (e) {} }
        };
        NativeSpeechRecognition.prototype.stop = function () { post({ action: 'stop', id: this._id }); };
        NativeSpeechRecognition.prototype.abort = function () { post({ action: 'abort', id: this._id }); };
        window.addEventListener('daftari-speech', function (event) {
          var detail = event.detail || {};
          var rec = instances[detail.id];
          if (!rec) return;
          if (detail.type === 'result') {
            var text = String(detail.text || '').trim();
            var results = [];
            if (text) {
              var item = [{ transcript: text, confidence: 1 }];
              item.isFinal = detail.isFinal === true;
              results.push(item);
            }
            if (typeof rec.onresult === 'function') { try { rec.onresult({ resultIndex: 0, results: results }); } catch (e) {} }
            return;
          }
          if (detail.type === 'error') {
            if (typeof rec.onerror === 'function') { try { rec.onerror({ error: detail.error || 'unknown', message: detail.message || '' }); } catch (e) {} }
            return;
          }
          if (detail.type === 'end') {
            delete instances[detail.id];
            if (typeof rec.onend === 'function') { try { rec.onend({}); } catch (e) {} }
          }
        });
        window.SpeechRecognition = NativeSpeechRecognition;
        window.webkitSpeechRecognition = NativeSpeechRecognition;
      } catch (e) {}
    })();
    """

    func startGoogleSignIn() {
        guard !Self.googleClientID.hasPrefix("REPLACE_WITH") else {
            report("Google sign-in is not configured in this build.")
            return
        }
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
            guard let self else { return }
            if let error {
                let ns = error as NSError
                if ns.domain == ASWebAuthenticationSessionErrorDomain,
                   ns.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                    return
                }
                self.report(ns.localizedDescription)
                return
            }
            guard let callback,
                  let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems else {
                self.report("Google did not return a sign-in response.")
                return
            }
            if let failure = items.first(where: { $0.name == "error" })?.value {
                let description = items.first(where: { $0.name == "error_description" })?.value
                self.report(description ?? failure)
                return
            }
            guard let code = items.first(where: { $0.name == "code" })?.value else {
                self.report("Google did not return a sign-in code.")
                return
            }
            TokenExchange.exchange(code: code, verifier: verifier) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self else { return }
                    switch result {
                    case .success(let tokens):
                        if let failure = tokens["error"] as? String {
                            self.report((tokens["error_description"] as? String) ?? failure)
                            return
                        }
                        self.deliver(tokens)
                    case .failure(let failure):
                        self.report(failure.localizedDescription)
                    }
                }
            }
        }
        auth.presentationContextProvider = self
        session = auth
        if !auth.start() { report("The sign-in sheet could not open.") }
    }

    private func deliver(_ tokens: [String: Any]) {
        guard let idToken = tokens["id_token"] as? String else {
            report("Google sign-in finished without a token.")
            return
        }
        let access = (tokens["access_token"] as? String) ?? ""
        let js = "window.daftariNative && window.daftariNative.signInWithIdToken(\(jsString(idToken)), \(jsString(access)));"
        webView.evaluateJavaScript(js)
    }

    private func report(_ message: String) {
        let js = "window.dispatchEvent(new CustomEvent('daftari-native-auth-error', { detail: { message: \(jsString(message)) } }));"
        webView.evaluateJavaScript(js)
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

private final class ScriptBridge: NSObject, WKScriptMessageHandler {
    weak var target: WebShell?
    init(target: WebShell) { self.target = target }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == WebShell.signInHandler else { return }
        target?.startGoogleSignIn()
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
