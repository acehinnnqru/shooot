import CryptoKit
import Foundation

// Use the 32-byte seed from a modern Sparkle export. Only the public key
// crosses the step boundary into xcodebuild.
guard let line = readLine(), let seed = Data(base64Encoded: line),
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed) else {
    FileHandle.standardError.write(Data("Expected a base64-encoded Sparkle signing seed.\n".utf8))
    exit(1)
}
print(key.publicKey.rawRepresentation.base64EncodedString())
