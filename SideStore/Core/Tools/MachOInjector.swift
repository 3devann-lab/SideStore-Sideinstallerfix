//
//  MachOInjector.swift
//  SideStore
//

import Foundation

enum MachOInjectorError: LocalizedError {
    case notMachO(String)
    case noArm64(String)
    case noSpace(String)
    case missingExecutable

    var errorDescription: String? {
        switch self {
        case .notMachO(let name): return String(format: NSLocalizedString("%@ is not a Mach-O binary.", comment: ""), name)
        case .noArm64(let name): return String(format: NSLocalizedString("%@ has no arm64 code.", comment: ""), name)
        case .noSpace(let name): return String(format: NSLocalizedString("%@ has no free space for another load command.", comment: ""), name)
        case .missingExecutable: return NSLocalizedString("The app's main executable couldn't be found.", comment: "")
        }
    }
}

struct InjectionReport {
    var injected: [String] = []
    var skipped: [String] = []
    var needsSubstrate: [String] = []
}

enum MachOInjector {
    static let lcLoadDylib: UInt32 = 0xC
    static let lcLoadWeakDylib: UInt32 = 0x8000_0018
    static let lcReexportDylib: UInt32 = 0x8000_001F
    static let lcRpath: UInt32 = 0x8000_001C
    static let lcSegment64: UInt32 = 0x19
    static let substrateRPath = "@rpath/CydiaSubstrate.framework/CydiaSubstrate"
    static let frameworksRPath = "@executable_path/Frameworks"

    static func inject(_ items: [URL], into appURL: URL) throws -> InjectionReport {
        let fm = FileManager.default
        guard let info = NSDictionary(contentsOf: appURL.appendingPathComponent("Info.plist")) as? [String: Any],
              let executableName = info["CFBundleExecutable"] as? String else {
            throw MachOInjectorError.missingExecutable
        }
        let executable = appURL.appendingPathComponent(executableName)
        guard fm.fileExists(atPath: executable.path) else { throw MachOInjectorError.missingExecutable }

        let frameworks = appURL.appendingPathComponent("Frameworks", isDirectory: true)
        try fm.createDirectory(at: frameworks, withIntermediateDirectories: true)

        var binaries: [(URL, String)] = []
        for item in items {
            let ext = item.pathExtension.lowercased()
            if ext == "deb" {
                let extracted = try DebExtractor.extractInjectables(from: item)
                for url in extracted { binaries.append(contentsOf: try copyIntoFrameworks(url, frameworks: frameworks)) }
            } else {
                binaries.append(contentsOf: try copyIntoFrameworks(item, frameworks: frameworks))
            }
        }

        var report = InjectionReport()
        var main = try Data(contentsOf: executable)
        try addCommand(rpath: frameworksRPath, to: &main, name: executableName)

        for (binary, loadPath) in binaries {
            var data = try Data(contentsOf: binary)
            if try rewriteSubstrate(in: &data, name: binary.lastPathComponent) {
                try data.write(to: binary, options: .atomic)
                if !fm.fileExists(atPath: frameworks.appendingPathComponent("CydiaSubstrate.framework").path) {
                    report.needsSubstrate.append(binary.lastPathComponent)
                }
            }
            if loadPath.contains("CydiaSubstrate.framework") {
                report.skipped.append(binary.lastPathComponent)
                continue
            }
            if try addCommand(dylib: loadPath, to: &main, name: executableName) {
                report.injected.append(binary.lastPathComponent)
            } else {
                report.skipped.append(binary.lastPathComponent)
            }
        }
        try main.write(to: executable, options: .atomic)
        return report
    }

    private static func copyIntoFrameworks(_ item: URL, frameworks: URL) throws -> [(URL, String)] {
        let fm = FileManager.default
        let ext = item.pathExtension.lowercased()
        let destination = frameworks.appendingPathComponent(item.lastPathComponent)
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.copyItem(at: item, to: destination)

        if ext == "framework" {
            let plist = NSDictionary(contentsOf: destination.appendingPathComponent("Info.plist")) as? [String: Any]
            let binaryName = plist?["CFBundleExecutable"] as? String ?? destination.deletingPathExtension().lastPathComponent
            let binary = destination.appendingPathComponent(binaryName)
            try? fm.removeItem(at: destination.appendingPathComponent("_CodeSignature"))
            return [(binary, "@rpath/\(destination.lastPathComponent)/\(binaryName)")]
        }
        return [(destination, "@rpath/\(destination.lastPathComponent)")]
    }

    // MARK: Mach-O

    private struct Slice {
        let offset: Int
        let size: Int
    }

    private static func u32(_ data: Data, _ offset: Int) -> UInt32 {
        data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
    }

    private static func u32be(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(bigEndian: u32(data, offset))
    }

    private static func put32(_ value: UInt32, _ data: inout Data, _ offset: Int) {
        withUnsafeBytes(of: value.littleEndian) { bytes in
            data.replaceSubrange(offset..<offset + 4, with: bytes)
        }
    }

    private static func slices(in data: Data, name: String) throws -> [Slice] {
        guard data.count >= 32 else { throw MachOInjectorError.notMachO(name) }
        let magic = u32be(data, 0)
        if magic == 0xCAFE_BABE || magic == 0xCAFE_BABF {
            let is64 = magic == 0xCAFE_BABF
            let count = Int(u32be(data, 4))
            var result: [Slice] = []
            for index in 0..<count {
                let base = 8 + index * (is64 ? 32 : 20)
                let cpuType = u32be(data, base)
                let offset: Int
                let size: Int
                if is64 {
                    offset = Int(data.withUnsafeBytes { UInt64(bigEndian: $0.loadUnaligned(fromByteOffset: base + 8, as: UInt64.self)) })
                    size = Int(data.withUnsafeBytes { UInt64(bigEndian: $0.loadUnaligned(fromByteOffset: base + 16, as: UInt64.self)) })
                } else {
                    offset = Int(u32be(data, base + 8))
                    size = Int(u32be(data, base + 12))
                }
                if cpuType == 0x0100_000C { result.append(Slice(offset: offset, size: size)) }
            }
            guard !result.isEmpty else { throw MachOInjectorError.noArm64(name) }
            return result
        }
        guard u32(data, 0) == 0xFEED_FACF else { throw MachOInjectorError.notMachO(name) }
        guard u32(data, 4) == 0x0100_000C else { throw MachOInjectorError.noArm64(name) }
        return [Slice(offset: 0, size: data.count)]
    }

    private static func loadCommands(_ data: Data, _ slice: Slice) -> [(offset: Int, cmd: UInt32, size: Int)] {
        let ncmds = Int(u32(data, slice.offset + 16))
        var cursor = slice.offset + 32
        var result: [(Int, UInt32, Int)] = []
        for _ in 0..<ncmds {
            guard cursor + 8 <= data.count else { break }
            let cmd = u32(data, cursor)
            let size = Int(u32(data, cursor + 4))
            guard size >= 8 else { break }
            result.append((cursor, cmd, size))
            cursor += size
        }
        return result
    }

    private static func string(_ data: Data, at offset: Int, limit: Int) -> String {
        let end = min(offset + limit, data.count)
        guard offset < end else { return "" }
        let bytes = data[offset..<end].prefix { $0 != 0 }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func firstSectionOffset(_ data: Data, _ slice: Slice) -> Int {
        var lowest = slice.size
        for command in loadCommands(data, slice) where command.cmd == lcSegment64 {
            let nsects = Int(u32(data, command.offset + 64))
            for index in 0..<nsects {
                let section = command.offset + 72 + index * 80
                let fileOffset = Int(u32(data, section + 48))
                let size = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: section + 40, as: UInt64.self) }
                if fileOffset > 0 && size > 0 { lowest = min(lowest, fileOffset) }
            }
        }
        return lowest
    }

    private static func pathCommands(_ data: Data, _ slice: Slice) -> [(offset: Int, cmd: UInt32, size: Int, path: String)] {
        loadCommands(data, slice).compactMap { command in
            switch command.cmd {
            case lcLoadDylib, lcLoadWeakDylib, lcReexportDylib:
                let nameOffset = Int(u32(data, command.offset + 8))
                return (command.offset, command.cmd, command.size, string(data, at: command.offset + nameOffset, limit: command.size - nameOffset))
            case lcRpath:
                let nameOffset = Int(u32(data, command.offset + 8))
                return (command.offset, command.cmd, command.size, string(data, at: command.offset + nameOffset, limit: command.size - nameOffset))
            default:
                return nil
            }
        }
    }

    private static func append(command: Data, to data: inout Data, slice: Slice, name: String) throws {
        let ncmds = u32(data, slice.offset + 16)
        let sizeofcmds = Int(u32(data, slice.offset + 20))
        let insertAt = slice.offset + 32 + sizeofcmds
        let limit = slice.offset + firstSectionOffset(data, slice)
        guard insertAt + command.count <= limit,
              data[insertAt..<insertAt + command.count].allSatisfy({ $0 == 0 }) else {
            throw MachOInjectorError.noSpace(name)
        }
        data.replaceSubrange(insertAt..<insertAt + command.count, with: command)
        put32(ncmds + 1, &data, slice.offset + 16)
        put32(UInt32(sizeofcmds + command.count), &data, slice.offset + 20)
    }

    private static func commandData(cmd: UInt32, headerSize: Int, extra: [UInt32], path: String) -> Data {
        let pathBytes = Array(path.utf8) + [0]
        let size = (headerSize + pathBytes.count + 7) & ~7
        var data = Data(count: size)
        put32(cmd, &data, 0)
        put32(UInt32(size), &data, 4)
        put32(UInt32(headerSize), &data, 8)
        for (index, value) in extra.enumerated() { put32(value, &data, 12 + index * 4) }
        data.replaceSubrange(headerSize..<headerSize + pathBytes.count, with: pathBytes)
        return data
    }

    @discardableResult
    static func addCommand(dylib path: String, to data: inout Data, name: String) throws -> Bool {
        var added = false
        for slice in try slices(in: data, name: name) {
            if pathCommands(data, slice).contains(where: { $0.cmd != lcRpath && $0.path == path }) { continue }
            let command = commandData(cmd: lcLoadDylib, headerSize: 24, extra: [2, 0x1_0000, 0x1_0000], path: path)
            try append(command: command, to: &data, slice: slice, name: name)
            added = true
        }
        return added
    }

    static func addCommand(rpath path: String, to data: inout Data, name: String) throws {
        for slice in try slices(in: data, name: name) {
            if pathCommands(data, slice).contains(where: { $0.cmd == lcRpath && $0.path == path }) { continue }
            let command = commandData(cmd: lcRpath, headerSize: 12, extra: [], path: path)
            try append(command: command, to: &data, slice: slice, name: name)
        }
    }

    static func rewriteSubstrate(in data: inout Data, name: String) throws -> Bool {
        var changed = false
        for slice in try slices(in: data, name: name) {
            for command in pathCommands(data, slice) where command.cmd != lcRpath {
                let lower = command.path.lowercased()
                guard lower.contains("cydiasubstrate") || lower.contains("libsubstrate") || lower.contains("ellekit") || lower.contains("libsubstitute") else { continue }
                guard command.path != substrateRPath else { continue }
                let nameOffset = Int(u32(data, command.offset + 8))
                let room = command.size - nameOffset
                let bytes = Array(substrateRPath.utf8)
                guard bytes.count < room else { continue }
                var padded = bytes
                padded.append(contentsOf: [UInt8](repeating: 0, count: room - bytes.count))
                data.replaceSubrange(command.offset + nameOffset..<command.offset + command.size, with: padded)
                changed = true
            }
        }
        return changed
    }

    static func linkedLibraries(of url: URL) -> [String] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let slice = try? slices(in: data, name: url.lastPathComponent).first else { return [] }
        return pathCommands(data, slice).filter { $0.cmd != lcRpath }.map(\.path)
    }
}
