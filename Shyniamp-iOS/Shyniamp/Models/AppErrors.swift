import Foundation

struct ApiException: LocalizedError {
    let message: String
    let statusCode: Int?
    let underlying: Error?

    init(_ message: String, statusCode: Int? = nil, cause: Error? = nil) {
        self.message = message
        self.statusCode = statusCode
        self.underlying = cause
    }

    var errorDescription: String? { message }
}

struct UnauthorizedException: LocalizedError {
    var errorDescription: String? { "로그인이 만료됐습니다. 다시 시도해 주세요." }
}

struct TotpWrongCodeException: LocalizedError {
    let message: String
    init(_ message: String = "인증번호가 올바르지 않습니다.") { self.message = message }
    var errorDescription: String? { message }
}

struct DownloadCancelledError: LocalizedError {
    var errorDescription: String? { "다운로드가 취소됐습니다" }
}

enum AppErrors {
    static func friendly(_ error: Error) -> String {
        if let api = error as? ApiException { return api.message }
        if error is UnauthorizedException { return "로그인이 만료됐습니다. 다시 시도해 주세요." }
        if let totp = error as? TotpWrongCodeException { return totp.message }
        if error is DownloadCancelledError { return "다운로드가 취소됐습니다" }

        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorNotConnectedToInternet, NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
                return "네트워크에 연결할 수 없습니다. 연결 상태를 확인해 주세요."
            case NSURLErrorTimedOut:
                return "서버 응답이 늦어지고 있습니다. 잠시 후 다시 시도해 주세요."
            case NSURLErrorCannotConnectToHost:
                return "서버에 연결할 수 없습니다. 네트워크 연결 상태를 확인해 주세요."
            case NSURLErrorNetworkConnectionLost:
                return "서버와의 연결이 끊겼습니다. 잠시 후 다시 시도해 주세요."
            case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate:
                return "보안 연결에 실패했습니다. 서버 주소를 확인해 주세요."
            default:
                return "네트워크 오류가 발생했습니다. 연결을 확인해 주세요."
            }
        }
        let msg = error.localizedDescription
        return msg.isEmpty ? "불러오지 못했습니다." : msg
    }

    static func shortReason(_ error: Error) -> String {
        if let api = error as? ApiException, let code = api.statusCode {
            return "HTTP \(code)"
        }
        let msg = error.localizedDescription
        if let r = msg.range(of: #"\(HTTP (\d{3})\)"#, options: .regularExpression) {
            return String(msg[r]).trimmingCharacters(in: CharacterSet(charactersIn: "()"))
        }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorTimedOut: return "시간 초과"
            case NSURLErrorNotConnectedToInternet, NSURLErrorCannotFindHost: return "연결 실패"
            case NSURLErrorNetworkConnectionLost: return "연결 끊김"
            default: return "네트워크 오류"
            }
        }
        return "오류"
    }

    static func isNetworkError(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorNotConnectedToInternet,
                 NSURLErrorCannotFindHost,
                 NSURLErrorDNSLookupFailed,
                 NSURLErrorTimedOut,
                 NSURLErrorCannotConnectToHost,
                 NSURLErrorNetworkConnectionLost,
                 NSURLErrorSecureConnectionFailed,
                 NSURLErrorInternationalRoamingOff,
                 NSURLErrorDataNotAllowed:
                return true
            default:
                return false
            }
        }
        let msg = error.localizedDescription.lowercased()
        return msg.contains("connection reset")
            || msg.contains("broken pipe")
            || msg.contains("network is unreachable")
            || msg.contains("timed out")
    }
}

enum CrashLog {
    private static var fileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("last_crash.txt")
    }

    static func record(_ title: String, detail: String = "") {
        let df = DateFormatter()
        df.locale = Locale(identifier: "ko_KR")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let stamp = df.string(from: Date())
        let text = "[\(stamp)] \(title)\(detail.isEmpty ? "" : "\n\(detail)")"
        try? text.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    static func read() -> String? {
        guard let data = try? Data(contentsOf: fileURL),
              let text = String(data: data, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return text
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
