import CryptoKit
import Foundation

/// x-zse-96 签名（2.0 版），逐行移植自 huamurui/zhihu-minus-minus
/// 的 src/api/zse96/zse_purity.ts（GPL-3.0），其源头为 zhi-purity。
enum ZSE96 {
    static let version = "101_3_3.0"

    private static let zk: [UInt32] = [
        1170614578, 1024848638, 1413669199, 3951632832, 3528873006, 2921909214, 4151847688, 3997739139,
        1933479194, 3323781115, 3888513386, 460404854, 3747539722, 2403641034, 2615871395, 2119585428,
        2265697227, 2035090028, 2773447226, 4289380121, 4217216195, 2200601443, 3051914490, 1579901135,
        1321810770, 456816404, 2903323407, 4065664991, 330002838, 3506006750, 363569021, 2347096187,
    ]
    private static let zb: [UInt32] = [
        20, 223, 245, 7, 248, 2, 194, 209, 87, 6, 227, 253,
        240, 128, 222, 91, 237, 9, 125, 157, 230, 93, 252, 205,
        90, 79, 144, 199, 159, 197, 186, 167, 39, 37, 156, 198,
        38, 42, 43, 168, 217, 153, 15, 103, 80, 189, 71, 191,
        97, 84, 247, 95, 36, 69, 14, 35, 12, 171, 28, 114,
        178, 148, 86, 182, 32, 83, 158, 109, 22, 255, 94, 238,
        151, 85, 77, 124, 254, 18, 4, 26, 123, 176, 232, 193,
        131, 172, 143, 142, 150, 30, 10, 146, 162, 62, 224, 218,
        196, 229, 1, 192, 213, 27, 110, 56, 231, 180, 138, 107,
        242, 187, 54, 120, 19, 44, 117, 228, 215, 203, 53, 239,
        251, 127, 81, 11, 133, 96, 204, 132, 41, 115, 73, 55,
        249, 147, 102, 48, 122, 145, 106, 118, 74, 190, 29, 16,
        174, 5, 177, 129, 63, 113, 99, 31, 161, 76, 246, 34,
        211, 13, 60, 68, 207, 160, 65, 111, 82, 165, 67, 169,
        225, 57, 112, 244, 155, 51, 236, 200, 233, 58, 61, 47,
        100, 137, 185, 64, 17, 70, 234, 163, 219, 108, 170, 166,
        59, 149, 52, 105, 24, 212, 78, 173, 45, 0, 116, 226,
        119, 136, 206, 135, 175, 195, 25, 92, 121, 208, 126, 139,
        3, 75, 141, 21, 130, 98, 241, 40, 154, 66, 184, 49,
        181, 46, 243, 88, 101, 183, 8, 23, 72, 188, 104, 179,
        210, 134, 250, 201, 164, 89, 216, 202, 220, 50, 221, 152,
        140, 33, 235, 214,
    ]
    private static let alphabet = Array("6fpLRqJO8M/c3jnYxFkUVC4ZIG12SiH=5v0mXDazWBTsuw7QetbKdoPyAl+hN9rgE")
    /// "059053f7d15e01d7" as bytes
    private static let key16: [UInt8] = [
        0x30, 0x35, 0x39, 0x30, 0x35, 0x33, 0x66, 0x37,
        0x64, 0x31, 0x35, 0x65, 0x30, 0x31, 0x64, 0x37,
    ]

    private static func rotateLeft(_ n: UInt32, _ b: UInt32) -> UInt32 {
        (n << b) | (n >> (32 - b))
    }

    private static func g(_ n: UInt32) -> UInt32 {
        let r = (zb[Int((n >> 24) & 0xff)] << 24)
            | (zb[Int((n >> 16) & 0xff)] << 16)
            | (zb[Int((n >> 8) & 0xff)] << 8)
            | zb[Int(n & 0xff)]
        return r ^ rotateLeft(r, 2) ^ rotateLeft(r, 10)
            ^ rotateLeft(r, 18) ^ rotateLeft(r, 24)
    }

    private static func encryptBlock(_ block: [UInt8]) -> [UInt8] {
        var o = [UInt32](repeating: 0, count: 36)
        for i in 0..<4 {
            o[i] = (UInt32(block[i * 4]) << 24)
                | (UInt32(block[i * 4 + 1]) << 16)
                | (UInt32(block[i * 4 + 2]) << 8)
                | UInt32(block[i * 4 + 3])
        }
        for i in 0..<32 {
            o[i + 4] = o[i] ^ g(o[i + 1] ^ o[i + 2] ^ o[i + 3] ^ zk[i])
        }
        var out = [UInt8](repeating: 0, count: 16)
        for i in 0..<4 {
            let v = o[35 - i]
            out[i * 4] = UInt8((v >> 24) & 0xff)
            out[i * 4 + 1] = UInt8((v >> 16) & 0xff)
            out[i * 4 + 2] = UInt8((v >> 8) & 0xff)
            out[i * 4 + 3] = UInt8(v & 0xff)
        }
        return out
    }

    private static func customEncode(_ bytes: [UInt8]) -> String {
        let len = ((bytes.count + 2) / 3) * 3
        var data = [UInt8](repeating: 0, count: len)
        for i in 0..<bytes.count { data[i] = bytes[i] }
        var out = ""
        var i = 0
        var p = data.count - 1
        while p >= 0 {
            var v: UInt32 = 0
            let m0 = UInt8((58 >> (8 * (i % 4))) & 0xff); i += 1
            v |= UInt32(data[p] ^ m0)
            let m1 = UInt8((58 >> (8 * (i % 4))) & 0xff); i += 1
            v |= UInt32(data[p - 1] ^ m1) << 8
            let m2 = UInt8((58 >> (8 * (i % 4))) & 0xff); i += 1
            v |= UInt32(data[p - 2] ^ m2) << 16
            out.append(alphabet[Int(v & 63)])
            out.append(alphabet[Int((v >> 6) & 63)])
            out.append(alphabet[Int((v >> 12) & 63)])
            out.append(alphabet[Int((v >> 18) & 63)])
            p -= 3
        }
        return out
    }

    /// path: 请求路径含 query，如 /api/v4/me?include=is_realname
    /// dc0: d_c0 Cookie 的值（游客无 cookie 时为空串，与参考项目一致）
    static func signature(path: String, dc0: String) -> String {
        let source = "\(version)+\(path)+\(dc0)"
        let digest = Insecure.MD5.hash(data: Data(source.utf8))
        let md5Hex = digest.map { String(format: "%02x", $0) }.joined()
        // encodeURIComponent(md5Hex)：hex 串无需转义
        var plain: [UInt8] = [12, 0]
        plain.append(contentsOf: Array(md5Hex.utf8))
        let pad = 16 - (plain.count % 16)
        var padded = plain
        padded.append(contentsOf: [UInt8](repeating: UInt8(pad), count: pad))

        var cipher = [UInt8](repeating: 0, count: padded.count)
        var first = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 { first[i] = padded[i] ^ key16[i] ^ 42 }
        var prev = encryptBlock(first)
        for i in 0..<16 { cipher[i] = prev[i] }
        var offset = 16
        while offset < padded.count {
            var block = [UInt8](repeating: 0, count: 16)
            for j in 0..<16 { block[j] = padded[offset + j] ^ prev[j] }
            prev = encryptBlock(block)
            for j in 0..<16 { cipher[offset + j] = prev[j] }
            offset += 16
        }
        return "2.0_" + customEncode(cipher)
    }
}
