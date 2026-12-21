import AVFoundation

@MainActor
final class LapAnnouncer: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    private var buzzer: AVAudioPlayer?
    func buzz() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode:.spokenAudio, options:[.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        if buzzer == nil {
            buzzer = try? AVAudioPlayer(data:Self.buzzerWAV())
            buzzer?.delegate = self; buzzer?.prepareToPlay()
        }
        buzzer?.currentTime = 0; buzzer?.volume = 1; buzzer?.play()
    }
    private static func buzzerWAV() -> Data {
        let rate = 32_000, count = 17_600
        var data = Data()
        func text(_ value: String) { data.append(contentsOf:value.utf8) }
        func little<T: FixedWidthInteger>(_ value: T) { var v = value.littleEndian; withUnsafeBytes(of:&v) { data.append(contentsOf:$0) } }
        text("RIFF"); little(UInt32(36+count*2)); text("WAVEfmt "); little(UInt32(16))
        little(UInt16(1)); little(UInt16(1)); little(UInt32(rate)); little(UInt32(rate*2)); little(UInt16(2)); little(UInt16(16))
        text("data"); little(UInt32(count*2))
        for i in 0..<count {
            let t = Double(i)/Double(rate)
            let local = t < 0.23 ? t : t-0.31
            let audible = t < 0.23 || t >= 0.31
            let envelope = audible ? min(1,max(0,min(local/0.008,(0.24-local)/0.008))) : 0
            let tone = sin(2*Double.pi*220*t)+0.35*sin(2*Double.pi*660*t)
            little(Int16(max(-30000,min(30000,tone*16_000*envelope))))
        }
        return data
    }
    private var pendingCount = 0
    private let synthesizer = AVSpeechSynthesizer()
    override init() { super.init(); synthesizer.delegate = self }
    func say(_ text: String) {
        guard !text.isEmpty else { return }
        // Keep a small speech backlog; never interrupt a lap result with a detection cue.
        if pendingCount >= 3 { return }
        pendingCount += 1
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.speak(utterance)
    }
    func stop() { buzzer?.stop(); pendingCount = 0; synthesizer.stopSpeaking(at: .immediate); try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, !self.synthesizer.isSpeaking else { return }
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pendingCount = max(0,self.pendingCount-1)
            guard !self.synthesizer.isSpeaking, self.buzzer?.isPlaying != true else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
