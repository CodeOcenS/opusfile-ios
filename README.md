# opusfile

本仓库用于在 iOS 上集成opusfile 解析ogg/opus音频（实时流）为PCM。

包含以下库的iOS 交叉编译：
- `libogg`：Ogg 容器格式解析库
- `Opus`：Opus 音频编码库
- `opusfile`：Opus 音频文件解析库
ogg/opus 解析
PCM播放


## 目录说明

### libs/

Ogg/Opus 相关底层库源码 + iOS 交叉编译脚本，并产出可直接被 Xcode/Swift 使用的 `.xcframework`。

- `libs/libogg/`
  - `libogg-1.3.6/`：libogg 源码
  - `create_xcframework.sh`：编译并生成 `libogg.xcframework`
- `libs/opus/`
  - `opus/`：libopus 源码
  - `create_xcframework.sh`：编译并生成 `Opus.xcframework`
    - 脚本包含“兼容头文件布局”的处理：保留 `Headers/opus/*.h` 的同时，在 `Headers/` 根目录生成同名扁平头文件与 `libopus.h`（用于避免上游头文件 `#include <opus_multistream.h>` 这类写法时需要额外配置 include 路径）
- `libs/opusfile/`
  - `opusfile-v0.12/`：libopusfile 源码
  - `create_xcframework.sh`：编译并生成 `opusfile.xcframework`
- `libs/ios.toolchain.cmake`
  - iOS CMake toolchain（真机/模拟器、多架构编译支持）

> 通过libs/opusfile/create_xcframework.sh 编译并生成相关库，最后将产物复制到AnySwift/AnySwift/Frameworks/ 目录下。

### AnySwift/

Swift 示例工程：封装 Ogg/Opus（opusfile）解析为 PCM，并提供播放示例。

- `AnySwift/AnySwift.xcodeproj`：iOS App 工程
- `AnySwift/AnySwift/OggOpusDecoder.swift`：Ogg/Opus 解码为 PCM（`import opusfile`）
- `AnySwift/AnySwift/PCMPlayer.swift`：PCM 播放器
- `AnySwift/AnySwift/SampleAudio/`：示例音频文件（`.ogg/.opus`）
- `AnySwift/AnySwift/*.xcframework`：工程使用的本地 XCFramework 产物（libogg / Opus / opusfile）

### AnySwiftPod

swift 通过pod 集成。

#### cocoapod 集成报错 找不到opusfile

需要在目标target的Build Settings 的FRAMEWORK_SEARCH_PATHS 和 HEADER_SEARCH_PATHS 都设置 `$(inherited)`

`$(inherited)`: **“不仅搜索我当前 Target 自己指定的路径，还要把上一级（Project 或 xcconfig）里配置的搜索路径也继承过来用。”**
