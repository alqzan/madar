import Foundation
import Testing
import CryptoKit
@testable import MadarData

/// Backup v3 object envelope. Expected lengths come from the layout (36-byte header, plaintext, 16-byte tag per chunk);
/// expected names come from the naming formula, recomputed here with CryptoKit rather than through the code under test.
private let master = SymmetricKey(data: Data(repeating: 7, count: 32))
private let otherMaster = SymmetricKey(data: Data(repeating: 8, count: 32))

private func bytes(_ count: Int, seed: Int = 1) -> Data {
    Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ seed &+ ($0 >> 8)) })
}

private func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

private func expectedLength(_ plaintext: Int, chunk: Int) -> Int {
    let chunks = plaintext == 0 ? 1 : (plaintext + chunk - 1) / chunk
    return 36 + plaintext + 16 * chunks
}

private func scratch() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("object-envelope-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func fileSize(_ url: URL) throws -> Int {
    try (FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? -1
}

private struct Sealed {
    let dir: URL
    let plain: Data
    let sha: String
    let name: String
    let object: URL
    let restored: URL
}

private func sealObject(_ plain: Data, chunk: Int = 1024, key: SymmetricKey = master) throws -> Sealed {
    let dir = try scratch()
    let source = dir.appendingPathComponent("source.bin")
    try plain.write(to: source)
    let sha = sha256Hex(plain)
    let object = dir.appendingPathComponent("pool/object.madarobj")
    try BackupObjectWriter.encrypt(source: source, to: object, master: key, sha256Hex: sha, size: plain.count, chunkSize: chunk)
    return Sealed(dir: dir, plain: plain, sha: sha, name: BackupObjectNaming.name(master: key, sha256Hex: sha, size: plain.count),
                  object: object, restored: dir.appendingPathComponent("restored/out.bin"))
}

private func noLeftovers(_ url: URL) -> Bool {
    !FileManager.default.fileExists(atPath: url.path) && !FileManager.default.fileExists(atPath: url.path + ".partial")
}

private func writeTampered(_ s: Sealed, _ mutate: (inout Data) -> Void) throws -> URL {
    var data = try Data(contentsOf: s.object)
    mutate(&data)
    let url = s.dir.appendingPathComponent("tampered-\(UUID().uuidString).madarobj")
    try data.write(to: url)
    return url
}

private func expectRejected(_ s: Sealed, file: URL, key: SymmetricKey = master, name: String? = nil) {
    let out = s.dir.appendingPathComponent("rejected/out-\(UUID().uuidString).bin")
    #expect(throws: DataError.invalidBackup) {
        try BackupObjectReader.decrypt(from: file, to: out, master: key, expectedName: name ?? s.name)
    }
    #expect(noLeftovers(out))
    #expect(throws: DataError.invalidBackup) {
        try BackupObjectReader.verify(source: file, master: key, expectedName: name ?? s.name)
    }
}

private func streamedSHA(_ url: URL) throws -> (sha: String, count: Int) {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hasher = SHA256()
    var count = 0
    while let piece = try handle.read(upToCount: 1 << 20), !piece.isEmpty {
        hasher.update(data: piece)
        count += piece.count
    }
    return (hasher.finalize().map { String(format: "%02x", $0) }.joined(), count)
}

struct BackupObjectEnvelopeTests {
    @Test(arguments: [0, 1, 1023, 1024, 1025, 3079])
    func smallChunkRoundTripMatchesTheLayoutLength(size: Int) throws {
        let s = try sealObject(bytes(size), chunk: 1024)
        let length = try fileSize(s.object)
        #expect(length == expectedLength(size, chunk: 1024))
        try BackupObjectReader.decrypt(from: s.object, to: s.restored, master: master, expectedName: s.name,
                                       expectedSha256Hex: s.sha, expectedSize: size)
        #expect(try Data(contentsOf: s.restored) == s.plain)
        try BackupObjectReader.verify(source: s.object, master: master, expectedName: s.name)
    }

    @Test(arguments: [(1 << 20) - 1, 1 << 20, (1 << 20) + 1])
    func oneMiBBoundaryRoundTrip(size: Int) throws {
        let s = try sealObject(bytes(size), chunk: BackupObjectEnvelope.defaultChunkSize)
        #expect(try fileSize(s.object) == expectedLength(size, chunk: 1 << 20))
        try BackupObjectReader.decrypt(from: s.object, to: s.restored, master: master, expectedName: s.name,
                                       expectedSha256Hex: s.sha, expectedSize: size)
        #expect(try Data(contentsOf: s.restored) == s.plain)
    }

    @Test func tamperedCiphertextTagHeaderTruncationAndAppendAllFail() throws {
        let s = try sealObject(bytes(3079), chunk: 1024)
        let chunk = 1024 + 16
        let ciphertext = try writeTampered(s) { $0[36 + 5] ^= 0x01 }
        expectRejected(s, file: ciphertext)
        let tag = try writeTampered(s) { $0[36 + 1024 + 3] ^= 0x80 }
        expectRejected(s, file: tag)
        for offset in 0..<36 {
            let header = try writeTampered(s) { $0[offset] ^= 0x01 }
            expectRejected(s, file: header)
        }
        let zeroChunk = try writeTampered(s) { $0.replaceSubrange(28..<32, with: [0, 0, 0, 0]) }
        expectRejected(s, file: zeroChunk)
        let hugeChunk = try writeTampered(s) { $0.replaceSubrange(28..<32, with: [4, 0, 0, 1]) }
        expectRejected(s, file: hugeChunk)
        let short = try writeTampered(s) { $0.removeLast() }
        expectRejected(s, file: short)
        let lastChunk = try writeTampered(s) { $0.removeLast(7 + 16) }
        expectRejected(s, file: lastChunk)
        let appended = try writeTampered(s) { $0.append(0) }
        expectRejected(s, file: appended)
        let swapped = try writeTampered(s) {
            let first = Data($0[36..<36 + chunk]), second = Data($0[36 + chunk..<36 + 2 * chunk])
            $0.replaceSubrange(36..<36 + 2 * chunk, with: second + first)
        }
        expectRejected(s, file: swapped)
    }

    @Test func aChunkFromAnotherObjectOfTheSameSizeFails() throws {
        let s = try sealObject(bytes(3079, seed: 1), chunk: 1024)
        let other = try sealObject(bytes(3079, seed: 2), chunk: 1024)
        let donor = try Data(contentsOf: other.object)
        let transplanted = try writeTampered(s) { $0.replaceSubrange(36..<36 + 1040, with: donor[36..<36 + 1040]) }
        expectRejected(s, file: transplanted)
    }

    @Test func wrongKeyWrongNameAndWrongDeclaredHashFail() throws {
        let s = try sealObject(bytes(3079), chunk: 1024)
        expectRejected(s, file: s.object, key: otherMaster)
        let otherName = BackupObjectNaming.name(master: master, sha256Hex: sha256Hex(bytes(2)), size: 3079)
        expectRejected(s, file: s.object, name: otherName)
        #expect(throws: DataError.invalidBackup) {
            try BackupObjectReader.decrypt(from: s.object, to: s.restored, master: master, expectedName: s.name,
                                           expectedSha256Hex: sha256Hex(bytes(3)))
        }
        #expect(throws: DataError.invalidBackup) {
            try BackupObjectReader.decrypt(from: s.object, to: s.restored, master: master, expectedName: s.name, expectedSize: 3078)
        }
        #expect(noLeftovers(s.restored))
    }

    @Test func encryptRejectsADeclaredHashOrSizeThatDoNotMatch() throws {
        let dir = try scratch()
        let plain = bytes(2500)
        let source = dir.appendingPathComponent("source.bin")
        try plain.write(to: source)
        let destination = dir.appendingPathComponent("pool/wrong-hash.madarobj")
        #expect(throws: DataError.invalidBackup) {
            try BackupObjectWriter.encrypt(source: source, to: destination, master: master, sha256Hex: sha256Hex(bytes(4)), size: 2500, chunkSize: 1024)
        }
        #expect(noLeftovers(destination))
        #expect(throws: DataError.invalidBackup) {
            try BackupObjectWriter.encrypt(source: source, to: destination, master: master, sha256Hex: sha256Hex(plain), size: 2501, chunkSize: 1024)
        }
        #expect(noLeftovers(destination))
    }

    @Test func namesAreDeterministicHexAndSeparateByKeyHashAndSize() throws {
        let sha = sha256Hex(bytes(100))
        let name = BackupObjectNaming.name(master: master, sha256Hex: sha, size: 100)
        #expect(name == BackupObjectNaming.name(master: master, sha256Hex: sha, size: 100))
        #expect(name.count == 64)
        #expect(name.allSatisfy { "0123456789abcdef".contains($0) })
        #expect(name != BackupObjectNaming.name(master: otherMaster, sha256Hex: sha, size: 100))
        #expect(name != BackupObjectNaming.name(master: master, sha256Hex: sha, size: 101))
        #expect(name != BackupObjectNaming.name(master: master, sha256Hex: sha256Hex(bytes(101)), size: 100))
    }

    @Test func nameMatchesTheSpecFormulaComputedIndependently() {
        let sha = sha256Hex(bytes(100))
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: master, salt: Data(), info: Data("madar.backup.v3.name".utf8), outputByteCount: 32)
        var message = Data(sha.utf8)
        message.append(0)
        message.append(Data(withUnsafeBytes(of: UInt64(100).bigEndian) { Array($0) }))
        let expected = HMAC<SHA256>.authenticationCode(for: message, using: key).map { String(format: "%02x", $0) }.joined()
        #expect(BackupObjectNaming.name(master: master, sha256Hex: sha, size: 100) == expected)
    }

    @Test func keyIDAndPoolPathShape() {
        let keyID = BackupObjectNaming.keyID(master: master)
        #expect(keyID.count == 16)
        #expect(keyID.allSatisfy { "0123456789abcdef".contains($0) })
        #expect(keyID != BackupObjectNaming.keyID(master: otherMaster))
        let name = "ab" + String(repeating: "0", count: 62)
        #expect(BackupObjectNaming.poolRelativePath(keyID: "0123456789abcdef", name: name)
                == "Pool-0123456789abcdef/ab/\(name).madarobj")
    }

    @Test func twoEncryptionsOfTheSamePlaintextDifferAndBothOpen() throws {
        let plain = bytes(2500)
        let first = try BackupObjectWriter.encrypt(data: plain, master: master, chunkSize: 1024)
        let second = try BackupObjectWriter.encrypt(data: plain, master: master, chunkSize: 1024)
        #expect(first != second)
        #expect(first.count == expectedLength(2500, chunk: 1024))
        let dir = try scratch()
        let name = BackupObjectNaming.name(master: master, sha256Hex: sha256Hex(plain), size: plain.count)
        for envelope in [first, second] {
            let url = dir.appendingPathComponent(UUID().uuidString)
            try envelope.write(to: url)
            #expect(try BackupObjectReader.readSmall(source: url, master: master, expectedName: name, maxBytes: 4096) == plain)
        }
        let url = dir.appendingPathComponent("small.madarobj")
        try first.write(to: url)
        #expect(throws: DataError.invalidBackup) {
            try BackupObjectReader.readSmall(source: url, master: master, expectedName: name, maxBytes: 100)
        }
    }

    @Test func fortyMiBObjectStreamsWithoutLoadingTheFile() throws {
        let dir = try scratch()
        let source = dir.appendingPathComponent("big.bin")
        FileManager.default.createFile(atPath: source.path, contents: nil)
        let writer = try FileHandle(forWritingTo: source)
        let total = 40 << 20
        var written = 0
        var hasher = SHA256()
        while written < total {
            let count = min(1 << 20, total - written)
            let piece = Data((0..<count).map { UInt8(truncatingIfNeeded: ($0 + written) &* 131 &+ (($0 + written) >> 9)) })
            try writer.write(contentsOf: piece)
            hasher.update(data: piece)
            written += count
        }
        try writer.close()
        let sha = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        let object = dir.appendingPathComponent("pool/big.madarobj")
        try BackupObjectWriter.encrypt(source: source, to: object, master: master, sha256Hex: sha, size: total)
        #expect(try fileSize(object) == expectedLength(total, chunk: 1 << 20))
        let name = BackupObjectNaming.name(master: master, sha256Hex: sha, size: total)
        let restored = dir.appendingPathComponent("restored.bin")
        try BackupObjectReader.decrypt(from: object, to: restored, master: master, expectedName: name, expectedSha256Hex: sha, expectedSize: total)
        let check = try streamedSHA(restored)
        #expect(check.count == total)
        #expect(check.sha == sha)
    }
}
