cmake_minimum_required(VERSION 3.15)
project(LibOgg_iOS)

include(ExternalProject)

set(LIBOGG_DIR "${CMAKE_SOURCE_DIR}/libogg-1.3.6")

if(NOT EXISTS ${LIBOGG_DIR})
    message(FATAL_ERROR "找不到 libogg 源码目录: ${LIBOGG_DIR}")
endif()

message(STATUS "配置 LibOgg for iOS...")

# 定义库的输出路径：这里使用 CMAKE_BINARY_DIR，它对应 build/build_xxx/
set(OUTPUT_DIR ${CMAKE_BINARY_DIR}/lib)

# 构建 LibOgg
ExternalProject_Add(libogg
    SOURCE_DIR ${LIBOGG_DIR}
    PREFIX ${CMAKE_BINARY_DIR}/ogg
    CMAKE_ARGS
        -DCMAKE_TOOLCHAIN_FILE=${CMAKE_SOURCE_DIR}/cmake/ios.toolchain.cmake
        -DCMAKE_BUILD_TYPE=Release
        -DBUILD_SHARED_LIBS=OFF
        # 关键：将库输出到当前构建目录下的 lib 文件夹
        # 例如：build/build_ios_arm64/lib/libogg.a
        -DCMAKE_ARCHIVE_OUTPUT_DIRECTORY=${OUTPUT_DIR}
    
    # 移除 INSTALL_COMMAND，不做额外操作
    BUILD_COMMAND cmake --build . --config Release
)
