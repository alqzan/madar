import Foundation
import CryptoKit
import Darwin

/// Backup format v3: names and keys for one deduplicated, encrypted object in the backup pool.
public enum BackupObjectNaming {
    /// Lowercase hex of HMAC-SHA256(K_name, utf8(sha256Hex) || 0x00 || UInt64 BE size), K_name = HKDF(master, info "madar.backup.v3.name").
    public static func name(master: SymmetricKey, sha256Hex: String, size: Int) -> String {
        var message = Data(sha256Hex.utf8)
        message.append(0)
        message.append(BackupObjectEnvelope.bigEndian(UInt64(bitPattern: Int64(size)), bytes: 8))
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: master, salt: Data(), info: Data("madar.backup.v3.name".utf8), outputByteCount: 32)
        return BackupObjectEnvelope.hex(HMAC<SHA256>.authenticationCode(for: message, using: key))
    }

    /// First 8 bytes of HMAC-SHA256(K_keyid, "keyid"), K_keyid = HKDF(master, info "madar.backup.v3.keyid").
    public static func keyIDBytes(master: SymmetricKey) -> Data {
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: master, salt: Data(), info: Data("madar.backup.v3.keyid".utf8), outputByteCount: 32)
        return Data(HMAC<SHA256>.authenticationCode(for: Data("keyid".utf8), using: key).prefix(8))
    }

    /// 16 lowercase hex characters.
    public static func keyID(master: SymmetricKey) -> String { BackupObjectEnvelope.hex(keyIDBytes(master: master)) }

    public static func poolRelativePath(keyID: String, name: String) -> String {
        "Pool-\(keyID)/\(name.prefix(2))/\(name).madarobj"
    }
}

/// Envelope layout, integers big-endian, fixed header of 36 bytes:
///   0..<8    magic "MADAROBJ"
///   8..<12   UInt32 version = 3
///   12..<20  keyID (8 bytes, `BackupObjectNaming.keyIDBytes`)
///   20..<28  UInt64 plaintext length
///   28..<32  UInt32 chunk size (1...64 MiB, 1 MiB by default)
///   32..<36  noncePrefix (4 random bytes)
/// Then, per chunk i: ciphertext (the chunk's plaintext length) followed by a 16-byte GCM tag.
/// Chunk nonce = noncePrefix || UInt64 BE i. Object key = HKDF(master, salt: utf8(name), info "madar.backup.v3.obj").
/// AAD of chunk i = SHA256(header) || UInt64 BE i || UInt8 (1 for the last chunk, else 0).
public enum BackupObjectEnvelope {
    public static let magic = Array("MADAROBJ".utf8)
    public static let version: UInt32 = 3
    public static let headerLength = 36
    public static let tagLength = 16
    public static let defaultChunkSize = 1 << 20
    public static let maximumChunkSize = 64 << 20

    public static func chunkCount(plaintextLength: Int, chunkSize: Int) -> Int {
        max(1, (plaintextLength + chunkSize - 1) / chunkSize)
    }

    public static func encryptedLength(forPlaintext length: Int, chunkSize: Int) -> Int {
        headerLength + length + tagLength * chunkCount(plaintextLength: length, chunkSize: chunkSize)
    }

    struct Header {
        let bytes: Data
        let plaintextLength: Int
        let chunkSize: Int
        let noncePrefix: Data
    }

    static func header(keyID: Data, plaintextLength: Int, chunkSize: Int, noncePrefix: Data) -> Data {
        var out = Data(magic)
        out.append(bigEndian(UInt64(version), bytes: 4))
        out.append(keyID)
        out.append(bigEndian(UInt64(plaintextLength), bytes: 8))
        out.append(bigEndian(UInt64(chunkSize), bytes: 4))
        out.append(noncePrefix)
        return out
    }

    static func parse(_ bytes: Data, keyID expected: Data) throws -> Header {
        let b = [UInt8](bytes)
        guard b.count == headerLength, Array(b[0..<8]) == magic, readUInt(b, 8, 4) == UInt64(version),
              Array(b[12..<20]) == [UInt8](expected) else { throw DataError.invalidBackup }
        let length = readUInt(b, 20, 8)
        let chunk = readUInt(b, 28, 4)
        guard length <= UInt64(Int.max), chunk >= 1, chunk <= UInt64(maximumChunkSize) else { throw DataError.invalidBackup }
        return Header(bytes: Data(b), plaintextLength: Int(length), chunkSize: Int(chunk), noncePrefix: Data(b[32..<36]))
    }

    static func objectKey(master: SymmetricKey, name: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: master, salt: Data(name.utf8), info: Data("madar.backup.v3.obj".utf8), outputByteCount: 32)
    }

    static func nonce(prefix: Data, index: Int) throws -> AES.GCM.Nonce {
        try AES.GCM.Nonce(data: prefix + bigEndian(UInt64(index), bytes: 8))
    }

    static func aad(header digest: Data, index: Int, final: Bool) -> Data {
        digest + bigEndian(UInt64(index), bytes: 8) + Data([final ? 1 : 0])
    }

    static func checkParameters(size: Int, chunkSize: Int) throws {
        guard size >= 0, (1...maximumChunkSize).contains(chunkSize) else { throw DataError.invalidBackup }
    }

    /// Shared sealing core. `read(n)` returns up to n bytes (empty at end); `write` receives the envelope in order.
    static func seal(size: Int, master: SymmetricKey, sha256Hex: String, chunkSize: Int,
                     read: (Int) throws -> Data, write: (Data) throws -> Void) throws {
        let name = BackupObjectNaming.name(master: master, sha256Hex: sha256Hex, size: size)
        let key = objectKey(master: master, name: name)
        let prefix = Data((0..<4).map { _ in UInt8.random(in: .min ... .max) })
        let headerBytes = header(keyID: BackupObjectNaming.keyIDBytes(master: master), plaintextLength: size, chunkSize: chunkSize, noncePrefix: prefix)
        let digest = Data(SHA256.hash(data: headerBytes))
        try write(headerBytes)
        let count = chunkCount(plaintextLength: size, chunkSize: chunkSize)
        var hasher = SHA256()
        for index in 0..<count {
            let wanted = min(chunkSize, size - index * chunkSize)
            let plain = try readFully(wanted, read)
            guard plain.count == wanted else { throw DataError.invalidBackup }
            hasher.update(data: plain)
            let box = try AES.GCM.seal(plain, using: key, nonce: nonce(prefix: prefix, index: index),
                                       authenticating: aad(header: digest, index: index, final: index == count - 1))
            try write(box.ciphertext + box.tag)
        }
        guard try read(1).isEmpty, hex(hasher.finalize()) == sha256Hex else { throw DataError.invalidBackup }
    }

    /// Reads until `count` bytes or end of input.
    static func readFully(_ count: Int, _ read: (Int) throws -> Data) rethrows -> Data {
        var out = Data()
        while out.count < count {
            let part = try read(count - out.count)
            if part.isEmpty { break }
            out.append(part)
        }
        return out
    }

    static func createProtectedFile(at url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw DataError.invalidBackup }
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
    }

    static func flush(_ handle: FileHandle) throws {
        let fd = handle.fileDescriptor
        if fcntl(fd, F_FULLFSYNC) == -1, fsync(fd) != 0 { throw DataError.invalidBackup }
    }

    static func atomicReplace(_ partial: URL, with destination: URL) throws {
        guard Darwin.rename(partial.path, destination.path) == 0 else { throw DataError.invalidBackup }
    }

    static func readUInt(_ b: [UInt8], _ offset: Int, _ count: Int) -> UInt64 {
        b[offset..<offset + count].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }

    static func bigEndian(_ value: UInt64, bytes: Int) -> Data {
        Data((0..<bytes).reversed().map { UInt8(truncatingIfNeeded: value >> UInt64($0 * 8)) })
    }

    static func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}

/// Streams one plaintext file into an envelope. Memory stays at one chunk.
public enum BackupObjectWriter {
    /// Verifies the bytes read equal `size` and their SHA-256 equals `sha256Hex`; on any failure nothing is left at `destination`.
    public static func encrypt(source: URL, to destination: URL, master: SymmetricKey, sha256Hex: String, size: Int,
                               chunkSize: Int = BackupObjectEnvelope.defaultChunkSize) throws {
        try BackupObjectEnvelope.checkParameters(size: size, chunkSize: chunkSize)
        let fm = FileManager.default
        let partial = destination.appendingPathExtension("partial")
        try? fm.removeItem(at: partial)
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        var output: FileHandle?
        do {
            try BackupObjectEnvelope.createProtectedFile(at: partial)
            let handle = try FileHandle(forWritingTo: partial)
            output = handle
            try BackupObjectEnvelope.seal(size: size, master: master, sha256Hex: sha256Hex, chunkSize: chunkSize,
                                          read: { try input.read(upToCount: $0) ?? Data() },
                                          write: { try handle.write(contentsOf: $0) })
            try BackupObjectEnvelope.flush(handle)
            try handle.close()
            try BackupObjectEnvelope.atomicReplace(partial, with: destination)
        } catch {
            try? output?.close()
            try? fm.removeItem(at: partial)
            throw error
        }
    }

    /// Small in-memory payloads, same format.
    public static func encrypt(data: Data, master: SymmetricKey, chunkSize: Int = BackupObjectEnvelope.defaultChunkSize) throws -> Data {
        try BackupObjectEnvelope.checkParameters(size: data.count, chunkSize: chunkSize)
        let sha = BackupObjectEnvelope.hex(SHA256.hash(data: data))
        var offset = 0
        var out = Data()
        try BackupObjectEnvelope.seal(size: data.count, master: master, sha256Hex: sha, chunkSize: chunkSize,
            read: { wanted in
                let start = data.startIndex + offset
                let end = min(data.endIndex, start + wanted)
                offset += end - start
                return data.subdata(in: start..<end)
            },
            write: { out.append($0) })
        return out
    }
}

/// Streams an envelope back out. Every chunk is authenticated before its plaintext is used.
public enum BackupObjectReader {
    /// Writes verified plaintext to `destination` through a `.partial` file that is renamed only after every check passes.
    public static func decrypt(from source: URL, to destination: URL, master: SymmetricKey, expectedName: String,
                               expectedSha256Hex: String? = nil, expectedSize: Int? = nil) throws {
        let fm = FileManager.default
        let partial = destination.appendingPathExtension("partial")
        try? fm.removeItem(at: partial)
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        var output: FileHandle?
        do {
            try BackupObjectEnvelope.createProtectedFile(at: partial)
            let handle = try FileHandle(forWritingTo: partial)
            output = handle
            let header = try openHeader(input, master: master)
            guard expectedSize == nil || expectedSize == header.plaintextLength else { throw DataError.invalidBackup }
            var hasher = SHA256()
            try stream(input, header: header, master: master, name: expectedName) { chunk in
                try handle.write(contentsOf: chunk)
                hasher.update(data: chunk)
            }
            if let expectedSha256Hex, BackupObjectEnvelope.hex(hasher.finalize()) != expectedSha256Hex {
                throw DataError.invalidBackup
            }
            try BackupObjectEnvelope.flush(handle)
            try handle.close()
            try BackupObjectEnvelope.atomicReplace(partial, with: destination)
        } catch {
            try? output?.close()
            try? fm.removeItem(at: partial)
            throw error
        }
    }

    /// Authenticates every chunk and discards the plaintext.
    public static func verify(source: URL, master: SymmetricKey, expectedName: String) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let header = try openHeader(input, master: master)
        try stream(input, header: header, master: master, name: expectedName) { _ in }
    }

    /// Returns the plaintext of an object whose declared length is at most `maxBytes`.
    public static func readSmall(source: URL, master: SymmetricKey, expectedName: String, maxBytes: Int) throws -> Data {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let header = try openHeader(input, master: master)
        guard header.plaintextLength <= maxBytes else { throw DataError.invalidBackup }
        var out = Data()
        try stream(input, header: header, master: master, name: expectedName) { out.append($0) }
        return out
    }

    /// Reads and checks the header against the file length, without touching chunks.
    static func openHeader(_ input: FileHandle, master: SymmetricKey) throws -> BackupObjectEnvelope.Header {
        guard let fileLength = Int(exactly: try input.seekToEnd()) else { throw DataError.invalidBackup }
        try input.seek(toOffset: 0)
        let headerBytes = try BackupObjectEnvelope.readFully(BackupObjectEnvelope.headerLength) { try input.read(upToCount: $0) ?? Data() }
        let header = try BackupObjectEnvelope.parse(headerBytes, keyID: BackupObjectNaming.keyIDBytes(master: master))
        guard header.plaintextLength <= fileLength,
              BackupObjectEnvelope.encryptedLength(forPlaintext: header.plaintextLength, chunkSize: header.chunkSize) == fileLength
        else { throw DataError.invalidBackup }
        return header
    }

    static func stream(_ input: FileHandle, header: BackupObjectEnvelope.Header, master: SymmetricKey, name: String,
                       body: (Data) throws -> Void) throws {
        let key = BackupObjectEnvelope.objectKey(master: master, name: name)
        let digest = Data(SHA256.hash(data: header.bytes))
        let count = BackupObjectEnvelope.chunkCount(plaintextLength: header.plaintextLength, chunkSize: header.chunkSize)
        let tagLength = BackupObjectEnvelope.tagLength
        for index in 0..<count {
            let plainLength = min(header.chunkSize, header.plaintextLength - index * header.chunkSize)
            let sealed = try BackupObjectEnvelope.readFully(plainLength + tagLength) { try input.read(upToCount: $0) ?? Data() }
            guard sealed.count == plainLength + tagLength else { throw DataError.invalidBackup }
            let box = try AES.GCM.SealedBox(nonce: BackupObjectEnvelope.nonce(prefix: header.noncePrefix, index: index),
                                            ciphertext: sealed.prefix(plainLength), tag: sealed.suffix(tagLength))
            let plain: Data
            do {
                plain = try AES.GCM.open(box, using: key,
                                         authenticating: BackupObjectEnvelope.aad(header: digest, index: index, final: index == count - 1))
            } catch {
                throw DataError.invalidBackup
            }
            try body(plain)
        }
        let extra = try BackupObjectEnvelope.readFully(1) { try input.read(upToCount: $0) ?? Data() }
        guard extra.isEmpty else { throw DataError.invalidBackup }
    }
}
