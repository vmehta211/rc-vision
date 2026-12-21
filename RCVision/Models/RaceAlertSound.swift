import Foundation

/// Speaker-friendly, near-full-scale PCM alert; smooth edges avoid digital clicks/clipping.
public enum RaceAlertSound {
    public static func buzzerWAV() -> Data {
        let rate = 32_000, count = 28_800
        var data = Data()
        func text(_ value:String) { data.append(contentsOf:value.utf8) }
        func little<T:FixedWidthInteger>(_ value:T) { var v=value.littleEndian; withUnsafeBytes(of:&v) { data.append(contentsOf:$0) } }
        text("RIFF"); little(UInt32(36+count*2)); text("WAVEfmt "); little(UInt32(16))
        little(UInt16(1)); little(UInt16(1)); little(UInt32(rate)); little(UInt32(rate*2)); little(UInt16(2)); little(UInt16(16))
        text("data"); little(UInt32(count*2))
        for i in 0..<count {
            let t = Double(i)/Double(rate)
            let burst = t < 0.32 ? 0 : t < 0.64 ? 1 : 2
            let local = t-Double(burst)*0.32, duration = burst == 2 ? 0.26 : 0.24
            let envelope = max(0,min(1,min(local/0.005,(duration-local)/0.005)))
            let phase = 2*Double.pi*(burst == 1 ? 1400.0 : 950.0)*t
            let sample = 28_000*(sin(phase)+0.25*sin(3*phase))/0.9*envelope
            little(Int16(max(-30_000,min(30_000,sample))))
        }
        return data
    }
}
