import CryptoKit
import Foundation
import Security

public enum OutboundClientIdentityError: Error, Equatable {
    case importFailed(OSStatus)
    case identityMissing
}

/// Outbound HTTPS identity: turns the device PKCS#12 bundle into the
/// URLSession credential presented when a peer requests a client certificate
/// during the TLS handshake. Peers that never ask see no change in behavior —
/// URLSession surfaces this credential only through a client-certificate
/// authentication challenge, so no challenge means no presentation.
public enum OutboundClientIdentity {
    public static let defaultPKCS12Password = "localsend"

    public static func loadCredential(
        p12Data: Data,
        password: String = defaultPKCS12Password
    ) throws -> URLCredential {
        let options: [String: Any]
        if #available(macOS 15, *) {
            options = [
                kSecImportExportPassphrase as String: password,
                kSecImportToMemoryOnly as String: true,
            ]
        } else {
            options = [kSecImportExportPassphrase as String: password]
        }
        var rawItems: CFArray?
        let status = SecPKCS12Import(p12Data as CFData, options as CFDictionary, &rawItems)
        guard status == errSecSuccess else {
            throw OutboundClientIdentityError.importFailed(status)
        }
        guard let items = rawItems as? [[String: Any]],
              let firstItem = items.first,
              let identity = firstItem[kSecImportItemIdentity as String] as! SecIdentity? else {
            throw OutboundClientIdentityError.identityMissing
        }
        return URLCredential(identity: identity, certificates: nil, persistence: .none)
    }

    /// SHA-256 over the DER certificate inside the identity, lowercase hex —
    /// the same value `info.fingerprint` advertises on the wire, so the peer's
    /// fingerprint check compares the certificate against its own request.
    public static func fingerprint(of credential: URLCredential) -> String? {
        guard let identity = credential.identity else {
            return nil
        }
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess,
              let certificate else {
            return nil
        }
        let derData = SecCertificateCopyData(certificate) as Data
        return SHA256.hash(data: derData).map { String(format: "%02x", $0) }.joined()
    }
}

/// Refusal classification for 403 answers so transfer history and logs can
/// tell a client-identity rejection apart from an ordinary decline. The
/// fingerprint-mismatch sentences are matched exactly (case-insensitive,
/// trimmed) across every language the Windows peer ships, plus the official
/// LocalSend core wording; any other message reads as a plain decline.
public enum PeerRefusal {
    public static let fingerprintMismatchCode = "client_fingerprint_mismatch"
    public static let declinedCode = "peer_declined"

    private static let fingerprintMismatchMessages: Set<String> = [
        // LocalSendDotNet.Resources: ClientFingerprintMismatch / ClientCertificateRequired.
        "the client certificate fingerprint does not match.",
        "客户端证书指纹不匹配",
        "クライアント証明書のフィンガープリントが一致しません",
        "클라이언트 인증서 지문이 일치하지 않습니다",
        "la huella del certificado del cliente no coincide",
        "l\u{2019}empreinte du certificat client ne correspond pas",
        "a client certificate is required.",
        "需要客户端证书",
        "クライアント証明書が必要です",
        "클라이언트 인증서가 필요합니다",
        "se requiere un certificado del cliente",
        "un certificat client est requis",
        // Official LocalSend core.
        "fingerprint does not match the client certificate",
    ]

    /// LocalSend v2 error responses carry `{"message": "..."}`.
    public static func message(fromResponseBody data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = object["message"] as? String else {
            return nil
        }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func failureCode(message: String?) -> String {
        guard let message else { return declinedCode }
        let normalized = message.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return fingerprintMismatchMessages.contains(normalized)
            ? fingerprintMismatchCode
            : declinedCode
    }
}

/// Failure-cause presentation: maps a persisted failure code (with the raw
/// peer or transport message as fallback context) to the English phrase the
/// UI layer uses as its localization key, so users read one readable line
/// instead of a technical code or the peer's original wording.
public enum FailureReasonPresentation {
    public static let fingerprintMismatchKey = "The peer could not verify this Mac's identity"
    public static let declinedKey = "The peer declined the transfer"
    public static let pinKey = "The peer rejected the submitted PIN"
    public static let networkKey = "Could not connect to the peer"
    public static let certificateKey = "The peer's certificate is not trusted"
    public static let invalidResponseKey = "The peer returned an unexpected response"
    public static let unknownKey = "The transfer failed"

    public static func messageKey(code: String?, message: String?) -> String {
        switch code {
        case PeerRefusal.fingerprintMismatchCode:
            return fingerprintMismatchKey
        case PeerRefusal.declinedCode:
            return declinedKey
        case "pin_rejected":
            return pinKey
        case "network_unavailable":
            return networkKey
        case "certificate_mismatch":
            return certificateKey
        case "invalid_peer_response":
            return invalidResponseKey
        default:
            break
        }
        // A code-less caller only has the raw message: 403 refusals still
        // classify through their wording before falling back to the generic
        // phrase.
        if code == nil, let message, !message.isEmpty {
            switch PeerRefusal.failureCode(message: message) {
            case PeerRefusal.fingerprintMismatchCode:
                return fingerprintMismatchKey
            case PeerRefusal.declinedCode:
                return declinedKey
            default:
                break
            }
        }
        return unknownKey
    }
}
