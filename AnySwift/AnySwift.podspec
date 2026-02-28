Pod::Spec.new do |s|
  s.name             = 'SVRGlass'
  s.version          = '1.1.2'
  s.summary          = 'SVRGlass Core Library'
  s.description      = <<-DESC
SVRGlass Core Library supporting AIChat and Simultaneous audio features.
                       DESC
  s.homepage         = 'https://github.com/your_repo/SVRGlass'
  s.license          = { :type => 'MIT', :file => 'LICENSE' }
  s.author           = { 'Skyworth' => 'contact@skyworth.com' }
  s.source           = { :git => 'file:///Users/skyworth/Documents/SVRGlass-Flutter', :tag => s.version.to_s }
  
  s.ios.deployment_target = '13.0'
  s.swift_version = '6.0'
  
  # 自动创建 GStreamer 软链接
  # 确保在 pod install 时，本地有一个指向系统 GStreamer 的 Frameworks 目录
  s.prepare_command = <<-CMD
    mkdir -p Frameworks
    if [ -d "$HOME/Library/Developer/GStreamer/iPhone.sdk/GStreamer.framework" ]; then
      echo "Creating GStreamer framework symlink..."
      rm -f Frameworks/GStreamer.framework
      ln -s "$HOME/Library/Developer/GStreamer/iPhone.sdk/GStreamer.framework" Frameworks/GStreamer.framework
    else
      echo "error: GStreamer framework 没有在这个目录找到： $HOME/Library/Developer/GStreamer/iPhone.sdk/GStreamer.framework"
      echo "请先安装 GStreamer开发环境"
    fi
  CMD

  # 在 Xcode 编译 SVRGlass 之前检查 GStreamer
  s.script_phase = {
    :name => 'Check GStreamer',
    :script => <<-SCRIPT,
      # 定义 GStreamer 源路径 
      GSTREAMER_SRC="$HOME/Library/Developer/GStreamer/iPhone.sdk/GStreamer.framework" 
      # 定义目标目录 (使用 PODS_TARGET_SRCROOT 定位 Pod 源码根目录)
      TARGET_DIR="${PODS_TARGET_SRCROOT}/Frameworks" 
      # 定义软链接路径 
      TARGET_LINK="$TARGET_DIR/GStreamer.framework" 
      
      # 确保目标目录存在 
      mkdir -p "$TARGET_DIR" 
      
      # 检查 GStreamer 源是否存在 
      if [ -d "$GSTREAMER_SRC" ]; then 
          echo "Creating GStreamer framework symlink..." 
          
          # 如果已存在同名文件或链接，先删除 
          rm -f "$TARGET_LINK" 
          
          # 创建软链接 
          ln -s "$GSTREAMER_SRC" "$TARGET_LINK" 
          
          echo "Success: Linked $GSTREAMER_SRC to $TARGET_LINK" 
      else 
          echo "error: GStreamer framework 没有在这个目录找到： $GSTREAMER_SRC" 
          echo "请先安装 GStreamer开发环境" 
          exit 1 
      fi
    SCRIPT
    :execution_position => :before_compile
  }

  # Build Settings for C++ support
  s.pod_target_xcconfig = {
    'CLANG_CXX_LANGUAGE_STANDARD' => 'c++17',
    'CLANG_CXX_LIBRARY' => 'libc++',
    'SWIFT_OBJC_INTEROP_MODE' => 'objcxx',
    'OTHER_LDFLAGS' => '-ObjC -lresolv -lc++ -framework CoreFoundation -framework Foundation -framework AVFoundation -framework CoreMedia -framework CoreVideo -framework CoreAudio -framework AudioToolbox -framework OpenGLES -framework AssetsLibrary -framework QuartzCore -weak_framework VideoToolBox -framework IOSurface -framework Metal',
    'ENABLE_BITCODE' => 'NO',
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'arm64 x86_64 i386', # Only support physical devices
    'OTHER_SWIFT_FLAGS' => '-cxx-interoperability-mode=default'
  }
  s.user_target_xcconfig = { 
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'arm64 x86_64 i386', # Only support physical devices
    'OTHER_SWIFT_FLAGS' => '-cxx-interoperability-mode=default'
  }
  
  # Default subspec
  s.default_subspec = 'Core'

  # Logger Subspec
  s.subspec 'Logger' do |logger|
    logger.source_files = 'SVRGlass/Logger/**/*.{h,m,mm,swift}'
  end

  # Opus Subspec， 模拟器不支持
  s.subspec 'Opus' do |opus|
    opus.source_files = 'SVRGlass/Opus/**/*.{h,m}'
    opus.vendored_frameworks = 'Frameworks/Opus/Opus.xcframework'
    opus.public_header_files = 'SVRGlass/Opus/**/*.h'
    opus.libraries = 'c++'
  end

  # Core Subspec
  s.subspec 'Core' do |core|
    core.source_files = 'SVRGlass/SVRGlass/**/*.{h,m,mm,swift,c,cpp}'
    core.exclude_files = ['SVRGlass/SVRGlass/**/*.docc', 'SVRGlass/SVRGlass/Sources/GStreamerOC/**/*', 'SVRGlass/SVRGlass/SSZipArchive/**/*', 'SVRGlass/SVRGlass/SVRGlassCopy.h']
    
    # Vendored Libraries (libopus moved to Opus subspec)
    # core.vendored_libraries = 'SVRGlass/SVRGlass/Sources/BES/SmartVoice/lib/libopus.a'
    
    core.public_header_files = 'SVRGlass/SVRGlass/**/*.h'
    
    # Resources
    # core.resources = 'SVRGlass/SVRGlass/Resources/**/*'
    
    # Frameworks and Libraries
    core.frameworks = 'CoreBluetooth', 'Foundation', 'AVFoundation', 'CoreAudio', 'AudioToolbox'
    core.libraries = 'c++', 'z', 'iconv', 'resolv'
    
    # Dependencies
    core.dependency 'SVRGlass/AudioTools'
    core.dependency 'SVRGlass/Logger'
    core.dependency 'SVRGlass/Opus'
    core.dependency 'SSZipArchive'
    
    # Vendored Libraries (moved from dependencies to avoid lookup issues)
    core.vendored_frameworks = 'Frameworks/ble_data_protocol.xcframework', 'Frameworks/GlassAI.xcframework'
    
    # core.dependency 'ble_data_protocol'
    # core.dependency 'QCSDK'
  end

  # AudioTools Subspec
  s.subspec 'AudioTools' do |audio|
    audio.source_files = 'SVRGlass/AudioTools/**/*.{h,m,mm,swift}'
    audio.public_header_files = 'SVRGlass/AudioTools/**/*.h'   
    audio.frameworks = 'AVFoundation', 'CoreMedia', 'CoreVideo', 'CoreAudio', 'AudioToolbox', 'OpenGLES', 'AssetsLibrary', 'QuartzCore', 'IOSurface', 'Metal'
    
    audio.dependency 'SVRGlass/Logger'
  end

  # GStreamer Subspec
  s.subspec 'GStreamer' do |gst|
    gst.source_files = 'SVRGlass/GStreamerOC/**/*.{h,m,mm}'
    gst.private_header_files = 'SVRGlass/GStreamerOC/gst_ios_init.h'
    # 如果使用 macOS 系统安装的 GStreamer (通常在 /Library/Developer/GStreamer/iPhone.sdk) , 通过添加软链接方式指向 Frameworks 目录，因为Cocoapods不支持直接指向外面目录
    gst.vendored_frameworks = 'Frameworks/GStreamer.framework'
    gst.pod_target_xcconfig = { 
      'FRAMEWORK_SEARCH_PATHS' => "$(inherited) \"$(PODS_TARGET_SRCROOT)/Frameworks\"",
      'HEADER_SEARCH_PATHS' => "$(inherited) \"$(PODS_TARGET_SRCROOT)/Frameworks/GStreamer.framework/Headers\"",
      'OTHER_CFLAGS' => '$(inherited) -fno-modules',
      'OTHER_LDFLAGS' => '$(inherited) -lresolv -lc++ -framework CoreFoundation -framework Foundation -framework AVFoundation -framework CoreMedia -framework CoreVideo -framework CoreAudio -framework AudioToolbox -framework OpenGLES -framework AssetsLibrary -framework QuartzCore -weak_framework VideoToolBox -framework IOSurface -framework Metal'
    }
    
    gst.frameworks = 'VideoToolbox', 'CoreMedia', 'AVFoundation', 'AssetsLibrary'
    gst.libraries = 'resolv', 'iconv', 'c++', 'iconv.2'
  end

  s.subspec 'AIChat' do |chat|
    chat.source_files = 'SVRGlass/AIChat/**/*.{h,m,mm,swift}'
    chat.dependency 'SVRGlass/Core'
    chat.dependency 'SVRGlass/AudioTools'
    chat.dependency 'SVRGlass/Logger'
    chat.dependency 'SVRGlass/GStreamer'
  end

  s.subspec 'Simultaneous' do |sim|
    sim.source_files = 'SVRGlass/Simultaneous/**/*.{h,m,mm,swift}'
    sim.dependency 'SVRGlass/Core'
    sim.dependency 'SVRGlass/AudioTools'
    sim.dependency 'SVRGlass/Logger'
    sim.vendored_frameworks = 'Frameworks/webrtc_aecm.xcframework'
    # sim.dependency 'webrtc_aecm'
  end
end
