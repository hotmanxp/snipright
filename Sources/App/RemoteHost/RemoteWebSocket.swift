import Foundation
import CryptoKit

/// RFC 6455 WebSocket 握手与帧编解码（服务端实现：接收带掩码的客户端帧，发送不带掩码的服务端帧）。
enum RemoteWSHandshake {
    static func acceptKey(for clientKey: String) -> String {
        let input = clientKey + RemoteHostConstants.wsMagicGUID
        let digest = Insecure.SHA1.hash(data: Data(input.utf8))
        return Data(digest).base64EncodedString()
    }
}

struct RemoteWSMessage {
    enum Kind {
        case text(String)
        case binary(Data)
        case ping(Data)
        case pong(Data)
        case close(code: UInt16, reason: String)
    }
    let kind: Kind
}

/// 增量解析 WebSocket 帧；自动处理分片与掩码，单条消息上限 8 MiB。
struct RemoteWSFrameParser {
    private var buffer: [UInt8] = []
    private var fragmentOpcode: UInt8?
    private var fragmentBytes: [UInt8] = []
    private static let maxMessageSize = 8 * 1024 * 1024

    mutating func append(_ data: Data) -> [RemoteWSMessage] {
        buffer.append(contentsOf: data)
        var messages: [RemoteWSMessage] = []
        while let msg = nextMessage() {
            if case .close = msg.kind { messages.append(msg); break }
            messages.append(msg)
        }
        return messages
    }

    private mutating func nextMessage() -> RemoteWSMessage? {
        guard buffer.count >= 2 else { return nil }
        let b0 = buffer[0], b1 = buffer[1]
        let fin = (b0 & 0x80) != 0
        let opcode = b0 & 0x0F
        let masked = (b1 & 0x80) != 0
        let len7 = Int(b1 & 0x7F)
        var offset = 2
        var payloadLength = 0
        if len7 == 126 {
            guard buffer.count >= offset + 2 else { return nil }
            payloadLength = Int(buffer[offset]) << 8 | Int(buffer[offset + 1])
            offset += 2
        } else if len7 == 127 {
            guard buffer.count >= offset + 8 else { return nil }
            var value: UInt64 = 0
            for i in 0..<8 { value = (value << 8) | UInt64(buffer[offset + i]) }
            if value > UInt64(Self.maxMessageSize) {
                buffer.removeAll()
                return RemoteWSMessage(kind: .close(code: 1009, reason: "message too large"))
            }
            payloadLength = Int(value)
            offset += 8
        } else {
            payloadLength = len7
        }
        let maskLength = masked ? 4 : 0
        guard buffer.count >= offset + maskLength + payloadLength else { return nil }
        var payload: [UInt8] = []
        if payloadLength > 0 {
            payload = Array(buffer[(offset + maskLength)..<(offset + maskLength + payloadLength)])
        }
        if masked {
            let mask = Array(buffer[offset..<(offset + 4)])
            for i in payload.indices { payload[i] ^= mask[i % 4] }
        }
        buffer.removeFirst(offset + maskLength + payloadLength)

        switch opcode {
        case 0x8: // close
            var code: UInt16 = 1000
            var reason = ""
            if payload.count >= 2 {
                code = UInt16(payload[0]) << 8 | UInt16(payload[1])
                if payload.count > 2 { reason = String(decoding: payload[2...], as: UTF8.self) }
            }
            return RemoteWSMessage(kind: .close(code: code, reason: reason))
        case 0x9:
            return RemoteWSMessage(kind: .ping(Data(payload)))
        case 0xA:
            return RemoteWSMessage(kind: .pong(Data(payload)))
        case 0x1, 0x2:
            if fin {
                if opcode == 0x1 {
                    return RemoteWSMessage(kind: .text(String(decoding: payload, as: UTF8.self)))
                }
                return RemoteWSMessage(kind: .binary(Data(payload)))
            }
            fragmentOpcode = opcode
            fragmentBytes = payload
            return nextMessage() ?? nil
        case 0x0:
            guard let fragOpcode = fragmentOpcode else { return nil }
            if fragmentBytes.count + payload.count > Self.maxMessageSize {
                fragmentBytes.removeAll()
                fragmentOpcode = nil
                return RemoteWSMessage(kind: .close(code: 1009, reason: "message too large"))
            }
            fragmentBytes.append(contentsOf: payload)
            if fin {
                let complete = fragmentBytes
                self.fragmentOpcode = nil
                fragmentBytes.removeAll()
                if fragOpcode == 0x1 {
                    return RemoteWSMessage(kind: .text(String(decoding: complete, as: UTF8.self)))
                }
                return RemoteWSMessage(kind: .binary(Data(complete)))
            }
            return nextMessage()
        default:
            return nextMessage()
        }
    }
}

enum RemoteWSEncoder {
    static func frame(opcode: UInt8, payload: Data) -> Data {
        var out = Data()
        out.append(0x80 | (opcode & 0x0F))
        let count = payload.count
        if count < 126 {
            out.append(UInt8(count))
        } else if count <= 0xFFFF {
            out.append(126)
            out.append(UInt8((count >> 8) & 0xFF))
            out.append(UInt8(count & 0xFF))
        } else {
            out.append(127)
            var value = UInt64(count)
            for _ in 0..<8 {
                out.append(UInt8((value >> 56) & 0xFF))
                value <<= 8
            }
        }
        out.append(payload)
        return out
    }

    static func text(_ string: String) -> Data {
        frame(opcode: 0x1, payload: Data(string.utf8))
    }

    static func binary(_ data: Data) -> Data {
        frame(opcode: 0x2, payload: data)
    }

    static func pong(_ payload: Data) -> Data {
        frame(opcode: 0xA, payload: payload)
    }

    static func close(code: UInt16, reason: String = "") -> Data {
        var payload = Data()
        payload.append(UInt8((code >> 8) & 0xFF))
        payload.append(UInt8(code & 0xFF))
        payload.append(Data(reason.utf8))
        return frame(opcode: 0x8, payload: payload)
    }
}