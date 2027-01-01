import Foundation
import CommonCrypto

enum SteamCryptoError: Error {
    case badKey
    case decryptFailed
    case decompressFailed
    case checksumMismatch
}

enum SteamCrypto {
    /// AES-ECB 无填充解密（Steam 数据块前 16 字节的 IV 就是用它解开的）
    static func aesECBDecrypt(_ data: Data, key: Data) -> Data? {
        guard key.count == kCCKeySizeAES256 || key.count == kCCKeySizeAES128 || key.count == kCCKeySizeAES192 else { return nil }
        let capacity = data.count + kCCBlockSizeAES128
        var out = Data(count: capacity)
        var moved = 0
        let status = out.withUnsafeMutableBytes { outPtr -> CCCryptorStatus in
            data.withUnsafeBytes { inPtr in
                key.withUnsafeBytes { keyPtr in
                    CCCrypt(CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionECBMode),
                            keyPtr.baseAddress, key.count,
                            nil,
                            inPtr.baseAddress, data.count,
                            outPtr.baseAddress, capacity,
                            &moved)
                }
            }
        }
        guard status == CCCryptorStatus(kCCSuccess) else { return nil }
        out.count = moved
        return out
    }

    /// AES-CBC PKCS7 去填充解密
    static func aesCBCDecryptPKCS7(_ data: Data, key: Data, iv: Data) -> Data? {
        guard data.count >= 16, data.count % 16 == 0, iv.count == 16 else { return nil }
        let capacity = data.count + kCCBlockSizeAES128
        var out = Data(count: capacity)
        var moved = 0
        let status = out.withUnsafeMutableBytes { outPtr -> CCCryptorStatus in
            data.withUnsafeBytes { inPtr in
                key.withUnsafeBytes { keyPtr in
                    iv.withUnsafeBytes { ivPtr in
                        CCCrypt(CCOperation(kCCDecrypt),
                                CCAlgorithm(kCCAlgorithmAES),
                                CCOptions(kCCOptionPKCS7Padding),
                                keyPtr.baseAddress, key.count,
                                ivPtr.baseAddress,
                                inPtr.baseAddress, data.count,
                                outPtr.baseAddress, capacity,
                                &moved)
                    }
                }
            }
        }
        guard status == CCCryptorStatus(kCCSuccess) else { return nil }
        out.count = moved
        return out
    }

    static func inflate(_ data: Data, expectedSize: Int, windowBits: Int32) -> Data? {
        guard expectedSize > 0 else { return Data() }
        var out = Data(count: expectedSize)
        let written: Int64 = out.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { inPtr in
                guard let o = outPtr.baseAddress, let i = inPtr.baseAddress else { return -1 }
                return qm_zlib_inflate(i.assumingMemoryBound(to: UInt8.self),
                                       data.count,
                                       o.assumingMemoryBound(to: UInt8.self),
                                       expectedSize,
                                       Int32(windowBits))
            }
        }
        guard written >= 0 else { return nil }
        out.count = Int(written)
        return out
    }

    static func zstdDecompress(_ payload: Data, expectedSize: Int) -> Data? {
        guard expectedSize > 0 else { return Data() }
        var out = Data(count: expectedSize)
        let written: Int64 = out.withUnsafeMutableBytes { outPtr in
            payload.withUnsafeBytes { inPtr in
                guard let o = outPtr.baseAddress, let i = inPtr.baseAddress else { return -1 }
                return qm_zstd_decompress(o.assumingMemoryBound(to: UInt8.self),
                                          expectedSize,
                                          i.assumingMemoryBound(to: UInt8.self),
                                          payload.count)
            }
        }
        guard written >= 0 else { return nil }
        out.count = Int(written)
        return out
    }

    static func lzmaDecode(props: Data, stream: Data, expectedSize: Int) -> Data? {
        guard props.count == 5, expectedSize > 0 else { return nil }
        var out = Data(count: expectedSize)
        let ok: Int32 = out.withUnsafeMutableBytes { outPtr in
            stream.withUnsafeBytes { inPtr in
                props.withUnsafeBytes { propPtr in
                    guard let o = outPtr.baseAddress, let i = inPtr.baseAddress, let p = propPtr.baseAddress else { return 0 }
                    return qm_lzma_decode(p.assumingMemoryBound(to: UInt8.self),
                                          i.assumingMemoryBound(to: UInt8.self),
                                          stream.count,
                                          o.assumingMemoryBound(to: UInt8.self),
                                          expectedSize)
                }
            }
        }
        guard ok == 1 else { return nil }
        return out
    }

    /// 完整复刻 JavaSteam DepotChunk.process：
    /// 1) 前 16 字节 ECB 解密得 IV → 2) 剩余字节 AES-256-CBC PKCS7 解密 → 3) VSZa / VZa / PKZip 解压 → 4) 长度与 Adler32(种子0) 校验
    static func processChunk(compressed data: Data, uncompressedLength: Int, crc: UInt32, depotKey: Data) throws -> Data {
        guard depotKey.count == 32, data.count >= 16, uncompressedLength > 0 else { throw SteamCryptoError.badKey }
        guard let iv = aesECBDecrypt(data.subdata(in: 0..<16), key: depotKey), iv.count == 16 else {
            throw SteamCryptoError.decryptFailed
        }
        guard let plain = aesCBCDecryptPKCS7(data.subdata(in: 16..<data.count), key: depotKey, iv: iv),
              plain.count >= 16 else {
            throw SteamCryptoError.decryptFailed
        }

        let out: Data
        let m0 = plain[plain.startIndex]
        let m1 = plain[plain.startIndex + 1]
        let m2 = plain[plain.startIndex + 2]
        let m3 = plain[plain.startIndex + 3]

        if m0 == 0x56 && m1 == 0x53 && m2 == 0x5A && m3 == 0x61 { // "VSZa" Zstd
            guard plain.count > 23 else { throw SteamCryptoError.decompressFailed }
            let frame = plain.subdata(in: (plain.startIndex + 8)..<(plain.startIndex + plain.count - 15))
            guard let decompressed = zstdDecompress(frame, expectedSize: uncompressedLength) else {
                throw SteamCryptoError.decompressFailed
            }
            out = decompressed
        } else if m0 == 0x56 && m1 == 0x5A && m2 == 0x61 { // "VZa" LZMA
            guard plain.count > 22 else { throw SteamCryptoError.decompressFailed }
            let props = plain.subdata(in: (plain.startIndex + 7)..<(plain.startIndex + 12))
            let stream = plain.subdata(in: (plain.startIndex + 12)..<(plain.startIndex + plain.count - 10))
            guard let decompressed = lzmaDecode(props: props, stream: stream, expectedSize: uncompressedLength) else {
                throw SteamCryptoError.decompressFailed
            }
            out = decompressed
        } else if m0 == 0x50 && m1 == 0x4B && m2 == 0x03 && m3 == 0x04 { // "PK\x03\x04" Zip
            guard plain.count >= 30 else { throw SteamCryptoError.decompressFailed }
            let method = UInt16(plain[plain.startIndex + 8]) | (UInt16(plain[plain.startIndex + 9]) << 8)
            let fnLen = Int(UInt16(plain[plain.startIndex + 26]) | (UInt16(plain[plain.startIndex + 27]) << 8))
            let extraLen = Int(UInt16(plain[plain.startIndex + 28]) | (UInt16(plain[plain.startIndex + 29]) << 8))
            let dataStart = plain.startIndex + 30 + fnLen + extraLen
            guard dataStart <= plain.endIndex else { throw SteamCryptoError.decompressFailed }
            if method == 0 {
                out = plain.subdata(in: dataStart..<(dataStart + min(uncompressedLength, plain.endIndex - dataStart)))
            } else {
                let body = plain.subdata(in: dataStart..<plain.endIndex)
                guard let decompressed = inflate(body, expectedSize: uncompressedLength, windowBits: -15),
                      decompressed.count == uncompressedLength else {
                    throw SteamCryptoError.decompressFailed
                }
                out = decompressed
            }
        } else {
            throw SteamCryptoError.decompressFailed
        }

        guard out.count == uncompressedLength else { throw SteamCryptoError.checksumMismatch }
        let adler: UInt32 = out.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return 0 }
            return UInt32(truncatingIfNeeded: qm_adler32_0(base.assumingMemoryBound(to: UInt8.self), out.count))
        }
        guard adler == crc else { throw SteamCryptoError.checksumMismatch }
        return out
    }
}
