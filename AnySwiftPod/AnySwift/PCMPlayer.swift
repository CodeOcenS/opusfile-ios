//
//  PCMPlayer.swift

import Foundation
import AudioToolbox
import AVFoundation

/// 缓冲器个数
private let QUEUE_BUFFER_SIZE: Int = 3

// MARK: - PCMPlayerDelegate 协议
@MainActor
public protocol PCMPlayerDelegate: AnyObject {
    // 准备好了，可以开始播放了，回调
    func onPrepared()
    // 缓冲开始, 一般对于流式音频，数据不够自动播放，再次有数据来了。
    func onBufferStart()
    // 播放结束
    func onBufferFinish()
    // 播放中，按照``perPacketDurationMsec``返回数据量
    func onPlaying(_ data: Data?)
    
    // 播放器错误的回调
    func playerCallBackFailure(_ error: PCMPlayerError)
    // 播放暂停回调
    func playPausedIfNeed()
    // 播放中回调
    func playResumeIfNeed()
}

// 设置可选方法
extension PCMPlayerDelegate {
    func playerCallBackFailure(_ error: PCMPlayerError) {}
    func playPausedIfNeed() {}
    func playResumeIfNeed() {}
}

public enum PCMPlayerError: Error{
    case startFailed
    case pauseFailed
    case stopFailed
}

/// 播放 pcm 流式数据。
@MainActor public class PCMPlayer {
    // MARK: - Public method
    /// 当前的播放进度（ms）
    public var currentPlayPosition: Double {
        get {
            return Double((playPosition + playedPacketsOffset) * perPacketDurationMsec) // 每一个包30ms
        }
    }
    /// 是否被系统打断后自动恢复。默认true
    public var isAutoRecoveryAfterInterrupt: Bool = true
    /// 音量, 0-1,默认1
    public var volume: Double = 1.0 {
        didSet {
            setVolume(Float(volume))
        }
    }
    /// 当前已加载音频总时长（ms）
    public var audioLoadDuration: Double {
        get {
            return Double(dataArray.count * perPacketDurationMsec)
        }
    }
    
    /// 代理
    public weak var delegate: PCMPlayerDelegate?
    
    /// 当前的播放状态
    public private(set) var isPlayerPlaying: Bool = false
    
    /// 是否准备好开始播放
    public private(set) var isReadyToPlay: Bool = false
    
    /// 是否缓存完成
    public private(set) var isFinished: Bool = false
    /// 是否已经结束播放
    public private(set) var isStop: Bool = false
    
    // MARK: - 私有属性
    /// 音频队列资源持有者
    private var audioQueueHolder: AudioQueueHolder?
    /// 音频队列
    private var audioQueue: AudioQueueRef? { audioQueueHolder?.queue }
    /// 音频描述
    private var audioDescription = AudioStreamBasicDescription()
    /// 音频缓存
    private var audioQueueBuffers: [AudioQueueBufferRef?] = Array(repeating: nil, count: QUEUE_BUFFER_SIZE)
    /// 判断音频缓存是否在使用
    private var audioQueueBufferUsed: [Bool] = Array(repeating: false, count: QUEUE_BUFFER_SIZE)
    /// 状态码
    private var osState: OSStatus = noErr
    
    /// 切割的数据包的大小
    private var temPaket: UInt32 //= 960 // 30ms 以便和消除回音一致，基于采样率、bit、channel 和时间计算。 每ms数据量*时间
    /// 每个数据包多少ms，默认值30ms
    private var perPacketDurationMsec: Int = 20
    /// 播放数据源
    private lazy var dataArray = [Data]()
    /// 播放进度（第多少包数据）
    private var playPosition: Int = 0
    /// 已清理的数据包数量偏移量
    private var playedPacketsOffset: Int = 0
    /// 播放的过程中因为数据不足而暂停
    private var pausePlayIfNeed: Bool = false
    // 被中断之前是否为播放状态
    private var isPlayStatePlayingBeforeInterrupt = false
    
    // MARK: - 初始化方法
    public convenience init() {
        self.init(audioDescription: 16000, channels: 1, framesPerPacket: 1, bitsPerChannel: 16, perPacketDurationMsec: 30)
    }
    /// 使用指定的 PCM 音频格式描述来初始化一个新的 PCM 播放器实例。
    ///
    /// 此初始化方法配置了播放器处理原始音频数据所需的所有核心参数。一旦设置，这些参数通常在播放器的整个生命周期内保持不变。
    ///
    /// - Note:
    ///   - 对于标准的线性 PCM (LPCM) 数据，`framesPerPacket` 的值通常为 `1`。
    ///   - `perPacketDurationMsec` 是一个关键参数，它直接影响内部缓冲区的大小和播放调度的频率。较小的值可以降低延迟，但可能增加 CPU 负载；较大的值则相反。
    ///
    /// - Parameters:
    ///   - sampleRate: 音频的采样率，即每秒的采样点数，单位为赫兹。常见值包括 44100 (CD 音质) 和 48000。
    ///   - channels: 音频的声道数量。`1` 代表单声道，`2` 代表立体声。
    ///   - framesPerPacket: 每个数据包中所包含的音频帧数。一个音频帧包含所有声道的一个采样点,比如1，表示1帧一包数据。
    ///   - bitsPerChannel: 每个声道的位深度，决定了每个采样的精度。常见值为 `16`、`24` 或 `32` 。
    ///   - perPacketDurationMsec: 单个数据包所代表的音频时长，单位为毫秒。此值用于计算播放器需要多长时间处理一个数据包。最小20，设置低于20会被重置为20
    ///
    /// - Precondition: 所有参数必须为有效值（例如，`sampleRate` 和 `channels` 必须大于 0）。
    public init(audioDescription sampleRate:Float64, channels: UInt32, framesPerPacket: UInt32, bitsPerChannel: UInt32, perPacketDurationMsec: Int) {
        // 设置音频参数
        audioDescription.mSampleRate = sampleRate
        audioDescription.mFormatID = kAudioFormatLinearPCM
        // 下面这个是保存音频数据的方式的说明，如可以根据大端字节序或小端字节序，浮点数或整数以及不同体位去保存数据
        audioDescription.mFormatFlags = kLinearPCMFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
        // 1单声道 2双声道
        audioDescription.mChannelsPerFrame = channels
        // 每一个packet一侦数据,每个数据包下的桢数，即每个数据包里面有多少桢
        audioDescription.mFramesPerPacket = framesPerPacket
        // 每个采样点16bit量化 语音每采样点占用位数
        audioDescription.mBitsPerChannel = bitsPerChannel
        audioDescription.mBytesPerFrame = (audioDescription.mBitsPerChannel / 8) * audioDescription.mChannelsPerFrame
        // 每个数据包的bytes总数，每桢的bytes数*每个数据包的桢数
        audioDescription.mBytesPerPacket = audioDescription.mBytesPerFrame * audioDescription.mFramesPerPacket
        if perPacketDurationMsec >= 20 {
            self.perPacketDurationMsec = perPacketDurationMsec
        }
        // 每一秒数据量
        let bytesPerMsec = (sampleRate/1000.0) * Float64(channels) * Float64(bitsPerChannel/8)
        self.temPaket = UInt32(Float64(perPacketDurationMsec) * bytesPerMsec)
        // 使用player的内部线程播放 新建输出
        var queue: AudioQueueRef?
        
        // 创建回调函数
        let callback: AudioQueueOutputCallback = { (userData, queue, buffer) in
            // 将 void 指针转换为 PCMDataPlayer 实例
            guard let userData = userData else { return }
            let player = Unmanaged<PCMPlayer>.fromOpaque(userData).takeUnretainedValue()
            player.resetBufferState(queue, buffer: buffer)
        }
        
        // 创建音频队列
        AudioQueueNewOutput(&audioDescription, callback, Unmanaged.passUnretained(self).toOpaque(), nil, nil, 0, &queue)
        if let queue = queue {
            self.audioQueueHolder = AudioQueueHolder(queue)
        }
        
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(), queue: nil) { [weak self]notification in
            guard let userInfo = notification.userInfo,
                  let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
                return
            }
            Task {
                @MainActor in
                self?.handleAudioSessionInterruption(type)
            }
        }
        
        // 设置音量
        setVolume(Float(volume))
        
        // 初始化需要的缓冲区
        initPlayBuffer()
        
        playPosition = 0
        playedPacketsOffset = 0
        isPlayerPlaying = false
        isReadyToPlay = false
        pausePlayIfNeed = false
    }
    
}
// MARK: - 公共方法
public extension PCMPlayer {
    /// 开始播放，注意如果需要播放新录音，需要掉用``resetForNewPlayback``
    func startPlay() {
        startPlayNeedCallBack(true)
    }
    
    /// 暂停播放
    func pausePlay() {
        pausePlayNeedCallBack(true)
    }
    /// 继续播放
    func resumePlay() {
        startPlayNeedCallBack(true)
    }
    
    /// 重置播放，清空播放数据，重置buffer
    func resetForNewPlayback() {
        if isPlayerPlaying {
            stopPlay()
        }
        isStop = false
        // 清理音频数据
        dataArray.removeAll()
        // 重置播放位置
        playPosition = 0
        playedPacketsOffset = 0
        isReadyToPlay = false
        // 重置状态标志
        isFinished = false
        pausePlayIfNeed = false
        initPlayBuffer()
    }
    
    /// 停止播放
    func stopPlay() {
        guard let audioQueue = audioQueue else { return }
        
        osState = AudioQueueStop(audioQueue, true)
        if osState != noErr {
            callBackPlayerFailureMessage(.stopFailed)
            return
        }
        isStop = true
        isPlayerPlaying = false
        isReadyToPlay = false
        isPlayStatePlayingBeforeInterrupt = false
        callBackIsPlaying(isPlayerPlaying)
    }
    
    /// 添加数据
    /// - Parameters:
    ///   - data: 音频数据
    ///   - endflag: 是否结束
    func appendData(_ data: Data, endFlag: Bool) {
        let dataArray = arrayWithPcmData(data)
        self.dataArray.append(contentsOf: dataArray)
        
        isFinished = endFlag
        
        // 中断后继续播放
        if pausePlayIfNeed {
            // 回调缓冲区开始处理
            DispatchQueue.main.async { [weak self] in
                self?.delegate?.onBufferStart()
            }
            
            startPlayNeedCallBack(false)
            pausePlayIfNeed = false
        }
        
        // 准备播放
        if self.dataArray.count > QUEUE_BUFFER_SIZE && isReadyToPlay == false {
            isReadyToPlay = true
            enqueueTheBuffer()
            delegate?.onPrepared()
        }
    }
    
    /// 资源持有者，负责释放 AudioQueue
    private final class AudioQueueHolder: @unchecked Sendable {
        let queue: AudioQueueRef
        
        init(_ queue: AudioQueueRef) {
            self.queue = queue
        }
        
        deinit {
            AudioQueueDispose(queue, true)
        }
    }
}
    // MARK: - 私有方法
private extension PCMPlayer {
    /// 设置音量
    /// - Parameter volume: 音量 0-1
    func setVolume(_ volume: Float) {
        let realValue = max(0, min(1, volume))
        if let audioQueue = audioQueue {
            AudioQueueSetParameter(audioQueue, kAudioQueueParam_Volume, realValue)
        }
    }
    /// 初始化播放缓冲区
    func initPlayBuffer() {
        guard let audioQueue = audioQueue else { return }
        
        for i in 0..<QUEUE_BUFFER_SIZE {
            audioQueueBufferUsed[i] = false
            var buffer: AudioQueueBufferRef?
            osState = AudioQueueAllocateBuffer(audioQueue, temPaket, &buffer)
            audioQueueBuffers[i] = buffer
        }
    }
    
    /// 开始播放（带回调控制）
    func startPlayNeedCallBack(_ needCallBack: Bool) {
        guard let audioQueue = audioQueue else { return }
        
        osState = AudioQueueStart(audioQueue, nil)
        if osState != noErr {
            callBackPlayerFailureMessage(.startFailed)
            return
        }
        
        isPlayerPlaying = true
        if needCallBack {
            callBackIsPlaying(isPlayerPlaying)
        }
    }
    
    /// 暂停播放（带回调控制）
    func pausePlayNeedCallBack(_ needCallBack: Bool) {
        guard let audioQueue = audioQueue else { return }
        
        osState = AudioQueuePause(audioQueue)
        if osState != noErr {
            callBackPlayerFailureMessage(.pauseFailed)
            return
        }
        
        isPlayerPlaying = false
        if needCallBack {
            callBackIsPlaying(isPlayerPlaying)
        }
    }
    
    /// 播放状态回调
    func callBackIsPlaying(_ isPlaying: Bool) {
        if isPlaying {
            delegate?.playResumeIfNeed()
        } else {
            delegate?.playPausedIfNeed()
        }
    }
    
    /// 把数据按照指定的长度切割成指定的长度
    func arrayWithPcmData(_ data: Data) -> [Data] {
        var tempDataArray = [Data]()
        let count = data.count / Int(temPaket) + 1
        
        for i in 0..<count {
            let start = i * Int(temPaket)
            let length = min(Int(temPaket), data.count - start)
            
            // 如果切割的数据为空，不要添加到buffer中来
            if length <= 0 {
                continue
            }
            
            let subData = data.subdata(in: start..<(start + length))
            tempDataArray.append(subData)
        }
        
        return tempDataArray
    }
    
    /// 将数据加入缓冲区队列
    func enqueueTheBuffer() {
        for i in 0..<QUEUE_BUFFER_SIZE {
            if !audioQueueBufferUsed[i] {
                dataEnqueTheAudioBufferIndex(i)
            }
        }
    }
    
    /// 将数据加入指定索引的缓冲区
    func dataEnqueTheAudioBufferIndex(_ bufferIndex: Int) {
        
        var tempData: Data
        if dataArray.count <= playPosition {
            // 创建空数据
            tempData = Data(count: Int(temPaket))
        } else {
            tempData = dataArray[playPosition]
        }
        
        guard let buffer = audioQueueBuffers[bufferIndex] else { return }
        
        // 设置缓冲区数据
        tempData.withUnsafeBytes { (rawBufferPointer) -> Void in
            guard let sourcePtr = rawBufferPointer.baseAddress else { return }
            
            buffer.pointee.mAudioDataByteSize = UInt32(tempData.count)
            memcpy(buffer.pointee.mAudioData, sourcePtr, tempData.count)
        }
        
        playPosition += 1
        audioQueueBufferUsed[bufferIndex] = true
        
        if let audioQueue = audioQueue {
            AudioQueueEnqueueBuffer(audioQueue, buffer, 0, nil)
        }
    }
    /// 重置缓冲区状态 - 音频队列回调线程
    nonisolated func resetBufferState(_ audioQueueRef: AudioQueueRef, buffer: AudioQueueBufferRef) {
        struct Args: @unchecked Sendable {
            let q: AudioQueueRef
            let b: AudioQueueBufferRef
        }
        let args = Args(q: audioQueueRef, b: buffer)
        
        // 将实际处理移到主线程，避免跨线程数据竞争
        DispatchQueue.main.async { [weak self] in
            self?.handleBufferResetOnMainThread(args.q, buffer: args.b)
        }
    }
    
    /// 在主线程处理缓冲区重置
    @MainActor
    func handleBufferResetOnMainThread(_ audioQueueRef: AudioQueueRef, buffer: AudioQueueBufferRef) {
        checkAndCleanMemory()
        
        // 当数据超过播放长度时回调
        if dataArray.count == playPosition {
            if isFinished {
                pausePlayIfNeed = false
                DispatchQueue.main.async { [weak self] in
                    // 注意这里的切换不可以去掉，避免同传一场。
                    self?.delegate?.onBufferFinish()
                }
            } else {
                pausePlayIfNeed = true
            }
            pausePlayNeedCallBack(false)
        }
        
        // 将这个buffer设为未使用
        for i in 0..<QUEUE_BUFFER_SIZE {
            guard let queueBuffer = audioQueueBuffers[i] else { continue }
            
            if buffer == queueBuffer {
                // 获取当前播放的数据
                var playingData: Data? = nil
                if playPosition > 0 && playPosition <= dataArray.count {
                    playingData = dataArray[playPosition - 1]
                }
                
                // 回调正在播放的数据
                delegate?.onPlaying(playingData)
                
                // 追加buffer数据
                dataEnqueTheAudioBufferIndex(i)
                break
            }
        }
    }
    
    /// 检查并清理已播放的内存数据
    func checkAndCleanMemory() {
        let threshold = 1000 // 阈值
        let removeCount = 500 // 每次清理数量
        
        if playPosition > threshold && dataArray.count > threshold {
            dataArray.removeFirst(removeCount)
            playPosition -= removeCount
            playedPacketsOffset += removeCount
        }
    }
    
    /// 错误回调
    func callBackPlayerFailureMessage(_ error: PCMPlayerError) {
        delegate?.playerCallBackFailure(error)
    }
    
    /// 处理音频会话中断
    @objc func handleAudioSessionInterruption(_ type: AVAudioSession.InterruptionType) {
        guard isAutoRecoveryAfterInterrupt else { return }
        if type == .began {
            isPlayStatePlayingBeforeInterrupt = isPlayerPlaying
        } else if type == .ended && isPlayStatePlayingBeforeInterrupt && isPlayerPlaying {
            startPlayNeedCallBack(false)
        }
    }
}
