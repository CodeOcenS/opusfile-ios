# 音频文件格式自检（Ogg / Opus）

这个文档记录一个“快速判断某个文件是不是 **Ogg Opus**（libopusfile 可解码）”的检查流程，以及可直接复制运行的 Python 脚本片段。

## 背景：为什么要检查？

- `libopusfile`（`op_open_*` / `op_read`）只支持 **Ogg Opus**（RFC7845）。
- 很多 `.ogg` 文件其实是 **Ogg Vorbis**（会包含 `vorbis` 字样），这种文件用 `libopusfile` 打开会返回 `OP_ENOTFORMAT (-132)`。
- 有些 `.opus` 文件不是 Ogg 容器，而是“裸 Opus 帧”（不以 `OggS` 开头）。这类文件也不能用 `libopusfile`，需要用 `libopus` 自己做 packet/frame 解码。

## 检查流程（人肉版）

1. **是否 Ogg 容器**  
   - 看文件开头 4 个字节是否是 `OggS`。
2. **是否 Ogg Opus**  
   - 文件中是否能找到 `OpusHead`、`OpusTags`（至少应有 `OpusHead`）。
   - 严格一点：解析 Ogg 的第一个 packet，是否就是 `OpusHead`。
3. **解析 OpusHead（可选但很有用）**  
   - `channels`：声道数（1/2 常见）
   - `input_sample_rate`：写在 OpusHead 里的采样率提示（很多文件是 48000）
   - 注意：`libopusfile` 的 `op_read()` 输出 PCM 采样率始终是 **48000Hz**（库行为），需要 16k 的话要自己 downsample。

## 可以下载opus的地方

https://getsamplefiles.com/sample-audio-files/opus

https://filesamples.com/formats/opus

## 一键检查脚本（复制即用）

仓库里已经放了脚本，直接传入文件路径即可：

```bash
python3 tools/check_ogg_opus.py /path/to/your.opus
```

示例（检查项目里的 sample-1.opus）：

```bash
python3 tools/check_ogg_opus.py AnySwift/sample-1.opus
```

退出码（便于脚本化）：

```bash
# 0: OGG_OPUS_OK
# 1: NOT_OGG
# 2: FILE_NOT_FOUND / 其他参数错误
# 3: OGG_BUT_NOT_OPUS（常见是 Ogg Vorbis）
```

## 常见结论速查

- `is_ogg = False`：不是 Ogg 容器，`libopusfile` 不能用。
- `is_ogg = True` 但 `first packet is NOT OpusHead`：不是 Ogg Opus（常见是 Ogg Vorbis），`libopusfile` 打开会 `-132`。
- `OpusHead parsed` 能打印出来：就是标准 Ogg Opus，可用 `op_open_file/op_open_callbacks/op_open_memory + op_read` 解码。
