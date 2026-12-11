//
//  SideStoreActivityAttributes.swift
//  SideStore
//

#if os(iOS) && canImport(ActivityKit)
import ActivityKit
import Foundation

@available(iOS 16.1, *)
public struct SideStoreActivityAttributes: ActivityAttributes {
    public enum Kind: String, Codable, Hashable, Sendable {
        case refresh
        case install
        case pairing
        case jit
    }

    public struct ContentState: Codable, Hashable, Sendable {
        public var title: String
        public var detail: String
        public var progress: Double
        public var code: String?
        public var finished: Bool
        public var failed: Bool

        public init(title: String, detail: String, progress: Double, code: String? = nil, finished: Bool = false, failed: Bool = false) {
            self.title = title
            self.detail = detail
            self.progress = progress
            self.code = code
            self.finished = finished
            self.failed = failed
        }
    }

    public var kind: Kind
    public var accentHex: String

    public init(kind: Kind, accentHex: String) {
        self.kind = kind
        self.accentHex = accentHex
    }
}

public enum SideStoreControlLinks {
    public static let refresh = URL(string: "sidestore://refresh")!
    public static let jit = URL(string: "sidestore://jit")!
    public static let stopLocation = URL(string: "sidestore://location?action=stop")!
    public static let scripts = URL(string: "sidestore://scripts")!
    public static let wrapped = URL(string: "sidestore://wrapped")!
}
#endif
