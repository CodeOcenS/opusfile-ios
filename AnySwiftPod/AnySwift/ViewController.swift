//
//  ViewController.swift
//  AnySwift
//

import UIKit
import AVFoundation

class ViewController: UIViewController {
    private lazy var decoder = OpusStreamDecoder()
    private var player: PCMPlayer?
    private var streamID = UUID()
    private lazy var playButton: UIButton = {
        let button = UIButton(type: .system)
        button.setTitle("Play Opus Demo", for: .normal)
        button.addTarget(self, action: #selector(playDemo), for: .touchUpInside)
        return button
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.addSubview(playButton)

        playButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            playButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            playButton.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])

        decoder.onPcmDecoded = { [weak self] pcmData, isEnd in
            Task { @MainActor in
                guard let self else { return }
                guard let player = self.player else { return }
                player.appendData(pcmData, endFlag: isEnd)
                if !player.isPlayerPlaying {
                    player.startPlay()
                }
            }
        }
    }

    @objc private func playDemo() {
        streamID = UUID()
        let localStreamID = streamID
        
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setPreferredSampleRate(48000)
            try AVAudioSession.sharedInstance().setPreferredIOBufferDuration(0.02)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
        }

        player = PCMPlayer(audioDescription: 48000, channels: 1, framesPerPacket: 1, bitsPerChannel: 16, perPacketDurationMsec: 20) // 采样率固定48k， 通道取决于原数据。//sample-1 channels = 2，  currentTime channels = 1
        player?.resetForNewPlayback()
        decoder.reset()
        // 注意 ope8d-nnvyz.ogg 不是 ogg/opus 格式的，是 ogg/vobis的
        guard let url = Bundle.main.url(forResource: "currentTime", withExtension: "opus") else {
            return
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            guard let handle = try? FileHandle(forReadingFrom: url) else { return }
            defer { try? handle.close() }

            while true {
                if self.streamID != localStreamID { break }
                guard let chunk = try? handle.read(upToCount: 4096) else { break }
                if chunk.isEmpty {
                    self.decoder.appendData(Data(), isEnd: true)
                    break
                }
                self.decoder.appendData(chunk, isEnd: false)
            }
        }
    }
}
