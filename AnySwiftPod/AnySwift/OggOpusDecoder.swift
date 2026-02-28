//
//  OggOpusDecoder.swift
//

import Foundation
import opusfile

/// 这是一个基于 libopusfile 的“流式 Ogg Opus 解码器”。
/// 核心思路是：外部不断 appendData() 填充压缩码流；内部启动一次 decodeLoop()，
final class OpusStreamDecoder: @unchecked Sendable {
    // 通过 op_open_callbacks + read 回调，从我们自己的 dataBuffer 中“按需取数据”。
    // 当 dataBuffer 暂时没有数据时，read 回调会阻塞等待；当 isEnd=true 时，read 回调返回 0 表示 EOF。
    //
    // 线程模型：
    // - appendData() 可能在任意线程调用（通常是网络/文件读取线程）。
    // - decodeLoop() 在后台线程运行，持续调用 op_read() 产出 PCM。
    // - readFromBuffer() 会被 libopusfile 在 decodeLoop() 线程内回调。
    //
    // 两把锁（NSCondition）分别保护两类共享状态：
    // - dataCondition: 保护 dataBuffer/readOffset/didSignalEnd/shouldStop，并用于“有数据可读”的条件同步。
    // - stateCondition: 保护 isDecoding/_lastOpenError/opusFile/channelCount，并用于 reset 等待 decodeLoop 退出。
    private let dataCondition = NSCondition()
    private var dataBuffer = Data()
    private var readOffset: Int = 0
    private var didSignalEnd = false
    private var shouldStop = false
    private var isDecoding = false
    private var opusFile: OpaquePointer?
    private var channelCount: Int = 0
    private var _lastOpenError: Int32?
    private let stateCondition = NSCondition()
    
    /// 最近一次 open 失败的错误码（opusfile.h 里的 OP_E*），成功则为 0；尚未打开则为 nil。
    public var lastOpenError: Int32? {
        stateCondition.withLock { _lastOpenError }
    }
    
    // 回调给 PCMP数据
    // data: 16-bit interleaved PCM（op_read 输出，采样率总是 48000Hz；声道数取决于 OpusHead）
    // isEnd: true 表示流结束（EOF 或 reset 停止）
    @MainActor
    public var onPcmDecoded: ((Data, Bool) -> Void)?
    
    public init() {}
    
    /// 追加压缩码流数据
    /// - Parameters:
    ///   - data: 数据流
    ///   - isEnd: isEnd=false: 代表后续还会继续 append（例如网络流/文件分块读），isEnd=true: 代表码流结束；readFromBuffer 在无数据时会返回 0，让 opusfile 认为 EOF
    /// - Important: 注意：decodeLoop 只会启动一次；后续 appendData 只负责“喂数据”和 signal 唤醒 read 回调。
    public func appendData(_ data: Data, isEnd: Bool) {
        dataCondition.lock()
        if shouldStop {
            dataCondition.unlock()
            return
        }
        dataBuffer.append(data)
        if isEnd {
            didSignalEnd = true
        }
        dataCondition.signal()
        dataCondition.unlock()
        
        stateCondition.lock()
        let shouldStart = !isDecoding
        if shouldStart { isDecoding = true }
        stateCondition.unlock()
        
        guard shouldStart else { return }
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.decodeLoop()
        }
    }
    /// 准备处理下一段全新的音频流
    /// - 行为：让正在阻塞等待数据的 read 回调尽快退出，并等待 decodeLoop 收尾（最多 2 秒超时）。
    /// - 注意：如果你在 UI 线程调用 reset()，这里不会 busy-wait（不再 usleep 轮询），而是条件等待。
    public func reset() {
        dataCondition.lock()
        shouldStop = true
        didSignalEnd = true
        dataCondition.signal()
        dataCondition.unlock()

        // 等待 decodeLoop 退出并将 isDecoding 置为 false
        stateCondition.lock()
        let deadline = Date().addingTimeInterval(2.0)
        while isDecoding {
            if !stateCondition.wait(until: deadline) {
                break
            }
        }
        _lastOpenError = nil
        stateCondition.unlock()

        dataCondition.lock()
        dataBuffer.removeAll()
        readOffset = 0
        didSignalEnd = false
        shouldStop = false
        dataCondition.unlock()

        dataCondition.lock()
        dataCondition.signal()
        dataCondition.unlock()
    }
}
private extension OpusStreamDecoder {
    func handleOnPcmDecoded(data: Data, isEnd: Bool) {
        Task { @MainActor in
            onPcmDecoded?(data, isEnd)
        }
    }
    // 后台解码主循环：
    // 1) 用 op_open_callbacks 打开一个“回调驱动”的 Ogg Opus 流；
    // 2) 反复调用 op_read() 输出 16-bit PCM；
    // 3) 遇到 EOF / shouldStop / 错误时退出并回调 isEnd=true；
    // 4) 使用 defer 确保资源释放和状态复位一定发生（避免内存泄漏/竞态）。
    func decodeLoop() {
        defer {
            stateCondition.withLock {
                opusFile = nil
                channelCount = 0
                isDecoding = false
                stateCondition.signal()
            }
        }
        
        // 自动清理状态，方便下一次直接使用
        defer {
            dataCondition.lock()
            // 如果是自然结束（非外部强制 stop），自动重置状态
            if !shouldStop {
                didSignalEnd = false
                readOffset = 0
                dataBuffer.removeAll()
            }
            dataCondition.unlock()
        }

        var callbacks = OpusFileCallbacks()
        callbacks.read = { userData, ptr, nbytes in
            guard let userData, let ptr else { return 0 }
            // userData 是我们在 op_open_callbacks(...) 里传入的 selfPtr（一个 UnsafeMutableRawPointer）。
            //
            // 为什么要这么做：
            // - C 回调函数（这里的 callbacks.read）只能拿到 void* userData，无法直接捕获 Swift 的 self。
            // - 所以我们把 Swift 对象的地址通过 Unmanaged 转成不受 ARC 管理的原始指针，交给 C 层保存。
            // - 当 C 层回调时，再把这个原始指针“还原”为 Swift 对象引用，从而调用实例方法 readFromBuffer(...)。
            //
            // fromOpaque(...)：把 raw pointer 包装回 Unmanaged<OpusStreamDecoder>（还没有触发 ARC）。
            // takeUnretainedValue()：取出对象引用，但不增加引用计数（不 retain）。
            //
            // 注意点（非常重要）：
            // - 这里用 unretained 是因为我们没有对 self 做 passRetained；decoder 的生命周期由外部强引用保证。
            // - 如果你在 op_open_callbacks 之后可能让 decoder 提前释放（例如 controller 释放、decoder 置 nil），
            //   那么回调还在进行时 userData 指针就会变成野指针，导致崩溃。
            // - 若要让 C 层持有 decoder 生命周期，应使用 Unmanaged.passRetained(self).toOpaque()，
            //   并在 close 回调或 decodeLoop 结束时做对应的 release（takeRetainedValue / release），但实现更复杂。
            let decoder = Unmanaged<OpusStreamDecoder>.fromOpaque(userData).takeUnretainedValue()
            return decoder.readFromBuffer(into: ptr, maxBytes: Int(nbytes))
        }
        callbacks.seek = nil
        callbacks.tell = nil
        callbacks.close = nil

        // 这里把 self 指针透传给 opusfile，后续会在 read 回调里取回来。
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        var openError: Int32 = 0
        let of = op_open_callbacks(selfPtr, &callbacks, nil, 0, &openError)
        guard let of else {
            stateCondition.withLock { _lastOpenError = openError }
            // 打印详细错误码，帮助定位问题
            // -132 (OP_EBADHEADER): 数据头损坏或不完整
            // -128 (OP_EREAD): 读取回调返回错误
            print("OpusStreamDecoder op_open_callbacks failed. Error code: \(openError)")
            handleOnPcmDecoded(data:Data(), isEnd: true)
            return
        }

        // 记录声道数，用于正确计算每次 op_read 返回的 PCM 字节数
        // 注意：op_read 的返回值是“每声道采样数”，所以总采样数 = samplesRead * channels
        let channels = max(1, Int(op_channel_count(of, -1)))
        stateCondition.withLock {
            opusFile = of
            channelCount = channels
            _lastOpenError = 0
        }

        defer { op_free(of) }

        let samplesPerChannelCapacity = 4096 // 每个声道最多读取 4096 个样本（256ms @ 48000Hz）,如果想要低延迟，可以适当改小。
        var pcmBuffer = [Int16](repeating: 0, count: samplesPerChannelCapacity * channels)

        while true {
            // shouldStop 用 dataCondition 保护（reset() 会修改它），这里用短锁读取
            dataCondition.lock()
            let stop = shouldStop
            dataCondition.unlock()
            if stop { break }
            var li: Int32 = 0
            let samplesRead = op_read(of, &pcmBuffer, Int32(samplesPerChannelCapacity), &li) // 处理完后的数据固定采样率为48000Hz
            if samplesRead > 0 {
                let sampleCount = Int(samplesRead) * channels
                let byteCount = sampleCount * MemoryLayout<Int16>.size
                let data = pcmBuffer.withUnsafeBytes { rawBuffer in
                    Data(bytes: rawBuffer.baseAddress!, count: byteCount)
                }
                handleOnPcmDecoded(data:data, isEnd:false)
                continue
            }
            if samplesRead == OP_HOLE { continue }
            break
        }
        handleOnPcmDecoded(data:Data(), isEnd: true)
    }
    // opusfile 的 read 回调实现：
    // - 有可用数据：拷贝一段到 ptr，移动 readOffset 并返回读到的字节数
    // - 暂无数据且未结束：wait 阻塞，直到 appendData signal 或 reset 设置 shouldStop/didSignalEnd
    // - 结束/停止：返回 0（EOF），让 opusfile 收尾退出
    private func readFromBuffer(into ptr: UnsafeMutablePointer<UInt8>, maxBytes: Int) -> Int32 {
        dataCondition.lock()
        while true {
            if shouldStop {
                dataCondition.unlock()
                return 0
            }

            let available = dataBuffer.count - readOffset
            if available > 0 {
                let count = min(available, maxBytes)
                dataBuffer.withUnsafeBytes { rawBuffer in
                    let base = rawBuffer.baseAddress!.assumingMemoryBound(to: UInt8.self)
                    memcpy(ptr, base.advanced(by: readOffset), count)
                }
                readOffset += count
                // 轻量级 compact：当已读偏移很大且超过当前 buffer 一半时，做一次 removeFirst
                // 避免 dataBuffer 无限增长（这仍是 O(n)，但有阈值控制，属于折中方案）
                if readOffset > 1_048_576 && readOffset * 2 > dataBuffer.count {
                    dataBuffer.removeFirst(readOffset)
                    readOffset = 0
                }
                dataCondition.unlock()
                return Int32(count)
            }

            if didSignalEnd {
                dataCondition.unlock()
                return 0
            }

            dataCondition.wait()
        }
    }
}

private extension NSCondition {
    func withLock<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
