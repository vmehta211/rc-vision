import Foundation
import AVFoundation
import CryptoKit

public struct ReplayBenchmarkInput {
    public let video:URL
    public let videoSHA256:String
    public let logSHA256:String
    public let captureZero:Double
    public let endVideoPTS:Double
    public let course:CourseConfiguration
    public init(video:URL,log:URL) throws {
        self.video=video
        guard (try log.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? .max)<=128*1024*1024 else {throw BenchmarkError.input("Log exceeds 128 MiB")}
        let handle=try FileHandle(forReadingFrom:log);defer{try? handle.close()}
        var pending=Data(),zero:Double?,last:Double?,course:CourseConfiguration?,lines=0
        var logHash=SHA256()
        func consume(_ line:Data) throws {
            lines+=1;guard lines<=100_000 else {throw BenchmarkError.input("Too many log rows")}
            guard !line.isEmpty else {return}
            guard let row=try JSONSerialization.jsonObject(with:line) as? [String:Any] else {throw BenchmarkError.input("Invalid log row")}
            if row["type"] as? String == "sessionStarted" {zero=row["videoTimeZeroCapturePTS"] as? Double}
            if row["type"] as? String == "raceFrame",let pts=row["capturePTS"] as? Double {
                last=max(last ?? pts,pts)
                if course == nil,let fields=row["fields"] {
                    let snap=try JSONDecoder().decode(RaceSnapshot.self,from:JSONSerialization.data(withJSONObject:fields))
                    course=CourseConfiguration(outer:snap.boundary.outer,infield:snap.boundary.exclusions.first,startFinish:snap.lap.line)
                }
            }
        }
        while let chunk=try handle.read(upToCount:65536),!chunk.isEmpty {
            logHash.update(data:chunk);pending.append(chunk)
            while let end=pending.firstIndex(of:10) {try consume(Data(pending[..<end]));pending.removeSubrange(...end)}
            guard pending.count<=1_000_000 else {throw BenchmarkError.input("Log row too large")}
        }
        if !pending.isEmpty {try consume(pending)}
        guard let zero,let last,let course,zero.isFinite,last.isFinite,last>zero,last-zero<=125,course.isValid,course.startFinish != nil else {throw BenchmarkError.input("A complete stopped race and saved gate are required")}
        captureZero=zero;endVideoPTS=last-zero;self.course=course
        logSHA256=logHash.finalize().map{String(format:"%02x",$0)}.joined()
        let v=try FileHandle(forReadingFrom:video);defer{try? v.close()};var videoHash=SHA256()
        while let chunk=try v.read(upToCount:262144),!chunk.isEmpty {videoHash.update(data:chunk)}
        videoSHA256=videoHash.finalize().map{String(format:"%02x",$0)}.joined()
    }
}

public enum BenchmarkError:LocalizedError {
    case input(String),cancelled,critical
    public var errorDescription:String? {switch self {case .input(let value):return value;case .cancelled:return "Replay benchmark cancelled";case .critical:return "Replay benchmark stopped at critical thermal state"}}
}

/// Offline, single-worker benchmark. Own RaceEngine/readers; no live display, speech,
/// recording, photo writer or camera buffers are touched. Retained results are scalars.
public final class ReplayBenchmark {
    private let queue=DispatchQueue(label:"rcvision.replay-benchmark",qos:.userInitiated)
    private let lock=NSLock()
    private var cancelled=false,running=false
    private var state:[String:Any]=["status":"idle"]
    public init() {}
    public var isRunning:Bool {lock.lock();defer{lock.unlock()};return running}
    public func snapshot()->[String:Any] {lock.lock();defer{lock.unlock()};return state}
    public func cancel() {lock.lock();cancelled=true;lock.unlock()}
    private func update(_ value:[String:Any]) {lock.lock();for(k,v) in value{state[k]=v};lock.unlock()}
    private func check() throws {
        lock.lock();let stopped=cancelled;lock.unlock()
        if stopped {throw BenchmarkError.cancelled}
        if ProcessInfo.processInfo.thermalState == .critical {throw BenchmarkError.critical}
    }
    private func wait(until deadline:Double) throws {
        while ProcessInfo.processInfo.systemUptime<deadline {try check();Thread.sleep(forTimeInterval:min(0.02,max(0,deadline-ProcessInfo.processInfo.systemUptime)))}
    }
    @discardableResult public func start(video:URL,log:URL,backend:TrackingBackend,cycles:Int,environment:@escaping ()->[String:Any],completion:@escaping ([String:Any])->Void)->Bool {
        guard (1...3).contains(cycles) else{return false}
        lock.lock();guard !running else{lock.unlock();return false};running=true;cancelled=false;state=["status":"running","phase":"preparing","backend":backend.rawValue];lock.unlock()
        queue.async { [self] in
            var result:[String:Any]=["backend":backend.rawValue,"scope":"Physical-device offline replay; live camera, JPEG, recording and audio disabled. CPU 100% means one core. Thermal state is categorical, not Celsius. Charging invalidates battery-drain estimates.","startWallTime":ISO8601DateFormatter().string(from:Date()),"initialEnvironment":environment()]
            do {
                let input=try ReplayBenchmarkInput(video:video,log:log)
                result["input"]=["name":video.lastPathComponent,"videoSHA256":input.videoSHA256,"logSHA256":input.logSHA256,"captureZero":input.captureZero,"endVideoPTS":input.endVideoPTS,"decodedFormat":"BGRA; original recorded resolution; source video PTS mapped to capture epoch"]
                let prepareStart=ProcessInfo.processInfo.systemUptime
                update(["phase":"warmup"])
                _ = try pass(input,backend:backend,paced:false,environment:environment,collect:false,progress:nil)
                result["warmupSeconds"]=ProcessInfo.processInfo.systemUptime-prepareStart
                update(["phase":"capacity"])
                result["capacity"] = try phase(input,backend:backend,cycles:1,paced:false,environment:environment)
                update(["phase":"cooldown"])
                // Match public thermal category before sustained measurements, with
                // a bounded cooldown. Equal category is not equal physical temperature.
                let coolStart=ProcessInfo.processInfo.systemUptime;var nominalSince:Double?
                while ProcessInfo.processInfo.systemUptime-coolStart<180 {
                    try check();let now=ProcessInfo.processInfo.systemUptime
                    if ProcessInfo.processInfo.thermalState == .nominal {if nominalSince == nil {nominalSince=now}} else {nominalSince=nil}
                    if now-coolStart>=15,let nominalSince,now-nominalSince>=15 {break}
                    try wait(until:now+0.5)
                }
                result["cooldownSeconds"]=ProcessInfo.processInfo.systemUptime-coolStart
                update(["phase":"paced","cycle":0])
                result["paced"] = try phase(input,backend:backend,cycles:cycles,paced:true,environment:environment)
                result["status"]="completed"
            } catch {result["status"]="failed";result["error"]=error.localizedDescription}
            result["finalEnvironment"]=environment();result["endWallTime"]=ISO8601DateFormatter().string(from:Date())
            lock.lock();running=false;state=["status":result["status"]!,"backend":backend.rawValue,"result":result];lock.unlock()
            completion(result)
        }
        return true
    }
    private func phase(_ input:ReplayBenchmarkInput,backend:TrackingBackend,cycles:Int,paced:Bool,environment:@escaping ()->[String:Any]) throws -> [String:Any] {
        let start=ProcessResources.read(),initial=environment(),thermalStart=ProcessInfo.processInfo.thermalState.rawValue;var resources:[ProcessResources]=[],samples:[[String:Any]]=[],times:[Double]=[],passes:[[String:Any]]=[]
        var total=0,lastSample=start,lastTick=start.uptime
        for cycle in 1...cycles {
            update(["cycle":cycle,"cycles":cycles])
            let result=try pass(input,backend:backend,paced:paced,environment:environment,collect:true) { frames,pts,ms in
                total+=1;times.append(ms)
                let now=ProcessInfo.processInfo.systemUptime
                if now-lastTick>=0.25 {
                    let current=ProcessResources.read();resources.append(current);lastTick=now
                    if now-lastSample.uptime>=1 {
                        var sample=environment();sample["elapsedSeconds"]=now-start.uptime;sample["frames"]=total;sample["videoPTS"]=pts
                        sample["thermalState"]=ProcessInfo.processInfo.thermalState.rawValue
                        if let a=lastSample.cpuSeconds,let b=current.cpuSeconds {sample["cpuPercent"]=(b-a)/max(0.001,current.uptime-lastSample.uptime)*100}
                        sample["residentMB"]=current.residentMB;sample["footprintMB"]=current.footprintMB
                        if samples.count<2000 {samples.append(sample)}
                        lastSample=current
                        self.update(["processedFrames":total,"videoPTS":pts,"resource":sample])
                    }
                }
            }
            passes.append(result)
        }
        let summary=ReplayResourceSummary(start:start,end:ProcessResources.read(),frames:total,samples:resources,frameMS:times)
        let encoded=try JSONSerialization.jsonObject(with:JSONEncoder().encode(summary)) as! [String:Any]
        return ["summary":encoded,"passes":passes,"samples":samples,"initialEnvironment":initial,"finalEnvironment":environment(),"thermalStart":thermalStart,"thermalEnd":ProcessInfo.processInfo.thermalState.rawValue,"thermalMax":max(thermalStart,ProcessInfo.processInfo.thermalState.rawValue,samples.compactMap{$0["thermalState"] as? Int}.max() ?? thermalStart),"pacing":paced ? "source PTS (15 Hz source), no skipped frames":"uncapped, no skipped frames"]
    }
    private func pass(_ input:ReplayBenchmarkInput,backend:TrackingBackend,paced:Bool,environment:()->[String:Any],collect:Bool,progress:((Int,Double,Double)->Void)?) throws -> [String:Any] {
        try autoreleasepool {
            let engine=RaceEngine(trackerBackend:backend)
            guard engine.apply(TrackingCommand(action:"course",course:input.course,revision:engine.snapshot.courseRevision)),engine.apply(TrackingCommand(action:"start")) else {throw BenchmarkError.input(engine.lastCommandError ?? "Replay setup rejected")}
            let asset=AVURLAsset(url:input.video)
            guard let track=asset.tracks(withMediaType:.video).first else{throw BenchmarkError.input("No recorded video track")}
            let reader=try AVAssetReader(asset:asset),output=AVAssetReaderTrackOutput(track:track,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
            output.alwaysCopiesSampleData=false;reader.add(output)
            guard reader.startReading() else{throw reader.error ?? BenchmarkError.input("Reader failed")}
            defer {reader.cancelReading()}
            let anchor=ProcessInfo.processInfo.systemUptime
            var frames=0,tracked=0,acquisitions=0,losses=0,hadBox=false,lastPTS = -Double.infinity,firstPTS:Double?,width=0,height=0
            while let sample=output.copyNextSampleBuffer() {
                try autoreleasepool {
                    try check();let pts=CMSampleBufferGetPresentationTimeStamp(sample).seconds
                    if pts>input.endVideoPTS+0.002 {return}
                    guard pts.isFinite,pts>lastPTS,let buffer=CMSampleBufferGetImageBuffer(sample) else{throw BenchmarkError.input("Invalid/nonmonotonic video sample")}
                    guard frames<20_000 else{throw BenchmarkError.input("Frame limit exceeded")}
                    if firstPTS == nil {firstPTS=pts}
                    if paced {try wait(until:anchor+pts-firstPTS!)}
                    let begin=ProcessInfo.processInfo.systemUptime,result=engine.process(buffer,timestamp:input.captureZero+pts)
                    let ms=(ProcessInfo.processInfo.systemUptime-begin)*1000
                    frames+=1;lastPTS=pts;width=CVPixelBufferGetWidth(buffer);height=CVPixelBufferGetHeight(buffer)
                    let box=result.snapshot.car?.box != nil
                    if box {tracked+=1};if result.snapshot.car?.acquired == true {acquisitions+=1}
                    if hadBox && !box {losses+=1};hadBox=box
                    progress?(frames,pts,ms)
                }
                if CMSampleBufferGetPresentationTimeStamp(sample).seconds>input.endVideoPTS+0.002 {break}
            }
            if reader.status == .failed {throw reader.error ?? BenchmarkError.input("Reader failed")}
            guard frames>0,lastPTS.isFinite else {throw BenchmarkError.input("No valid video samples in race interval")}
            let laps=try JSONSerialization.jsonObject(with:JSONEncoder().encode(engine.snapshot.lap.recentLaps))
            return ["frames":frames,"trackedFrames":tracked,"acquisitions":acquisitions,"lossTransitions":losses,"completedLaps":engine.snapshot.lap.completedLaps,"laps":laps,"boundaryIncidents":engine.snapshot.boundary.totalIncidents,"lastVideoPTS":lastPTS,"width":width,"height":height]
        }
    }
}
