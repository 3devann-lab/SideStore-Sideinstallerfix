//
//  JITLauncher.swift
//  SideStore
//

import Foundation
import Darwin
import Minimuxer
import MinimuxerCommon
#if canImport(IDevice)
import IDevice
#endif

enum JITLaunchError: LocalizedError {
    case unavailable
    case noPairingFile
    case noEndpoint
    case ffi(String, String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return NSLocalizedString("This build of SideStore can't launch apps with JIT.", comment: "")
        case .noPairingFile:
            return NSLocalizedString("Import or make a pairing file first.", comment: "")
        case .noEndpoint:
            return NSLocalizedString("No device address yet. Turn on the SideStore tunnel in WireGuard and try again.", comment: "")
        case .ffi(let step, let message):
            return String(format: NSLocalizedString("%@ failed: %@", comment: ""), step, message)
        }
    }
}

struct JITLaunchOptions {
    var removeMemoryLimit = false
    var arguments: [String] = []
    var environment: [String] = []
}

struct JITLaunchResult {
    let pid: UInt64
    let usedFallback: Bool
}

final class JITLauncher: @unchecked Sendable {
    static let shared = JITLauncher()

    private let worker = PinnedWorker(name: "SideStore.JIT")

    private init() {}

    func launch(bundleID: String, name: String, options: JITLaunchOptions = JITLaunchOptions()) async throws -> JITLaunchResult {
        #if canImport(IDevice)
        try await ensureMinimuxerReady()
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 17 else {
            try await safeDebugApp(bundleID)
            record(bundleID: bundleID, name: name)
            return JITLaunchResult(pid: 0, usedFallback: true)
        }
        let mounted = (try? await minimuxer.core.isDDIMounted()) ?? false
        if !mounted {
            try await minimuxer.core.mountDDI(docsPath: ddiMountPath)
        }
        let inputs = try await Self.inputs()
        let pid = try await worker.run { try self.launchAndAttach(bundleID: bundleID, options: options, inputs: inputs) }
        record(bundleID: bundleID, name: name)
        return JITLaunchResult(pid: pid, usedFallback: false)
        #else
        throw JITLaunchError.unavailable
        #endif
    }

    private func record(bundleID: String, name: String) {
        SideloadStats.shared.record(.jit(bundleID: bundleID, name: name))
        JITHistory.add(bundleID: bundleID, name: name)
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
                throw JITLaunchError.noPairingFile
            }
            guard let ip = endpoint() else { throw JITLaunchError.noEndpoint }
            return Inputs(proto: proto, content: content, ip: ip)
        }
    }

    #if canImport(IDevice)
    private func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, step: String) throws {
        guard let error else { return }
        let message = error.pointee.message.map { String(cString: $0) } ?? "code \(error.pointee.code)"
        idevice_error_free(error)
        throw JITLaunchError.ffi(step, message)
    }

    private func withAddress<R>(_ ip: String, port: UInt16, _ body: (UnsafePointer<idevice_sockaddr>, socklen_t) throws -> R) throws -> R {
        if ip.contains(":") {
            var address = sockaddr_in6()
            address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            address.sin6_family = sa_family_t(AF_INET6)
            address.sin6_port = port.bigEndian
            guard inet_pton(AF_INET6, ip, &address.sin6_addr) == 1 else { throw JITLaunchError.noEndpoint }
            return try withUnsafePointer(to: &address) {
                try $0.withMemoryRebound(to: idevice_sockaddr.self, capacity: 1) { try body($0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
            }
        }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard inet_pton(AF_INET, ip, &address.sin_addr) == 1 else { throw JITLaunchError.noEndpoint }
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

    private func openRSD(_ inputs: Inputs) throws -> Tunnel {
        let tunnel = Tunnel()
        let bytes = Array(inputs.content.utf8)
        if inputs.proto == .rppairing {
            var pairingFile: OpaquePointer?
            try check(rp_pairing_file_from_bytes(bytes, UInt(bytes.count), &pairingFile), step: "Read pairing file")
            defer { rp_pairing_file_free(pairingFile) }
            try withAddress(inputs.ip, port: AppConstants.Minimuxer.remotePairingPort) { address, length in
                try check(tunnel_create_rppairing_with_options(address, length, "SideStore", pairingFile, false, nil, nil, &tunnel.adapter, &tunnel.handshake),
                          step: "Open tunnel")
            }
            return tunnel
        }
        var pairingFile: OpaquePointer?
        try check(idevice_pairing_file_from_bytes(bytes, UInt(bytes.count), &pairingFile), step: "Read pairing file")
        try withAddress(inputs.ip, port: 62078) { address, _ in
            try check(idevice_tcp_provider_new(address, pairingFile, "SideStore", &tunnel.provider), step: "Connect to lockdown")
        }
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

    private func withCStrings<R>(_ strings: [String], _ body: (UnsafePointer<UnsafePointer<CChar>?>?, UInt) throws -> R) rethrows -> R {
        guard !strings.isEmpty else { return try body(nil, 0) }
        var pointers: [UnsafePointer<CChar>?] = strings.map { UnsafePointer(strdup($0)) }
        defer { pointers.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
        pointers.append(nil)
        return try pointers.withUnsafeBufferPointer { try body($0.baseAddress, UInt(strings.count)) }
    }

    private func send(_ name: String, over proxy: OpaquePointer?) throws -> String? {
        guard let command = debugserver_command_new(name, nil, 0) else {
            throw JITLaunchError.ffi("Debug command", name)
        }
        defer { debugserver_command_free(command) }
        var response: UnsafeMutablePointer<CChar>?
        try check(debug_proxy_send_command(proxy, command, &response), step: "Debugger \(name.prefix(7))")
        guard let response else { return nil }
        defer { free(response) }
        return String(cString: response)
    }

    private func launchAndAttach(bundleID: String, options: JITLaunchOptions, inputs: Inputs) throws -> UInt64 {
        let tunnel = try openRSD(inputs)
        defer { withExtendedLifetime(tunnel) {} }

        var server: OpaquePointer?
        try check(remote_server_connect_rsd(tunnel.adapter, tunnel.handshake, &server), step: "Connect to instruments")
        defer { remote_server_free(server) }
        var control: OpaquePointer?
        try check(process_control_new(server, &control), step: "Open process control")
        defer { process_control_free(control) }

        var pid: UInt64 = 0
        try withCStrings(options.environment) { env, envCount in
            try withCStrings(options.arguments) { args, argCount in
                try check(process_control_launch_app(control, bundleID, env, envCount, args, argCount, true, true, &pid), step: "Launch app")
            }
        }
        guard pid > 0 else { throw JITLaunchError.ffi("Launch app", "no process ID") }

        if options.removeMemoryLimit {
            if let error = process_control_disable_memory_limit(control, pid) {
                idevice_error_free(error)
            }
        }

        var proxy: OpaquePointer?
        try check(debug_proxy_connect_rsd(tunnel.adapter, tunnel.handshake, &proxy), step: "Connect to debugger")
        defer { debug_proxy_free(proxy) }
        let attach = try send("vAttach;" + String(pid, radix: 16), over: proxy)
        if let attach, attach.hasPrefix("E") {
            throw JITLaunchError.ffi(NSLocalizedString("Attach debugger", comment: ""), attach)
        }
        _ = try send("D", over: proxy)
        return pid
    }
    #endif
}

struct JITHistoryEntry: Codable, Identifiable, Hashable {
    var id: String { bundleID }
    let bundleID: String
    let name: String
    let date: Date
}

enum JITHistory {
    private static let key = "jitHistory"

    static var entries: [JITHistoryEntry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([JITHistoryEntry].self, from: data) else { return [] }
        return list
    }

    static func add(bundleID: String, name: String) {
        var list = entries.filter { $0.bundleID != bundleID }
        list.insert(JITHistoryEntry(bundleID: bundleID, name: name, date: Date()), at: 0)
        if let data = try? JSONEncoder().encode(Array(list.prefix(12))) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
