//
//  LocationSimulator.swift
//  SideStore
//

import Foundation
import Darwin
import Minimuxer
import MinimuxerCommon
#if canImport(IDevice)
import IDevice
#endif

enum LocationSimulatorError: LocalizedError {
    case unavailable
    case noPairingFile
    case noEndpoint
    case ffi(String, String)
    case ddi(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return NSLocalizedString("Location simulation isn't included in this build of SideStore.", comment: "")
        case .noPairingFile:
            return NSLocalizedString("Import a pairing file first.", comment: "")
        case .noEndpoint:
            return NSLocalizedString("No device address yet. Turn on the SideStore tunnel in WireGuard and try again.", comment: "")
        case .ffi(let step, let message):
            return String(format: NSLocalizedString("%@ failed: %@", comment: ""), step, message)
        case .ddi(let message):
            return String(format: NSLocalizedString("The Developer Disk Image couldn't be mounted: %@", comment: ""), message)
        }
    }
}

final class PinnedWorker: @unchecked Sendable {
    private let condition = NSCondition()
    private var jobs: [() -> Void] = []

    init(name: String) {
        let thread = Thread { [self] in
            while true {
                condition.lock()
                while jobs.isEmpty { condition.wait() }
                let job = jobs.removeFirst()
                condition.unlock()
                job()
            }
        }
        thread.name = name
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    func run<T>(_ body: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            condition.lock()
            jobs.append { continuation.resume(with: Result { try body() }) }
            condition.signal()
            condition.unlock()
        }
    }
}

final class LocationSimulator: @unchecked Sendable {
    static let shared = LocationSimulator()

    static var isAvailable: Bool {
        #if canImport(IDevice)
        return true
        #else
        return false
        #endif
    }

    private let worker = PinnedWorker(name: "SideStore.LocationSimulator")
    private(set) var isActive = false
    private var startedAudio = false

    #if canImport(IDevice)
    private var adapter: OpaquePointer?
    private var handshake: OpaquePointer?
    private var server: OpaquePointer?
    private var simulation: OpaquePointer?
    private var provider: OpaquePointer?
    private var lockdownSimulation: OpaquePointer?
    #endif

    private init() {}

    func set(latitude: Double, longitude: Double) async throws {
        #if canImport(IDevice)
        try await prepareDevice()
        let (proto, content, ip) = try await connectionInputs()
        try await worker.run {
            try self.ensureSession(proto: proto, content: content, ip: ip)
            do {
                try self.send(latitude: latitude, longitude: longitude)
            } catch {
                self.teardown()
                try self.ensureSession(proto: proto, content: content, ip: ip)
                try self.send(latitude: latitude, longitude: longitude)
            }
            self.isActive = true
        }
        await MainActor.run {
            if !BackgroundAudioService.shared.isRunning {
                self.startedAudio = BackgroundAudioService.shared.start()
            }
        }
        #else
        throw LocationSimulatorError.unavailable
        #endif
    }

    func clear() async throws {
        #if canImport(IDevice)
        try await worker.run {
            defer {
                self.teardown()
                self.isActive = false
            }
            if let simulation = self.simulation {
                try self.check(location_simulation_clear(simulation), step: "Clear location")
            } else if let lockdownSimulation = self.lockdownSimulation {
                try self.check(lockdown_location_simulation_clear(lockdownSimulation), step: "Clear location")
            }
        }
        await MainActor.run {
            if self.startedAudio {
                BackgroundAudioService.shared.stop()
                self.startedAudio = false
            }
        }
        #else
        throw LocationSimulatorError.unavailable
        #endif
    }

    private func prepareDevice() async throws {
        try await ensureMinimuxerReady()
        let mounted = (try? await minimuxer.core.isDDIMounted()) ?? false
        guard !mounted else { return }
        do {
            try await minimuxer.core.mountDDI(docsPath: ddiMountPath)
        } catch {
            throw LocationSimulatorError.ddi(error.localizedDescription)
        }
    }

    @MainActor
    private func endpoint() -> String? {
        let config = ConnectionConfig.shared
        if config.useLocalVPN {
            return [config.overrideTunnelPeerIp, config.tunnelPeerIp ?? ""]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
        }
        let remote = config.remoteServerIp.trimmingCharacters(in: .whitespacesAndNewlines)
        return remote.isEmpty ? nil : remote
    }

    private func connectionInputs() async throws -> (PairingProtocol, String, String) {
        try await MainActor.run {
            let proto = minimuxerPairingProtocol()
            let manager = PairingFileManager.shared
            guard let content = manager.fetchPairingFile(for: proto) ?? manager.fetchPairingFile() else {
                throw LocationSimulatorError.noPairingFile
            }
            guard let ip = self.endpoint() else { throw LocationSimulatorError.noEndpoint }
            return (proto, content, ip)
        }
    }

    #if canImport(IDevice)
    private func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, step: String) throws {
        guard let error else { return }
        let message = error.pointee.message.map { String(cString: $0) } ?? "code \(error.pointee.code)"
        idevice_error_free(error)
        throw LocationSimulatorError.ffi(step, message)
    }

    private func withAddress<R>(_ ip: String, port: UInt16, _ body: (UnsafePointer<idevice_sockaddr>, socklen_t) throws -> R) throws -> R {
        if ip.contains(":") {
            var address = sockaddr_in6()
            address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            address.sin6_family = sa_family_t(AF_INET6)
            address.sin6_port = port.bigEndian
            guard inet_pton(AF_INET6, ip, &address.sin6_addr) == 1 else { throw LocationSimulatorError.noEndpoint }
            return try withUnsafePointer(to: &address) {
                try $0.withMemoryRebound(to: idevice_sockaddr.self, capacity: 1) { try body($0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
            }
        }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard inet_pton(AF_INET, ip, &address.sin_addr) == 1 else { throw LocationSimulatorError.noEndpoint }
        return try withUnsafePointer(to: &address) {
            try $0.withMemoryRebound(to: idevice_sockaddr.self, capacity: 1) { try body($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
    }

    private var usesRSD: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 17
    }

    private func ensureSession(proto: PairingProtocol, content: String, ip: String) throws {
        if simulation != nil || lockdownSimulation != nil { return }
        do {
            try openSession(proto: proto, content: content, ip: ip)
        } catch {
            teardown()
            throw error
        }
    }

    private func openSession(proto: PairingProtocol, content: String, ip: String) throws {
        let bytes = Array(content.utf8)

        if proto == .rppairing {
            var pairingFile: OpaquePointer?
            try check(rp_pairing_file_from_bytes(bytes, UInt(bytes.count), &pairingFile), step: "Read pairing file")
            defer { rp_pairing_file_free(pairingFile) }
            try withAddress(ip, port: AppConstants.Minimuxer.remotePairingPort) { address, length in
                try check(tunnel_create_rppairing_with_options(address, length, "SideStore", pairingFile, false, nil, nil, &adapter, &handshake),
                          step: "Open tunnel")
            }
        } else {
            var pairingFile: OpaquePointer?
            try check(idevice_pairing_file_from_bytes(bytes, UInt(bytes.count), &pairingFile), step: "Read pairing file")
            try withAddress(ip, port: 62078) { address, _ in
                try check(idevice_tcp_provider_new(address, pairingFile, "SideStore", &provider), step: "Connect to lockdown")
            }
            if !usesRSD {
                try check(lockdown_location_simulation_connect(provider, &lockdownSimulation), step: "Start location service")
                return
            }
            var proxy: OpaquePointer?
            try check(core_device_proxy_connect(provider, &proxy), step: "Start CoreDevice proxy")
            var rsdPort: UInt16 = 0
            if let error = core_device_proxy_get_server_rsd_port(proxy, &rsdPort) {
                core_device_proxy_free(proxy)
                try check(error, step: "Find RSD port")
            }
            try check(core_device_proxy_create_tcp_adapter(proxy, &adapter), step: "Create tunnel adapter")
            var stream: OpaquePointer?
            try check(adapter_connect(adapter, rsdPort, &stream), step: "Connect to RSD")
            try check(rsd_handshake_new(stream, &handshake), step: "RSD handshake")
        }

        try check(remote_server_connect_rsd(adapter, handshake, &server), step: "Start instruments service")
        try check(location_simulation_new(server, &simulation), step: "Start location service")
    }

    private func send(latitude: Double, longitude: Double) throws {
        if let simulation {
            try check(location_simulation_set(simulation, latitude, longitude), step: "Set location")
        } else if let lockdownSimulation {
            try check(lockdown_location_simulation_set(lockdownSimulation, String(latitude), String(longitude)), step: "Set location")
        }
    }

    private func teardown() {
        if let simulation { location_simulation_free(simulation) }
        if let server { remote_server_free(server) }
        if let handshake { rsd_handshake_free(handshake) }
        if let adapter { adapter_free(adapter) }
        if let lockdownSimulation { lockdown_location_simulation_free(lockdownSimulation) }
        if let provider { idevice_provider_free(provider) }
        simulation = nil
        server = nil
        handshake = nil
        adapter = nil
        lockdownSimulation = nil
        provider = nil
    }
    #else
    private func teardown() {}
    #endif
}

#if !canImport(IDevice)
#warning("IDevice module is not importable from the app target; location simulation is disabled")
#endif
