#!/bin/bash

# ==========================================
# 配置区域
# ==========================================
LIB_NAME="libopus"
SOURCE_DIR="$(pwd)/opus"  # 请确保源码目录名正确
BUILD_ROOT="$(pwd)/build"
INSTALL_ROOT="$(pwd)/install"
XCFRAMEWORK_OUTPUT="$(pwd)/Opus.xcframework"

# 复用 libogg 中的 toolchain 路径
TOOLCHAIN_FILE="$(pwd)/../ios.toolchain.cmake"

GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m'

# 检查环境
if [ ! -d "${SOURCE_DIR}" ]; then echo -e "${RED}错误: 找不到源码目录${NC}"; exit 1; fi
if [ ! -f "${TOOLCHAIN_FILE}" ]; then echo -e "${RED}错误: 找不到 toolchain 文件${NC}"; exit 1; fi

# 清理旧构建
rm -rf "${BUILD_ROOT}" "${INSTALL_ROOT}" "${XCFRAMEWORK_OUTPUT}"

# ==========================================
# 函数: 编译指定架构
# ==========================================
build_arch() {
    local PLATFORM=$1
    local ARCH=$2
    local BUILD_PATH="${BUILD_ROOT}/${PLATFORM}-${ARCH}"
    local INSTALL_PATH="${INSTALL_ROOT}/${PLATFORM}-${ARCH}"

    echo -e "${GREEN}正在编译 Opus: [${PLATFORM}] - ${ARCH} ...${NC}"

    # Opus 专有的 CMake 参数：通常禁用单元测试和浮点操作（如果是为了移动端优化）
    cmake -S "${SOURCE_DIR}" -B "${BUILD_PATH}" \
        -G Xcode \
        -DCMAKE_TOOLCHAIN_FILE="${TOOLCHAIN_FILE}" \
        -DPLATFORM="${PLATFORM}" \
        -DCMAKE_OSX_ARCHITECTURES="${ARCH}" \
        -DCMAKE_INSTALL_PREFIX="${INSTALL_PATH}" \
        -DBUILD_SHARED_LIBS=OFF \
        -DCMAKE_BUILD_TYPE=Release \
        -DOPUS_BUILD_PROGRAMS=OFF \
        -DOPUS_BUILD_TESTING=OFF \
        -DCMAKE_XCODE_ATTRIBUTE_ONLY_ACTIVE_ARCH=NO

    # 编译并安装
    cmake --build "${BUILD_PATH}" --config Release --target install
    
    if [ $? -ne 0 ]; then echo -e "${RED}编译失败: ${PLATFORM}-${ARCH}${NC}"; exit 1; fi
}

# ==========================================
# 1. 开始编译
# ==========================================

# A. 编译真机
build_arch "OS64" "arm64"

# B. 编译模拟器 (M1/M2 Mac)
build_arch "SIMULATORARM64" "arm64"

# C. 编译模拟器 (Intel Mac)
build_arch "SIMULATOR64" "x86_64"

# ==========================================
# 2. 合并与封装
# ==========================================
echo -e "${GREEN}准备合并模拟器库并生成 XCFramework...${NC}"

DEVICE_LIB="${INSTALL_ROOT}/OS64-arm64/lib/libopus.a"
SIM_ARM64_LIB="${INSTALL_ROOT}/SIMULATORARM64-arm64/lib/libopus.a"
SIM_X86_LIB="${INSTALL_ROOT}/SIMULATOR64-x86_64/lib/libopus.a"
HEADERS_DIR="${INSTALL_ROOT}/OS64-arm64/include" # 以真机安装的头文件为准
HEADERS_STAGE="${BUILD_ROOT}/headers_stage"
rm -rf "${HEADERS_STAGE}"
mkdir -p "${HEADERS_STAGE}"
cp -R "${HEADERS_DIR}/." "${HEADERS_STAGE}/"

# ==========================================
# 2.1 兼容头文件布局（不改上游 .h 源码）
# ==========================================
# 目标：
# - 保留标准布局：Headers/opus/*.h（方便 <opus/opus.h> 这种 include）
# - 同时提供扁平 include：Headers/*.h（方便 <opus_multistream.h> 这种 include）
# - 自动生成 umbrella header：Headers/libopus.h（配合 modulemap 中的 umbrella header）
#
# 这样可以让上游头文件保持原样，同时避免工程侧额外配置 Headers/opus 到 HEADER_SEARCH_PATHS。
generate_compat_headers() {
    local headers_dir="$1"
    local opus_dir="${headers_dir}/opus"

    if [ ! -d "${opus_dir}" ]; then
        echo -e "${RED}错误: 未找到 Opus 头文件目录: ${opus_dir}${NC}"
        exit 1
    fi

    # 1) 生成 umbrella header（modulemap 里默认用 ${LIB_NAME}.h）
    cat > "${headers_dir}/${LIB_NAME}.h" <<EOF
#pragma once
#include <opus/opus.h>
#include <opus/opus_multistream.h>
#include <opus/opus_defines.h>
#include <opus/opus_projection.h>
#include <opus/opus_types.h>
EOF

    # 2) 为 opus 子目录下的每个头文件生成一个同名扁平 wrapper
    #    例如：Headers/opus_multistream.h -> #include <opus/opus_multistream.h>
    for header in "${opus_dir}"/*.h; do
        if [ -f "${header}" ]; then
            local base
            base="$(basename "${header}")"
            cat > "${headers_dir}/${base}" <<EOF
#pragma once
#include <opus/${base}>
EOF
        fi
    done
}

generate_compat_headers "${HEADERS_STAGE}"

# 创建临时模拟器 Fat Lib
SIM_FAT_DIR="${BUILD_ROOT}/simulator_fat"
mkdir -p "${SIM_FAT_DIR}"
lipo -create "${SIM_ARM64_LIB}" "${SIM_X86_LIB}" -output "${SIM_FAT_DIR}/libopus.a"

# 生成最终的 XCFramework
xcodebuild -create-xcframework \
    -library "${DEVICE_LIB}" \
    -headers "${HEADERS_STAGE}" \
    -library "${SIM_FAT_DIR}/libopus.a" \
    -headers "${HEADERS_STAGE}" \
    -output "${XCFRAMEWORK_OUTPUT}"
    
# ==========================================
# 4. 自动注入 Module Map (支持 Swift import)
# ==========================================
echo -e "${GREEN}正在为 XCFramework 注入 Module Map...${NC}"

# 定义 modulemap 的内容
# 注意：这里 header 路径是相对于 Headers 目录的
MODULEMAP_CONTENT='framework module '"${LIB_NAME}"' {
    umbrella header "'"${LIB_NAME}"'.h"
    export *
    module * { export * }
}'

# 遍历 XCFramework 下的所有平台目录（例如 ios-arm64, ios-arm64_x86_64-simulator）
for platform_dir in "${XCFRAMEWORK_OUTPUT}"/*/; do
    # 检查是否是目录且包含 Headers 文件夹
    if [ -d "${platform_dir}Headers" ]; then
        echo -e "处理目录: $(basename "${platform_dir}")"
        
        # 1. 创建 Modules 文件夹
        mkdir -p "${platform_dir}Modules"
        
        # 2. 写入 module.modulemap 文件
        echo "${MODULEMAP_CONTENT}" > "${platform_dir}Modules/module.modulemap"
        
        # 3. 检查头文件命名规范
        # 如果你的头文件叫 ogg.h 而库名叫 libogg，这里需要做一个软链接
        # 确保 umbrella header 能够找到主头文件
        if [ ! -f "${platform_dir}Headers/${LIB_NAME}.h" ]; then
            # 尝试寻找可能的头文件并创建一个别名，比如将 ogg.h 链接为 libogg.h
            # 或者你可以根据不同库手动指定主头文件名字
            echo "提示: 未找到 ${LIB_NAME}.h，请检查 umbrella header 配置"
        fi
    fi
done

echo -e "${GREEN}成功! XCFramework 已生成: ${XCFRAMEWORK_OUTPUT}${NC}"
