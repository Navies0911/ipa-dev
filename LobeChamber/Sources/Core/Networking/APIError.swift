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
            return "服务器地址无效，请输入有效的 http(s) 地址。"
        case .notAuthenticated:
            return "尚未登录。"
        case .unauthorized(let message):
            return message.isEmpty ? "登录状态已过期，请重新登录。" : message
        case .httpError(let statusCode, let message):
            return message.isEmpty ? "HTTP \(statusCode)" : "HTTP \(statusCode)：\(message)"
        case .trpcError(let code, let message):
            if let code, !code.isEmpty, !message.contains(code) {
                return "\(message) (\(code))"
            }
            return message.isEmpty ? "请求失败。" : message
        case .decodingError(let message):
            return "响应数据解析失败：\(message)"
        case .networkError(let message):
            return message.isEmpty ? "网络请求失败，请检查网络连接。" : message
        case .offline:
            return "当前无网络连接。"
        case .preconditionFailed(let message):
            return message.isEmpty ? "前置条件未满足。" : message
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
