import Foundation

enum TokenExchange {
    static func exchange(code: String, verifier: String, completion: @escaping (Result<[String: Any], Error>) -> Void) {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = [
            "client_id=\(WebShell.googleClientID)",
            "code=\(code)",
            "code_verifier=\(verifier)",
            "grant_type=authorization_code",
            "redirect_uri=\(WebShell.redirectScheme):/oauth2redirect"
        ].joined(separator: "&")
        request.httpBody = body.data(using: .utf8)
        URLSession.shared.dataTask(with: request) { data, _, error in
            if let error { return completion(.failure(error)) }
            guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return completion(.failure(NSError(domain: "Daftari", code: 1)))
            }
            completion(.success(object))
        }.resume()
    }
}
