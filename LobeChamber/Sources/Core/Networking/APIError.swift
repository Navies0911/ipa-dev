import Foundation

enum APIError: LocalizedError, Sendable {
    case invalidServerURL
    case notAuthenticated
    case unauthorized(String)
    case httpError(statusCode: Int, message: String)
    case trpcError(code: String?, message: String)
    case decodingError(String)
    case networkError(String)
    case offline
    case preconditionFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidServerURL:
            return "Invalid server URL. Please enter a valid http(s) address."
        case .notAuthenticated:
            return "You are not signed in."
        case .unauthorized(let message):
            return message.isEmpty ? "Session expired. Please sign in again." : message
        case .httpError(let statusCode, let message):
            return message.isEmpty ? "HTTP \(statusCode)" : "HTTP \(statusCode): \(message)"
        case .trpcError(let code, let message):
            if let code, !code.isEmpty, !message.contains(code) {
                return "\(message) (\(code))"
            }
            return message.isEmpty ? "Request failed" : message
        case .decodingError(let message):
            return "Failed to decode response: \(message)"
        case .networkError(let message):
            return message.isEmpty ? "Network request failed." : message
        case .offline:
            return "No internet connection."
        case .preconditionFailed(let message):
            return message.isEmpty ? "Precondition failed." : message
        }
    }

    var isUnauthorized: Bool {
        switch self {
        case .unauthorized, .notAuthenticated:
            return true
        case .httpError(let statusCode, _):
            return statusCode == 401
        case .trpcError(let code, _):
            return code == "UNAUTHORIZED"
        default:
            return false
        }
    }
}
