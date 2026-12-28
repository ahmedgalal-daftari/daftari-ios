# Daftari iOS wrapper (unsigned IPA for Ahmed's own testing)

A small SwiftUI app whose only job is to show https://daftari-308f3.web.app in a WKWebView,
plus Google sign-in through the system browser sheet (Google blocks its OAuth page inside
embedded webviews).

## Build (no Mac needed locally)
1. Push this folder to a GitHub repo.
2. Actions -> "Build unsigned IPA" -> Run workflow (macos-14, uses XcodeGen).
3. Download the `Daftari-unsigned-ipa` artifact: `Daftari-unsigned.ipa`
   (Payload/Daftari.app zipped, unsigned - he signs it himself).

## Before it can sign in
Fill two placeholders in `Daftari/WebShell.swift` and one in `project.yml`:
- `WebShell.googleClientID` - the iOS OAuth client id from the Firebase project
  (Google Cloud console -> APIs & Services -> Credentials -> Create OAuth client ID -> iOS,
  bundle id com.ahmedgalal.daftari).
- `WebShell.redirectScheme` - the reversed client id, e.g. com.googleusercontent.apps.1234-abc.
- `project.yml` -> CFBundleURLTypes -> CFBundleURLSchemes: the same reversed client id.

## Known limits
- Voice entry does not work: WKWebView has no Web Speech API. Needs SFSpeechRecognizer later.
- Nothing here has been compiled or run yet; the first CI run will need fixes.
- The app points at the production site https://daftari-308f3.web.app.
