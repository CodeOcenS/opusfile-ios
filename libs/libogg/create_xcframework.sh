#!/bin/bash

# ==========================================
# 配置区域
# ==========================================
LIB_NAME="libogg"
SOURCE_DIR="$(pwd)/libogg-1.3.6"
BUILD_ROOT="$(pwd)/build"
INSTALL_ROOT="$(pwd)/install"
XCFRAMEWORK_OUTPUT="$(pwd)/${LIB_NAME}.xcframework"
TOOLCHAIN_FILE="$(pwd)/../ios.toolchain.cmake"

GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m'

# 检查环境
if [ ! -d "${SOURCE_DIR}" ]; then echo -e "${RED}找不到源码目录${NC}"; exit 1; fi
if [ ! -f "${TOOLCHAIN_FILE}" ]; then echo -e "${RED}找不到 toolchain${NC}"; exit 1; fi

# 彻底清理
rm -rf "${BUILD_ROOT}" "${INSTALL_ROOT}" "${XCFRAMEWORK_OUTPUT}"

# ==========================================
# 编译函数
# ==========================================
build_arch() {
    local PLATFORM=$1
    local ARCH=$2
    local BUILD_PATH="${BUILD_ROOT}/${PLATFORM}-${ARCH}"
    local INSTALL_PATH="${INSTALL_ROOT}/${PLATFORM}-${ARCH}"

    echo -e "${GREEN}正在编译: [${PLATFORM}] - ${ARCH}${NC}"

    cmake -S "${SOURCE_DIR}" -B "${BUILD_PATH}" \
        -G Xcode \
        -DCMAKE_TOOLCHAIN_FILE="${TOOLCHAIN_FILE}" \
        -DPLATFORM="${PLATFORM}" \
        -DCMAKE_OSX_ARCHITECTURES="${ARCH}" \
        -DCMAKE_INSTALL_PREFIX="${INSTALL_PATH}" \
        -DBUILD_SHARED_LIBS=OFF \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_XCODE_ATTRIBUTE_ONLY_ACTIVE_ARCH=NO

    cmake --build "${BUILD_PATH}" --config Release --target install
    
    if [ $? -ne 0 ]; then echo -e "${RED}编译失败${NC}"; exit 1; fi
}

# 1. 编译真机
build_arch "OS64" "arm64"

# 2. 编译模拟器 (M1/M2 Mac)
build_arch "SIMULATORARM64" "arm64"

# 3. 编译模拟器 (Intel Mac)
build_arch "SIMULATOR64" "x86_64"

# ==========================================
# 合并与封装
# ==========================================
echo -e "${GREEN}合并模拟器库并创建 XCFramework...${NC}"

DEVICE_LIB="${INSTALL_ROOT}/OS64-arm64/lib/${LIB_NAME}.a"
SIM_ARM64_LIB="${INSTALL_ROOT}/SIMULATORARM64-arm64/lib/${LIB_NAME}.a"
SIM_X86_LIB="${INSTALL_ROOT}/SIMULATOR64-x86_64/lib/${LIB_NAME}.a"
HEADERS_DIR="${INSTALL_ROOT}/OS64-arm64/include"

# 合并模拟器架构 (lipo)
SIM_FAT_DIR="${BUILD_ROOT}/simulator_fat"
mkdir -p "${SIM_FAT_DIR}"
lipo -create "${SIM_ARM64_LIB}" "${SIM_X86_LIB}" -output "${SIM_FAT_DIR}/${LIB_NAME}.a"

# 生成 XCFramework
xcodebuild -create-xcframework \
    -library "${DEVICE_LIB}" \
    -headers "${HEADERS_DIR}" \
    -library "${SIM_FAT_DIR}/${LIB_NAME}.a" \
    -headers "${HEADERS_DIR}" \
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

echo -e "${GREEN}完成! 结果保存在: ${XCFRAMEWORK_OUTPUT}${NC}"
