import Foundation

/// 极简 Protobuf wire 编码器：只编码我们显式写入的字段（proto2 语义），未知字段由对端处理。
struct ProtoWriter {
    private(set) var data = Data()

    static func varintData(_ value: UInt64) -> Data {
        var v = value
        var out = Data()
        while v >= 0x80 {
            out.append(UInt8(truncatingIfNeeded: (v & 0x7F) | 0x80))
            v >>= 7
        }
        out.append(UInt8(truncatingIfNeeded: v))
        return out
    }

    private mutating func appendTag(_ field: Int, wire: Int) {
        data.append(Self.varintData(UInt64((field << 3) | wire)))
    }

    mutating func addVarint(_ field: Int, _ value: UInt64, force: Bool = false) {
        if value == 0 && !force { return }
        appendTag(field, wire: 0)
        data.append(Self.varintData(value))
    }

    mutating func addInt32(_ field: Int, _ value: Int32, force: Bool = false) {
        if value == 0 && !force { return }
        appendTag(field, wire: 0)
        // int32 负数在 proto 里按 64 位补码编码
        let raw = value < 0 ? UInt64(bitPattern: Int64(value)) : UInt64(value)
        data.append(Self.varintData(raw))
    }

    mutating func addBool(_ field: Int, _ value: Bool, force: Bool = false) {
        addVarint(field, value ? 1 : 0, force: force)
    }

    mutating func addFixed32(_ field: Int, _ value: UInt32) {
        appendTag(field, wire: 5)
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    mutating func addFloat(_ field: Int, _ value: Float) {
        addFixed32(field, value.bitPattern)
    }

    mutating func addFixed64(_ field: Int, _ value: UInt64) {
        appendTag(field, wire: 1)
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    mutating func addBytes(_ field: Int, _ bytes: Data, force: Bool = false) {
        if bytes.isEmpty && !force { return }
        appendTag(field, wire: 2)
        data.append(Self.varintData(UInt64(bytes.count)))
        data.append(bytes)
    }

    mutating func addString(_ field: Int, _ text: String) {
        addBytes(field, Data(text.utf8))
    }

    mutating func addMessage(_ field: Int, _ body: Data) {
        addBytes(field, body, force: true)
    }
}

enum ProtoValue {
    case varint(UInt64)
    case fixed32(UInt32)
    case fixed64(UInt64)
    case bytes(Data)
}

typealias ProtoFields = [Int: [ProtoValue]]

final class ProtoDecoder {
    let data: Data
    private var pos: Int

    init(_ data: Data) {
        self.data = data
        self.pos = data.startIndex
    }

    var hasMore: Bool { pos < data.endIndex }

    func readVarint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while shift < 64 {
            guard pos < data.endIndex else { throw ProtoError.truncated }
            let b = data[pos]
            pos += 1
            result |= UInt64(b & 0x7F) << shift
            if (b & 0x80) == 0 { return result }
            shift += 7
        }
        throw ProtoError.malformed
    }

    func readFixed32() throws -> UInt32 {
        guard pos + 4 <= data.endIndex else { throw ProtoError.truncated }
        let v = UInt32(data[pos]) | (UInt32(data[pos + 1]) << 8) | (UInt32(data[pos + 2]) << 16) | (UInt32(data[pos + 3]) << 24)
        pos += 4
        return v
    }

    func readFixed64() throws -> UInt64 {
        guard pos + 8 <= data.endIndex else { throw ProtoError.truncated }
        var v: UInt64 = 0
        for i in 0..<8 {
            v |= UInt64(data[pos + i]) << (8 * i)
        }
        pos += 8
        return v
    }

    func readBytes(_ count: Int) throws -> Data {
        guard count >= 0, pos + count <= data.endIndex else { throw ProtoError.truncated }
        let sub = data.subdata(in: pos..<(pos + count))
        pos += count
        return sub
    }

    func decodeAll() -> ProtoFields {
        var fields: ProtoFields = [:]
        while hasMore {
            do {
                let tag = try readVarint()
                let field = Int(tag >> 3)
                let wire = Int(tag & 7)
                guard field > 0 else { break }
                let value: ProtoValue
                switch wire {
                case 0: value = .varint(try readVarint())
                case 1: value = .fixed64(try readFixed64())
                case 2: value = .bytes(try readBytes(Int(try readVarint())))
                case 5: value = .fixed32(try readFixed32())
                default:
                    return fields // 遇到不支持的 wire type 安全终止
                }
                fields[field, default: []].append(value)
            } catch {
                break
            }
        }
        return fields
    }
}

enum ProtoError: Error {
    case truncated
    case malformed
}

extension Dictionary where Key == Int, Value == [ProtoValue] {
    func uint(_ field: Int, default def: UInt64 = 0) -> UInt64 {
        guard let last = self[field]?.last else { return def }
        switch last {
        case .varint(let v): return v
        case .fixed32(let v): return UInt64(v)
        case .fixed64(let v): return v
        case .bytes: return def
        }
    }

    func int32(_ field: Int, default def: Int32 = 0) -> Int32 {
        let u = uint(field)
        if u == 0 && self[field] == nil { return def }
        return Int32(truncatingIfNeeded: u)
    }

    func fixed32(_ field: Int, default def: UInt32 = 0) -> UInt32 {
        guard let last = self[field]?.last else { return def }
        switch last {
        case .fixed32(let v): return v
        case .varint(let v): return UInt32(truncatingIfNeeded: v)
        default: return def
        }
    }

    func string(_ field: Int) -> String {
        guard let last = self[field]?.last, case .bytes(let d) = last else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }

    func bytes(_ field: Int) -> Data {
        guard let last = self[field]?.last, case .bytes(let d) = last else { return Data() }
        return d
    }

    func repeatedBytes(_ field: Int) -> [Data] {
        (self[field] ?? []).compactMap { if case .bytes(let d) = $0 { return d } else { return nil } }
    }

    func message(_ field: Int) -> ProtoFields? {
        guard let d = bytesOptional(field) else { return nil }
        return ProtoDecoder(d).decodeAll()
    }

    func repeatedMessages(_ field: Int) -> [ProtoFields] {
        repeatedBytes(field).map { ProtoDecoder($0).decodeAll() }
    }

    func bytesOptional(_ field: Int) -> Data? {
        guard let last = self[field]?.last, case .bytes(let d) = last else { return nil }
        return d
    }

    /// 兼容 proto2 unpacked 与 proto3 packed 两种 repeated 整数编码
    func repeatedUInts(_ field: Int) -> [UInt64] {
        var result: [UInt64] = []
        for value in self[field] ?? [] {
            switch value {
            case .varint(let v): result.append(v)
            case .fixed32(let v): result.append(UInt64(v))
            case .fixed64(let v): result.append(v)
            case .bytes(let data):
                let dec = ProtoDecoder(data)
                while dec.hasMore {
                    if let v = try? dec.readVarint() { result.append(v) } else { break }
                }
            }
        }
        return result
    }
}

/// 底层字节读取小工具
func readUInt32LE(_ data: Data, at offset: Int) -> UInt32? {
    guard offset >= 0, offset + 4 <= data.count else { return nil }
    let i = data.startIndex + offset
    return UInt32(data[i]) | (UInt32(data[i + 1]) << 8) | (UInt32(data[i + 2]) << 16) | (UInt32(data[i + 3]) << 24)
}

func appendUInt32LE(_ value: UInt32, to data: inout Data) {
    data.append(UInt8(truncatingIfNeeded: value & 0xFF))
    data.append(UInt8(truncatingIfNeeded: (value >> 8) & 0xFF))
    data.append(UInt8(truncatingIfNeeded: (value >> 16) & 0xFF))
    data.append(UInt8(truncatingIfNeeded: (value >> 24) & 0xFF))
}
