//
//  DebExtractor.swift
//  SideStore
//

import Foundation
import Compression

enum DebExtractorError: LocalizedError {
    case notDeb
    case noData
    case unsupported(String)
    case corrupt
    case nothingToInject

    var errorDescription: String? {
        switch self {
        case .notDeb: return NSLocalizedString("This file is not a .deb package.", comment: "")
        case .noData: return NSLocalizedString("The .deb has no data archive.", comment: "")
        case .unsupported(let kind): return String(format: NSLocalizedString("%@ compressed .deb files aren't supported. Extract the .dylib on a computer and inject that instead.", comment: ""), kind)
        case .corrupt: return NSLocalizedString("The .deb couldn't be read.", comment: "")
        case .nothingToInject: return NSLocalizedString("The .deb has no .dylib or .framework to inject.", comment: "")
        }
    }
}

enum DebExtractor {
    static func extractInjectables(from debURL: URL) throws -> [URL] {
        let deb = try Data(contentsOf: debURL)
        let (memberName, member) = try dataMember(in: deb)
        let tar: Data
        switch true {
        case memberName.hasSuffix(".tar"): tar = member
        case memberName.hasSuffix(".gz"): tar = try inflateGzip(member)
        case memberName.hasSuffix(".xz"): tar = try decompress(member, algorithm: COMPRESSION_LZMA)
        case memberName.hasSuffix(".zst"): throw DebExtractorError.unsupported("Zstandard")
        case memberName.hasSuffix(".lzma"): throw DebExtractorError.unsupported("LZMA")
        case memberName.hasSuffix(".bz2"): throw DebExtractorError.unsupported("bzip2")
        default: throw DebExtractorError.unsupported(memberName)
        }

        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("DebExtract", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try untar(tar, to: output)

        var results: [URL] = []
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: output, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        for case let url as URL in enumerator {
            let ext = url.pathExtension.lowercased()
            let path = url.path
            if ext == "framework" {
                if url.lastPathComponent != "CydiaSubstrate.framework" || path.contains("/Library/Frameworks/") {
                    results.append(url)
                }
                enumerator.skipDescendants()
            } else if ext == "dylib" && (path.contains("/DynamicLibraries/") || path.contains("/TweakInject/")) {
                results.append(url)
            }
        }
        guard !results.isEmpty else { throw DebExtractorError.nothingToInject }
        return results
    }

    private static func dataMember(in deb: Data) throws -> (String, Data) {
        guard deb.count > 8, String(decoding: deb.prefix(8), as: UTF8.self) == "!<arch>\n" else { throw DebExtractorError.notDeb }
        var cursor = 8
        while cursor + 60 <= deb.count {
            let header = deb[cursor..<cursor + 60]
            let name = String(decoding: header.prefix(16), as: UTF8.self)
                .trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let sizeText = String(decoding: header.dropFirst(48).prefix(10), as: UTF8.self).trimmingCharacters(in: .whitespaces)
            guard let size = Int(sizeText) else { throw DebExtractorError.corrupt }
            let start = cursor + 60
            guard start + size <= deb.count else { throw DebExtractorError.corrupt }
            if name.hasPrefix("data.tar") {
                return (name, deb.subdata(in: start..<start + size))
            }
            cursor = start + size + (size % 2)
        }
        throw DebExtractorError.noData
    }

    private static func inflateGzip(_ data: Data) throws -> Data {
        guard data.count > 18, data[data.startIndex] == 0x1F, data[data.startIndex + 1] == 0x8B else { throw DebExtractorError.corrupt }
        let flags = data[data.startIndex + 3]
        var cursor = data.startIndex + 10
        if flags & 0x04 != 0 {
            let length = Int(data[cursor]) | (Int(data[cursor + 1]) << 8)
            cursor += 2 + length
        }
        if flags & 0x08 != 0 { while cursor < data.endIndex && data[cursor] != 0 { cursor += 1 }; cursor += 1 }
        if flags & 0x10 != 0 { while cursor < data.endIndex && data[cursor] != 0 { cursor += 1 }; cursor += 1 }
        if flags & 0x02 != 0 { cursor += 2 }
        guard cursor < data.endIndex - 8 else { throw DebExtractorError.corrupt }
        return try decompress(data.subdata(in: cursor..<data.endIndex - 8), algorithm: COMPRESSION_ZLIB)
    }

    private static func decompress(_ input: Data, algorithm: compression_algorithm) throws -> Data {
        let bufferSize = 1 << 16
        let destination = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { destination.deallocate() }
        let streamPointer = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { streamPointer.deallocate() }
        guard compression_stream_init(streamPointer, COMPRESSION_STREAM_DECODE, algorithm) == COMPRESSION_STATUS_OK else {
            throw DebExtractorError.corrupt
        }
        defer { compression_stream_destroy(streamPointer) }

        var output = Data()
        try input.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { throw DebExtractorError.corrupt }
            streamPointer.pointee.src_ptr = base
            streamPointer.pointee.src_size = input.count
            streamPointer.pointee.dst_ptr = destination
            streamPointer.pointee.dst_size = bufferSize
            while true {
                let status = compression_stream_process(streamPointer, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = bufferSize - streamPointer.pointee.dst_size
                if produced > 0 { output.append(destination, count: produced) }
                streamPointer.pointee.dst_ptr = destination
                streamPointer.pointee.dst_size = bufferSize
                if status == COMPRESSION_STATUS_END { break }
                guard status == COMPRESSION_STATUS_OK else { throw DebExtractorError.corrupt }
            }
        }
        return output
    }

    private static func octal(_ data: Data, _ range: Range<Int>) -> Int {
        let text = String(decoding: data[range].prefix { $0 != 0 }, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        return Int(text, radix: 8) ?? 0
    }

    private static func untar(_ tar: Data, to output: URL) throws {
        let fm = FileManager.default
        var cursor = 0
        var longName: String?
        while cursor + 512 <= tar.count {
            let header = tar.subdata(in: cursor..<cursor + 512)
            if header.allSatisfy({ $0 == 0 }) { break }
            var name = String(decoding: header[0..<100].prefix { $0 != 0 }, as: UTF8.self)
            let prefix = String(decoding: header[345..<500].prefix { $0 != 0 }, as: UTF8.self)
            if !prefix.isEmpty && header[257..<262] == Data("ustar".utf8) { name = prefix + "/" + name }
            let size = octal(header, 124..<136)
            let type = header[156]
            let start = cursor + 512
            guard start + size <= tar.count else { throw DebExtractorError.corrupt }
            let body = tar.subdata(in: start..<start + size)
            cursor = start + ((size + 511) / 512) * 512

            if type == UInt8(ascii: "L") {
                longName = String(decoding: body.prefix { $0 != 0 }, as: UTF8.self)
                continue
            }
            if let long = longName { name = long; longName = nil }

            let clean = name.split(separator: "/").filter { $0 != "." && $0 != ".." }.joined(separator: "/")
            guard !clean.isEmpty else { continue }
            let target = output.appendingPathComponent(clean)
            switch type {
            case UInt8(ascii: "5"):
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
            case UInt8(ascii: "0"), 0:
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try body.write(to: target)
            case UInt8(ascii: "2"):
                let link = String(decoding: header[157..<257].prefix { $0 != 0 }, as: UTF8.self)
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.createSymbolicLink(atPath: target.path, withDestinationPath: link)
            default:
                continue
            }
        }
    }
}
