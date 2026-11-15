import Foundation

/// Why an upload or connection test failed, phrased so the UI can show it directly.
public enum UploadError: Error, Equatable, Sendable, LocalizedError {
    case invalidConfiguration(StorageConfigurationError)
    /// No secret access key is saved for this configuration.
    case missingSecret
    case fileNotReadable(URL)
    /// The access key ID doesn't exist at this provider (`InvalidAccessKeyId`).
    case invalidAccessKeyID
    /// The secret is wrong, almost always a copy/paste mistake (`SignatureDoesNotMatch`).
    case signatureMismatch
    /// The key is valid but lacks permission for this bucket or operation (`AccessDenied`).
    case accessDenied(message: String?)
    case bucketNotFound(bucket: String)
    /// The region doesn't match the bucket, or the endpoint points at the wrong place.
    case wrongRegionOrEndpoint(message: String?)
    /// The Mac's clock is too far off for request signatures to be accepted.
    case clockSkew
    case network(code: URLError.Code, message: String)
    case cancelled
    case server(statusCode: Int, code: String?, message: String?)

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let error):
            return error.errorDescription
        case .missingSecret:
            return "No secret access key is saved for this storage."
        case .fileNotReadable(let url):
            return "Couldn't read “\(url.lastPathComponent)”."
        case .invalidAccessKeyID:
            return "The access key ID isn't recognized by your storage provider."
        case .signatureMismatch:
            return "The secret access key doesn't match the access key ID."
        case .accessDenied(let message):
            return "Access denied" + (message.map { ": \($0)" } ?? ".")
        case .bucketNotFound(let bucket):
            return "The bucket “\(bucket)” doesn't exist at this endpoint."
        case .wrongRegionOrEndpoint(let message):
            return "The region or endpoint doesn't match this bucket" + (message.map { ": \($0)" } ?? ".")
        case .clockSkew:
            return "Your Mac's clock is too far off for the storage provider to accept the request."
        case .network(_, let message):
            return "Network error: \(message)"
        case .cancelled:
            return "The upload was cancelled."
        case .server(let status, let code, let message):
            let detail = [code, message].compactMap { $0 }.joined(separator: ": ")
            return "The storage provider returned an error (HTTP \(status))" + (detail.isEmpty ? "." : ": \(detail)")
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .missingSecret, .signatureMismatch:
            return "Paste the secret access key again in Sharing settings."
        case .invalidAccessKeyID:
            return "Check the access key ID, and that the endpoint belongs to the same provider."
        case .accessDenied:
            return "Give the key permission to write (PutObject) and delete (DeleteObject) in this bucket."
        case .bucketNotFound:
            return "Check the bucket name, endpoint and addressing style."
        case .wrongRegionOrEndpoint:
            return "Use the region shown in your provider's bucket settings (R2 uses “auto”)."
        case .clockSkew:
            return "Turn on “Set time and date automatically” in System Settings › General › Date & Time."
        case .network:
            return "Check your internet connection and the endpoint address."
        default:
            return nil
        }
    }

    /// Whether retrying the same request later might succeed.
    public var isRetryable: Bool {
        switch self {
        case .network, .clockSkew: return true
        case .server(let status, _, _): return status >= 500 || status == 429
        default: return false
        }
    }

    /// Maps a non-2xx HTTP response, using the S3 XML `<Code>` when the body has one
    /// (HEAD and some DELETE responses have no body, so status codes are the fallback).
    public static func from(statusCode: Int, body: Data, bucket: String) -> UploadError {
        let parsed = S3ErrorBody.parse(body)
        switch parsed?.code {
        case "SignatureDoesNotMatch": return .signatureMismatch
        case "InvalidAccessKeyId", "InvalidToken", "ExpiredToken": return .invalidAccessKeyID
        case "AccessDenied", "AllAccessDisabled", "AccountProblem": return .accessDenied(message: parsed?.message)
        case "NoSuchBucket": return .bucketNotFound(bucket: bucket)
        case "RequestTimeTooSkewed": return .clockSkew
        case "AuthorizationHeaderMalformed", "PermanentRedirect", "IllegalLocationConstraintException", "InvalidRegionName":
            return .wrongRegionOrEndpoint(message: parsed?.message)
        default: break
        }
        switch statusCode {
        case 301, 307: return .wrongRegionOrEndpoint(message: parsed?.message)
        case 401, 403: return .accessDenied(message: parsed?.message)
        case 404 where parsed?.code == nil: return .bucketNotFound(bucket: bucket)
        default: return .server(statusCode: statusCode, code: parsed?.code, message: parsed?.message)
        }
    }

    /// Maps a transport-level error thrown by URLSession or the task machinery.
    public static func from(_ error: Error) -> UploadError {
        if let error = error as? UploadError { return error }
        if error is CancellationError { return .cancelled }
        if let urlError = error as? URLError {
            return urlError.code == .cancelled
                ? .cancelled
                : .network(code: urlError.code, message: urlError.localizedDescription)
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            let code = URLError.Code(rawValue: nsError.code)
            return code == .cancelled ? .cancelled : .network(code: code, message: nsError.localizedDescription)
        }
        return .network(code: .unknown, message: error.localizedDescription)
    }
}

/// The `<Error><Code>…</Code><Message>…</Message></Error>` body S3-compatible services return.
public struct S3ErrorBody: Equatable, Sendable {
    public var code: String?
    public var message: String?

    /// Returns `nil` when the body is empty or isn't an S3 error document.
    public static func parse(_ data: Data) -> S3ErrorBody? {
        guard !data.isEmpty else { return nil }
        let delegate = ParserDelegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        _ = parser.parse()
        guard delegate.sawErrorRoot, delegate.code != nil || delegate.message != nil else { return nil }
        return S3ErrorBody(code: delegate.code, message: delegate.message)
    }

    private final class ParserDelegate: NSObject, XMLParserDelegate {
        var sawErrorRoot = false
        var code: String?
        var message: String?
        private var path: [String] = []
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            if path.isEmpty, elementName == "Error" { sawErrorRoot = true }
            path.append(elementName)
            text = ""
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            text += string
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            // Only direct children of <Error>; ignore nested elements with the same names.
            if path.count == 2, path.first == "Error" {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if elementName == "Code", !value.isEmpty { code = value }
                if elementName == "Message", !value.isEmpty { message = value }
            }
            if !path.isEmpty { path.removeLast() }
            text = ""
        }
    }
}
