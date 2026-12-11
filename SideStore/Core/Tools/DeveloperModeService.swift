//
//  DeveloperModeService.swift
//  SideStore
//

import Foundation
import Darwin
import Minimuxer
import MinimuxerCommon
#if canImport(IDevice)
import IDevice
#endif

enum DeveloperModeError: LocalizedError {
    case unavailable
    case noPairingFile
    case noEndpoint
    case ffi(String, String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return NSLocalizedString("This build of SideStore can't talk to Developer Mode.", comment: "")
        case .noPairingFile:
            return NSLocalizedString("Import or make a pairing file first.", comment: "")
        case .noEndpoint:
            return NSLocalizedString("No device address yet. Turn on the SideStore tunnel in WireGuard and try again.", comment: "")
        case .ffi(let step, let message):
            return String(format: NSLocalizedString("%@ failed: %@", comment: ""), step, message)
        }
    }
}

final class DeveloperModeService: @unchecked Sendable {
    static let shared = DeveloperModeService()

    private let worker = PinnedWorker(name: "SideStore.DeveloperMode")

    private init() {}

    func isEnabled() async -> Bool? {
        #if canImport(IDevice)
        guard let inputs = try? await Self.inputs() else { return nil }
        return try? await worker.run { try self.readStatus(inputs) }
        #else
        return nil
        #endif
    }

    func reveal() async throws {
        #if canImport(IDevice)
        _ = await isMinimuxerReady()
        let inputs = try await Self.inputs()
        try await worker.run { try self.sendAction(0, inputs) }
        #else
        throw DeveloperModeError.unavailable
        #endif
    }

    @MainActor
    private static func endpoint() -> String? {
        let config = ConnectionConfig.shared
        if config.useLocalVPN {
            return [config.overrideTunnelPeerIp, config.tunnelPeerIp ?? ""]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
        }
        let remote = config.remoteServerIp.trimmingCharacters(in: .whitespacesAndNewlines)
        return remote.isEmpty ? nil : remote
    }

    private struct Inputs {
        let proto: PairingProtocol
        let content: String
        let ip: String
    }

    private static func inputs() async throws -> Inputs {
        try await MainActor.run {
            let proto = minimuxerPairingProtocol()
            let manager = PairingFileManager.shared
            guard let content = manager.fetchPairingFile(for: proto) ?? manager.fetchPairingFile() else {
                throw DeveloperModeError.noPairingFile
            }
            guard let ip = endpoint() else { throw DeveloperModeError.noEndpoint }
            return Inputs(proto: proto, content: content, ip: ip)
        }
    }

    #if canImport(IDevice)
    private func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, step: String) throws {
        guard let error else { return }
        let message = error.pointee.message.map { String(cString: $0) } ?? "code \(error.pointee.code)"
        idevice_error_free(error)
        throw DeveloperModeError.ffi(step, message)
    }

    private func withAddress<R>(_ ip: String, port: UInt16, _ body: (UnsafePointer<idevice_sockaddr>, socklen_t) throws -> R) throws -> R {
        if ip.contains(":") {
            var address = sockaddr_in6()
            address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            address.sin6_family = sa_family_t(AF_INET6)
            address.sin6_port = port.bigEndian
            guard inet_pton(AF_INET6, ip, &address.sin6_addr) == 1 else { throw DeveloperModeError.noEndpoint }
            return try withUnsafePointer(to: &address) {
                try $0.withMemoryRebound(to: idevice_sockaddr.self, capacity: 1) { try body($0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
            }
        }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard inet_pton(AF_INET, ip, &address.sin_addr) == 1 else { throw DeveloperModeError.noEndpoint }
        return try withUnsafePointer(to: &address) {
            try $0.withMemoryRebound(to: idevice_sockaddr.self, capacity: 1) { try body($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
    }

    private final class Tunnel {
        var adapter: OpaquePointer?
        var handshake: OpaquePointer?
        var provider: OpaquePointer?

        deinit {
            if let handshake { rsd_handshake_free(handshake) }
            if let adapter { adapter_free(adapter) }
            if let provider { idevice_provider_free(provider) }
        }
    }

    private func openProvider(_ inputs: Inputs, into tunnel: Tunnel) throws {
        let bytes = Array(inputs.content.utf8)
        var pairingFile: OpaquePointer?
        try check(idevice_pairing_file_from_bytes(bytes, UInt(bytes.count), &pairingFile), step: "Read pairing file")
        try withAddress(inputs.ip, port: 62078) { address, _ in
            try check(idevice_tcp_provider_new(address, pairingFile, "SideStore", &tunnel.provider), step: "Connect to lockdown")
        }
    }

    private func openRSD(_ inputs: Inputs) throws -> Tunnel {
        let tunnel = Tunnel()
        if inputs.proto == .rppairing {
            let bytes = Array(inputs.content.utf8)
            var pairingFile: OpaquePointer?
            try check(rp_pairing_file_from_bytes(bytes, UInt(bytes.count), &pairingFile), step: "Read pairing file")
            defer { rp_pairing_file_free(pairingFile) }
            try withAddress(inputs.ip, port: AppConstants.Minimuxer.remotePairingPort) { address, length in
                try check(tunnel_create_rppairing_with_options(address, length, "SideStore", pairingFile, false, nil, nil, &tunnel.adapter, &tunnel.handshake),
                          step: "Open tunnel")
            }
            return tunnel
        }
        try openProvider(inputs, into: tunnel)
        var proxy: OpaquePointer?
        try check(core_device_proxy_connect(tunnel.provider, &proxy), step: "Start CoreDevice proxy")
        var rsdPort: UInt16 = 0
        if let error = core_device_proxy_get_server_rsd_port(proxy, &rsdPort) {
            core_device_proxy_free(proxy)
            try check(error, step: "Find RSD port")
        }
        try check(core_device_proxy_create_tcp_adapter(proxy, &tunnel.adapter), step: "Create tunnel adapter")
        var stream: OpaquePointer?
        try check(adapter_connect(tunnel.adapter, rsdPort, &stream), step: "Connect to RSD")
        try check(rsd_handshake_new(stream, &tunnel.handshake), step: "RSD handshake")
        return tunnel
    }

    private var usesRSD: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 17
    }

    private func readStatus(_ inputs: Inputs) throws -> Bool? {
        var client: OpaquePointer?
        let tunnel: Tunnel
        if usesRSD {
            tunnel = try openRSD(inputs)
            try check(lockdownd_connect_rsd(tunnel.adapter, tunnel.handshake, &client), step: "Connect to lockdown")
        } else {
            tunnel = Tunnel()
            try openProvider(inputs, into: tunnel)
            try check(lockdownd_connect(tunnel.provider, &client), step: "Connect to lockdown")
            var pairingFile: OpaquePointer?
            if idevice_provider_get_pairing_file(tunnel.provider, &pairingFile) == nil {
                if let error = lockdownd_start_session(client, pairingFile) { idevice_error_free(error) }
                idevice_pairing_file_free(pairingFile)
            }
        }
        defer {
            lockdownd_client_free(client)
            withExtendedLifetime(tunnel) {}
        }

        var value: plist_t?
        try check(lockdownd_get_value(client, "DeveloperModeStatus", "com.apple.security.mac.amfi", &value), step: "Read Developer Mode")
        guard let value else { return nil }
        defer { plist_free(value) }
        guard plist_get_node_type(value) == PLIST_BOOLEAN else { return nil }
        var enabled: UInt8 = 0
        plist_get_bool_val(value, &enabled)
        return enabled != 0
    }

    private func framed(_ object: [String: Any]) throws -> [UInt8] {
        let body = try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
        var packet = [UInt8]()
        withUnsafeBytes(of: UInt32(body.count).bigEndian) { packet.append(contentsOf: $0) }
        packet.append(contentsOf: body)
        return packet
    }

    private func send(_ packets: [[UInt8]], over stream: OpaquePointer?) throws {
        var raw: OpaquePointer?
        try check(debug_proxy_new(stream, &raw), step: "Open AMFI stream")
        defer { debug_proxy_free(raw) }
        for packet in packets {
            try check(debug_proxy_send_raw(raw, packet, UInt(packet.count)), step: "Send to AMFI")
        }
        Thread.sleep(forTimeInterval: 1.0)
    }

    private func sendAction(_ action: Int, _ inputs: Inputs) throws {
        let request = try framed(["action": action])
        if usesRSD, let tunnel = try? openRSD(inputs) {
            var service: UnsafeMutablePointer<CRsdService>?
            let lookup = rsd_get_service_info(tunnel.handshake, "com.apple.amfi.lockdown.shim.remote", &service)
            if let lookup { idevice_error_free(lookup) }
            if lookup == nil, let service {
                let port = service.pointee.port
                rsd_free_service(service)
                var stream: OpaquePointer?
                try check(adapter_connect(tunnel.adapter, port, &stream), step: "Connect to AMFI")
                let checkin = try framed(["Label": "SideStore", "ProtocolVersion": "2", "Request": "RSDCheckin"])
                try send([checkin, request], over: stream)
                return
            }
        }
        try sendOverLockdown(request, inputs)
    }

    private func sendOverLockdown(_ request: [UInt8], _ inputs: Inputs) throws {
        let tunnel = Tunnel()
        try openProvider(inputs, into: tunnel)
        var client: OpaquePointer?
        try check(lockdownd_connect(tunnel.provider, &client), step: "Connect to lockdown")
        defer { lockdownd_client_free(client) }
        var pairingFile: OpaquePointer?
        try check(idevice_provider_get_pairing_file(tunnel.provider, &pairingFile), step: "Read pairing file")
        defer { idevice_pairing_file_free(pairingFile) }
        try check(lockdownd_start_session(client, pairingFile), step: "Start lockdown session")
        var port: UInt16 = 0
        var ssl = false
        try check(lockdownd_start_service(client, "com.apple.amfi.lockdown", &port, &ssl), step: "Start AMFI")

        var device: OpaquePointer?
        try withAddress(inputs.ip, port: port) { address, length in
            try check(idevice_new_tcp_socket(address, length, "SideStore", &device), step: "Connect to AMFI")
        }
        if ssl, let error = idevice_start_session(device, pairingFile, false) {
            idevice_free(device)
            try check(error, step: "Secure AMFI connection")
        }
        var stream: OpaquePointer?
        try check(idevice_to_stream(device, &stream), step: "Open AMFI stream")
        try send([request], over: stream)
    }
    #endif
}
