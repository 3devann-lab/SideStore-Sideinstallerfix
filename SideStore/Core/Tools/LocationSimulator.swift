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
    private var dtx: OpaquePointer?
    private var provider: OpaquePointer?
    private var dtxMessageID: UInt32 = 0
    private let locationChannel: UInt32 = 1
    #endif

    private init() {}

    func set(latitude: Double, longitude: Double) async throws {
        #if canImport(IDevice)
        try await prepareDevice()
        let (proto, content, ip) = try await connectionInputs()
        try await worker.run {
            self.lastInputs = (content, ip)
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
        SideloadStats.shared.record(.location)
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
        let inputs = try? await connectionInputs()
        try await worker.run {
            defer {
                self.teardown()
                self.isActive = false
            }
            if self.dtx != nil {
                try self.sendDTX(selector: "stopLocationSimulation", arguments: [], channel: self.locationChannel)
            } else if let inputs, !self.usesRSD {
                try self.sendLockdownLocation(nil, content: inputs.1, ip: inputs.2)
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
        guard usesRSD else { return }
        if dtx != nil { return }
        do {
            try openTunnel(proto: proto, content: content, ip: ip)
            try openInstruments()
        } catch {
            teardown()
            throw error
        }
    }

    private func openTunnel(proto: PairingProtocol, content: String, ip: String) throws {
        let bytes = Array(content.utf8)
        if proto == .rppairing {
            var pairingFile: OpaquePointer?
            try check(rp_pairing_file_from_bytes(bytes, UInt(bytes.count), &pairingFile), step: "Read pairing file")
            defer { rp_pairing_file_free(pairingFile) }
            try withAddress(ip, port: AppConstants.Minimuxer.remotePairingPort) { address, length in
                try check(tunnel_create_rppairing_with_options(address, length, "SideStore", pairingFile, false, nil, nil, &adapter, &handshake),
                          step: "Open tunnel")
            }
            return
        }
        try openProvider(content: content, ip: ip)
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

    private func openProvider(content: String, ip: String) throws {
        if provider != nil { return }
        let bytes = Array(content.utf8)
        var pairingFile: OpaquePointer?
        try check(idevice_pairing_file_from_bytes(bytes, UInt(bytes.count), &pairingFile), step: "Read pairing file")
        try withAddress(ip, port: 62078) { address, _ in
            try check(idevice_tcp_provider_new(address, pairingFile, "SideStore", &provider), step: "Connect to lockdown")
        }
    }

    private func openInstruments() throws {
        var service: UnsafeMutablePointer<CRsdService>?
        try check(rsd_get_service_info(handshake, "com.apple.instruments.dtservicehub", &service), step: "Find instruments service")
        guard let service else { throw LocationSimulatorError.ffi("Find instruments service", "not found") }
        let port = service.pointee.port
        rsd_free_service(service)

        var stream: OpaquePointer?
        try check(adapter_connect(adapter, port, &stream), step: "Connect to instruments")
        try check(debug_proxy_new(stream, &dtx), step: "Open instruments stream")
        dtxMessageID = 0

        let identifier = try archive("com.apple.instruments.server.services.LocationSimulation" as NSString)
        try sendDTX(selector: "_requestChannelWithCode:identifier:",
                    arguments: [.int32(locationChannel), .object(identifier)], channel: 0)
    }

    private enum DTXArgument {
        case int32(UInt32)
        case object(Data)
    }

    private func archive(_ object: Any) throws -> Data {
        try NSKeyedArchiver.archivedData(withRootObject: object, requiringSecureCoding: false)
    }

    private func appendLE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    private func sendDTX(selector: String, arguments: [DTXArgument], channel: UInt32) throws {
        guard let dtx else { throw LocationSimulatorError.ffi("Send", "instruments stream is closed") }

        var items = Data()
        for argument in arguments {
            appendLE(UInt32(0x0A), to: &items)
            switch argument {
            case .int32(let value):
                appendLE(UInt32(3), to: &items)
                appendLE(value, to: &items)
            case .object(let data):
                appendLE(UInt32(2), to: &items)
                appendLE(UInt32(data.count), to: &items)
                items.append(data)
            }
        }
        var aux = Data()
        if !items.isEmpty {
            appendLE(UInt64(0x1F0), to: &aux)
            appendLE(UInt64(items.count), to: &aux)
            aux.append(items)
        }
        let selectorData = try archive(selector as NSString)

        var payloadHeader = Data()
        appendLE(UInt32(0x2 | 0x1000), to: &payloadHeader)
        appendLE(UInt32(aux.count), to: &payloadHeader)
        appendLE(UInt64(aux.count + selectorData.count), to: &payloadHeader)

        dtxMessageID += 1
        var message = Data()
        appendLE(UInt32(0x1F3D_5B79), to: &message)
        appendLE(UInt32(32), to: &message)
        appendLE(UInt16(0), to: &message)
        appendLE(UInt16(1), to: &message)
        appendLE(UInt32(payloadHeader.count + aux.count + selectorData.count), to: &message)
        appendLE(dtxMessageID, to: &message)
        appendLE(UInt32(0), to: &message)
        appendLE(channel, to: &message)
        appendLE(UInt32(1), to: &message)
        message.append(payloadHeader)
        message.append(aux)
        message.append(selectorData)

        let bytes = [UInt8](message)
        try check(debug_proxy_send_raw(dtx, bytes, UInt(bytes.count)), step: selector)
    }

    private func sendLockdownLocation(_ coordinate: (Double, Double)?, content: String, ip: String) throws {
        try openProvider(content: content, ip: ip)
        var client: OpaquePointer?
        try check(lockdownd_connect(provider, &client), step: "Connect to lockdown")
        defer { lockdownd_client_free(client) }
        var pairingFile: OpaquePointer?
        try check(idevice_provider_get_pairing_file(provider, &pairingFile), step: "Read pairing file")
        defer { idevice_pairing_file_free(pairingFile) }
        try check(lockdownd_start_session(client, pairingFile), step: "Start lockdown session")
        var port: UInt16 = 0
        var ssl = false
        try check(lockdownd_start_service(client, "com.apple.dt.simulatelocation", &port, &ssl), step: "Start location service")

        var device: OpaquePointer?
        try withAddress(ip, port: port) { address, length in
            try check(idevice_new_tcp_socket(address, length, "SideStore", &device), step: "Connect to location service")
        }
        if ssl {
            if let error = idevice_start_session(device, pairingFile, false) {
                idevice_free(device)
                try check(error, step: "Secure location service")
            }
        }
        var stream: OpaquePointer?
        try check(idevice_to_stream(device, &stream), step: "Open location stream")
        var raw: OpaquePointer?
        try check(debug_proxy_new(stream, &raw), step: "Open location stream")
        defer { debug_proxy_free(raw) }

        var packet = Data()
        func appendBE(_ value: UInt32) { withUnsafeBytes(of: value.bigEndian) { packet.append(contentsOf: $0) } }
        if let coordinate {
            appendBE(0)
            for text in [String(coordinate.0), String(coordinate.1)] {
                let utf8 = Array(text.utf8)
                appendBE(UInt32(utf8.count))
                packet.append(contentsOf: utf8)
            }
        } else {
            appendBE(1)
        }
        let bytes = [UInt8](packet)
        try check(debug_proxy_send_raw(raw, bytes, UInt(bytes.count)), step: "Set location")
    }

    private var lastInputs: (String, String)?

    private func send(latitude: Double, longitude: Double) throws {
        if dtx != nil {
            try sendDTX(selector: "simulateLocationWithLatitude:longitude:",
                        arguments: [.object(try archive(NSNumber(value: latitude))), .object(try archive(NSNumber(value: longitude)))],
                        channel: locationChannel)
        } else if let inputs = lastInputs {
            try sendLockdownLocation((latitude, longitude), content: inputs.0, ip: inputs.1)
        }
    }

    private func teardown() {
        if let dtx { debug_proxy_free(dtx) }
        if let handshake { rsd_handshake_free(handshake) }
        if let adapter { adapter_free(adapter) }
        if let provider { idevice_provider_free(provider) }
        dtx = nil
        handshake = nil
        adapter = nil
        provider = nil
    }
    #else
    private func teardown() {}
    #endif
}

#if !canImport(IDevice)
#warning("IDevice module is not importable from the app target; location simulation is disabled")
#endif
