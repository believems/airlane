import Foundation

enum NetworkPorts {
    static let discoveryPort: UInt16 = 53317
    static let transferPort: UInt16 = 53318
    /// Plain-HTTP port of the web share link; browsers reject self-signed
    /// certificates, so the guest pages never ride the HTTPS transfer port.
    static let webSharePort: UInt16 = 53319
}
