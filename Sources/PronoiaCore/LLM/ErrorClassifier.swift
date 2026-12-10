import Foundation

public enum ProviderErrorKind: String, Sendable {
    case rateLimit, auth, overloaded, serverError, timeout, network, zeroToken, stall, badRequest, unknown

    /// Whether trying the same provider again (or the next one) can help.
    public var retryable: Bool {
        switch self {
        case .auth, .badRequest: return false
        default: return true
        }
    }

    /// Seconds to keep a provider out of rotation after this failure.
    public var cooldown: TimeInterval {
        switch self {
        case .auth: return 3600
        case .rateLimit: return 30
        case .overloaded, .serverError: return 15
        case .timeout, .network, .zeroToken, .stall: return 5
        case .badRequest, .unknown: return 0
        }
    }
}

public enum ErrorClassifier {
    static let stallPhrases = [
        "could you repeat", "can you repeat", "i didn't catch", "i did not catch",
        "please provide the question", "what would you like me to",
    ]

    public static func classify(status: Int?, message: String = "", timedOut: Bool = false, receivedTokens: Int = 1) -> ProviderErrorKind {
        if timedOut { return .timeout }
        if let status {
            switch status {
            case 401, 403: return .auth
            case 429: return .rateLimit
            case 529, 503: return .overloaded
            case 400, 404, 422: return .badRequest
            case 500..<600: return .serverError
            default: break
            }
        }
        let lower = message.lowercased()
        if lower.contains("rate limit") || lower.contains("quota") { return .rateLimit }
        if lower.contains("api key") || lower.contains("unauthorized") || lower.contains("invalid_key") { return .auth }
        if lower.contains("overloaded") { return .overloaded }
        if lower.contains("offline") || lower.contains("network") || lower.contains("connection") { return .network }
        if receivedTokens == 0 && status == nil && message.isEmpty { return .zeroToken }
        return .unknown
    }

    /// A reply that asks for the question again instead of answering counts as a failure.
    public static func isStall(_ answer: String) -> Bool {
        let lower = answer.lowercased()
        return answer.count < 200 && stallPhrases.contains { lower.contains($0) }
    }
}
