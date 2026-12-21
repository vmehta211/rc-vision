import AVFoundation
import RCVisionCore

@MainActor
final class LapAnnouncer: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    var volume: Float = 1
    var alertVolume: Float = 1
    private var speechPausedForAlert = false
    private var buzzer: AVAudioPlayer?
    private var startPlayer: AVAudioPlayer?
    func sayPriority(_ text:String,rate:Float = AVSpeechUtteranceDefaultSpeechRate) { pendingUtterances.removeAll(); speechPausedForAlert = false; synthesizer.stopSpeaking(at:.immediate); say(text,rate:rate) }
    func sayLap(_ text:String) { sayPriority(text,rate:min(AVSpeechUtteranceMaximumSpeechRate,AVSpeechUtteranceDefaultSpeechRate*1.2)) }
    func goTone() {
        stop()
        try? AVAudioSession.sharedInstance().setCategory(.playback,mode:.default,options:[.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        startPlayer = try? AVAudioPlayer(data:Self.startToneWAV())
        startPlayer?.delegate = self; startPlayer?.volume = volume; startPlayer?.play()
    }
    func buzz() {
        if synthesizer.isSpeaking && !synthesizer.isPaused { speechPausedForAlert = synthesizer.pauseSpeaking(at:.immediate) }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode:.default, options:[.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        if buzzer == nil {
            buzzer = try? AVAudioPlayer(data:RaceAlertSound.buzzerWAV())
            buzzer?.delegate = self; buzzer?.prepareToPlay()
        }
        buzzer?.currentTime = 0; buzzer?.volume = alertVolume; buzzer?.play()
    }
    private static func startToneWAV() -> Data {
        let rate = 32_000, count = 9_600
        var data = Data()
        func text(_ value: String) { data.append(contentsOf:value.utf8) }
        func little<T: FixedWidthInteger>(_ value: T) { var v = value.littleEndian; withUnsafeBytes(of:&v) { data.append(contentsOf:$0) } }
        text("RIFF"); little(UInt32(36+count*2)); text("WAVEfmt "); little(UInt32(16))
        little(UInt16(1)); little(UInt16(1)); little(UInt32(rate)); little(UInt32(rate*2)); little(UInt16(2)); little(UInt16(16))
        text("data"); little(UInt32(count*2))
        for i in 0..<count {
            let t = Double(i)/Double(rate)
            let envelope = min(1,max(0,min(t/0.008,(0.30-t)/0.008)))
            let tone = sin(2*Double.pi*880*t)
            little(Int16(max(-30000,min(30000,tone*16_000*envelope))))
        }
        return data
    }
    private var pendingUtterances = Set<ObjectIdentifier>()
    private let synthesizer = AVSpeechSynthesizer()
    override init() { super.init(); synthesizer.delegate = self }
    func say(_ text: String,rate:Float = AVSpeechUtteranceDefaultSpeechRate) {
        guard !text.isEmpty else { return }
        // Keep a small speech backlog; never interrupt a lap result with a detection cue.
        if pendingUtterances.count >= 3 { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance.volume = volume
        utterance.rate = rate
        // Let the playback route wake before the first phoneme, without slowing the words.
        utterance.preUtteranceDelay = 0.30
        pendingUtterances.insert(ObjectIdentifier(utterance))
        synthesizer.speak(utterance)
    }
    func stop() { speechPausedForAlert = false; startPlayer?.stop(); buzzer?.stop(); pendingUtterances.removeAll(); synthesizer.stopSpeaking(at: .immediate); try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if player === self.buzzer, self.buzzer?.isPlaying != true, self.speechPausedForAlert { self.speechPausedForAlert = false; self.synthesizer.continueSpeaking() }
            guard self.pendingUtterances.isEmpty, !self.synthesizer.isSpeaking, self.buzzer?.isPlaying != true, self.startPlayer?.isPlaying != true else { return }
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance:AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, self.pendingUtterances.contains(ObjectIdentifier(utterance)), self.buzzer?.isPlaying == true, !self.synthesizer.isPaused else { return }
            self.speechPausedForAlert = self.synthesizer.pauseSpeaking(at:.immediate) || self.speechPausedForAlert
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance:AVSpeechUtterance) {
        speechSynthesizer(synthesizer,didFinish:utterance)
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard self.pendingUtterances.remove(ObjectIdentifier(utterance)) != nil else { return }
            guard self.pendingUtterances.isEmpty, !self.synthesizer.isSpeaking, self.buzzer?.isPlaying != true, self.startPlayer?.isPlaying != true else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
