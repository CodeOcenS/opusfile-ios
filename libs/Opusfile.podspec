Pod::Spec.new do |s|
  s.name             = 'Opusfile'
  s.version          = '0.1.0'
  s.summary          = 'Integration of libogg, opus, and opusfile.'
  s.description      = <<-DESC
TODO: Add long description of the pod here.
                       DESC

  s.homepage         = 'https://github.com/yourname/Opusfile'
  # s.screenshots     = 'www.example.com/screenshots_1', 'www.example.com/screenshots_2'
  s.license          = { :type => 'MIT', :file => 'LICENSE' }
  s.author           = { 'Your Name' => 'your.email@example.com' }
  s.source           = { :git => 'https://github.com/yourname/Opusfile.git', :tag => s.version.to_s }

  # iOS 平台配置，根据你的 xcframework 架构设置
  s.platform         = :ios, '12.0'
  
  # 默认子规约（按需选择，通常集成 opusfile 就需要全部）
  s.default_subspecs = ['opusfile']

  # --- libogg 子规约 ---
  s.subspec 'libogg' do |ogg|
    ogg.vendored_frameworks = 'libogg/libogg.xcframework'
    # 如果你需要暴露头文件给其他库使用，建议保留 preserve_paths
    #ogg.preserve_paths = 'libogg/libogg.xcframework/header/*/*.h'
  end

  # --- opus 子规约 ---
  s.subspec 'opus' do |op|
    op.vendored_frameworks = 'opus/Opus.xcframework'
    op.dependency 'Opusfile/libogg'
  end

  # --- opusfile 子规约 ---
  s.subspec 'opusfile' do |of|
    # 根据你的目录，存在 opusfile.xcframework 和 libopusfile.xcframework
    # 通常集成主框架即可，如果需要两个，可以写成数组形式
    of.vendored_frameworks = 'opusfile/opusfile.xcframework'
    of.dependency 'Opusfile/opus'
    of.dependency 'Opusfile/libogg'
  end
end
