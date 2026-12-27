import WhoopProtocol

/// One WHOOP 4.0 history record (v24) with a valid checksum. Everything but the time, the pulse and the beats is the
/// same in every frame; no byte comes from a person.
func syntheticV24Frame(unix: Int, hr: UInt8, rr: [Int], flag: UInt8 = 0) -> [UInt8] {
    let hex = "aa5a008e2f18000000000000f153650000000000003f0152030000000000000000dc053075"
        + "000000cdcc4c3dcdcccc3d5a657e3f00000040cdcc4c3dcdcccc3d5a657e3f504668428403"
        + "200364006400b80bb80b000000000000c25c1a88"
    var f = stride(from: 0, to: hex.count, by: 2).map { i -> UInt8 in
        let a = hex.index(hex.startIndex, offsetBy: i)
        return UInt8(hex[a..<hex.index(a, offsetBy: 2)], radix: 16)!
    }
    for k in 0..<4 { f[11 + k] = UInt8((unix >> (8 * k)) & 0xFF) }
    f[21] = hr
    f[22] = UInt8(rr.count)
    for i in 0..<4 {
        let v = i < rr.count ? rr[i] : 0
        f[23 + 2 * i] = UInt8(v & 0xFF); f[24 + 2 * i] = UInt8(v >> 8)
    }
    f[32] = flag
    let crc = crc32(f, 4, 90)
    for k in 0..<4 { f[90 + k] = UInt8((crc >> (8 * UInt32(k))) & 0xFF) }
    return f
}

/// One WHOOP 5.0 history record (v18) at another time: the fixture of `DeepCaptureChannelsTests` with a new stamp and
/// checksum.
func syntheticV18Frame(unix: Int) -> [UInt8] {
    let hex = "aa01740001003fb12f1280733d8401b69f266a66460066025a0265020000000000007b0a8d656463ff0012163cf6a439bf2924fd3ed763fe"
        + "3e3200aa000000000000000000f7000901f10b0007010c020c00000000000000000000000000000000000000000000000100656f1e1e0000"
        + "009d61a7c00000003e862817"
    var f = stride(from: 0, to: hex.count, by: 2).map { i -> UInt8 in
        let a = hex.index(hex.startIndex, offsetBy: i)
        return UInt8(hex[a..<hex.index(a, offsetBy: 2)], radix: 16)!
    }
    for k in 0..<4 { f[15 + k] = UInt8((unix >> (8 * k)) & 0xFF) }
    let end = f.count - 4, crc = crc32(f, 8, end)
    for k in 0..<4 { f[end + k] = UInt8((crc >> (8 * UInt32(k))) & 0xFF) }
    return f
}
