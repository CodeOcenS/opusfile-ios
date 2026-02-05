#!/bin/bash
set -euo pipefail

# ==========================================
# 配置区域
# ==========================================
FRAMEWORK_NAME="opusfile"
LIB_BASENAME="opusfile"
STATIC_LIB_FILENAME="lib${LIB_BASENAME}.a"
SOURCE_DIR="$(pwd)/opusfile-v0.12"
BUILD_ROOT="$(pwd)/build"
INSTALL_ROOT="$(pwd)/install"
XCFRAMEWORK_OUTPUT="$(pwd)/${FRAMEWORK_NAME}.xcframework"

# 依赖库的路径
OGG_DIR="$(pwd)/../libogg"
OPUS_DIR="$(pwd)/../opus"
TOOLCHAIN_FILE="$(pwd)/../ios.toolchain.cmake"

OGG_INSTALL_BASE="${OGG_DIR}/install"
OPUS_INSTALL_BASE="${OPUS_DIR}/install"

GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m'

# ==========================================
# 0. 先编译依赖库 (libogg 和 opus)
# ==========================================
echo -e "${GREEN}>>> 检查并编译基础依赖库...${NC}"

# 编译 libogg
if [ -d "${OGG_DIR}" ]; then
    echo -e "${GREEN}正在进入 libogg 目录并执行编译...${NC}"
    pushd "${OGG_DIR}" > /dev/null
    chmod +x create_xcframework.sh
    ./create_xcframework.sh
    if [ $? -ne 0 ]; then echo -e "${RED}libogg 编译失败${NC}"; exit 1; fi
    popd > /dev/null
else
    echo -e "${RED}错误: 找不到 libogg 目录: ${OGG_DIR}${NC}"
    exit 1
fi

# 编译 opus
if [ -d "${OPUS_DIR}" ]; then
    echo -e "${GREEN}正在进入 opus 目录并执行编译...${NC}"
    pushd "${OPUS_DIR}" > /dev/null
    chmod +x create_xcframework.sh
    ./create_xcframework.sh
    if [ $? -ne 0 ]; then echo -e "${RED}opus 编译失败${NC}"; exit 1; fi
    popd > /dev/null
else
    echo -e "${RED}错误: 找不到 opus 目录: ${OPUS_DIR}${NC}"
    exit 1
fi

echo -e "${GREEN}>>> 依赖库编译完成，开始处理 ${LIB_BASENAME}...${NC}"

# 清理当前项目的旧产物
rm -rf "${BUILD_ROOT}" "${INSTALL_ROOT}" "${XCFRAMEWORK_OUTPUT}"

# ==========================================
# 编译函数
# ==========================================
build_arch() {
    local PLATFORM=$1
    local ARCH=$2
    local BUILD_PATH="${BUILD_ROOT}/${PLATFORM}-${ARCH}"
    local INSTALL_PATH="${INSTALL_ROOT}/${PLATFORM}-${ARCH}"

    # 动态定位当前架构对应的依赖库路径
    local CURRENT_OGG_DIR="${OGG_INSTALL_BASE}/${PLATFORM}-${ARCH}"
    local CURRENT_OPUS_DIR="${OPUS_INSTALL_BASE}/${PLATFORM}-${ARCH}"

    echo -e "${GREEN}正在编译 ${LIB_BASENAME}: [${PLATFORM}] - ${ARCH}${NC}"

    cmake -S "${SOURCE_DIR}" -B "${BUILD_PATH}" \
        -G Xcode \
        -DCMAKE_TOOLCHAIN_FILE="${TOOLCHAIN_FILE}" \
        -DPLATFORM="${PLATFORM}" \
        -DCMAKE_OSX_ARCHITECTURES="${ARCH}" \
        -DCMAKE_INSTALL_PREFIX="${INSTALL_PATH}" \
        -DBUILD_SHARED_LIBS=OFF \
        -DCMAKE_BUILD_TYPE=Release \
        -DOP_DISABLE_HTTP=ON \
        -DCMAKE_XCODE_ATTRIBUTE_ONLY_ACTIVE_ARCH=NO \
        -DOGG_INCLUDE_DIR="${CURRENT_OGG_DIR}/include" \
        -DOGG_LIBRARY="${CURRENT_OGG_DIR}/lib/libogg.a" \
        -DOPUS_INCLUDE_DIR="${CURRENT_OPUS_DIR}/include/opus" \
        -DOPUS_LIBRARY="${CURRENT_OPUS_DIR}/lib/libopus.a"

    cmake --build "${BUILD_PATH}" --config Release --target install
    
    if [ $? -ne 0 ]; then echo -e "${RED}编译失败: ${PLATFORM}-${ARCH}${NC}"; exit 1; fi
}

# 1. 分别编译三个关键架构
build_arch "OS64" "arm64"
build_arch "SIMULATORARM64" "arm64"
build_arch "SIMULATOR64" "x86_64"

# ==========================================
# 2. 合并模拟器架构
# ==========================================
echo -e "${GREEN}合并模拟器静态库...${NC}"
SIM_FAT_DIR="${BUILD_ROOT}/simulator_fat"
mkdir -p "${SIM_FAT_DIR}"

lipo -create \
    "${INSTALL_ROOT}/SIMULATORARM64-arm64/lib/${STATIC_LIB_FILENAME}" \
    "${INSTALL_ROOT}/SIMULATOR64-x86_64/lib/${STATIC_LIB_FILENAME}" \
    -output "${SIM_FAT_DIR}/${STATIC_LIB_FILENAME}"

# ==========================================
# 3. 创建 XCFramework
# ==========================================
echo -e "${GREEN}生成 XCFramework...${NC}"

echo -e "${GREEN}打包为 static .framework（便于 Swift 直接 import ${FRAMEWORK_NAME}）...${NC}"

FRAMEWORK_ROOT="${BUILD_ROOT}/frameworks"
DEVICE_FW_DIR="${FRAMEWORK_ROOT}/iphoneos"
SIM_FW_DIR="${FRAMEWORK_ROOT}/iphonesimulator"
rm -rf "${FRAMEWORK_ROOT}"
mkdir -p "${DEVICE_FW_DIR}" "${SIM_FW_DIR}"

create_static_framework() {
    local OUT_DIR=$1
    local LIB_PATH=$2
    local HEADERS_DIR=$3
    local FW_PATH="${OUT_DIR}/${FRAMEWORK_NAME}.framework"

    rm -rf "${FW_PATH}"
    mkdir -p "${FW_PATH}/Headers" "${FW_PATH}/Modules"

    cp -R "${HEADERS_DIR}/"* "${FW_PATH}/Headers/"
    cp "${LIB_PATH}" "${FW_PATH}/${FRAMEWORK_NAME}"

    cat > "${FW_PATH}/Modules/module.modulemap" <<EOF
framework module ${FRAMEWORK_NAME} {
  umbrella header "opusfile.h"
  export *
  module * { export * }
}
EOF
}

create_static_framework \
    "${DEVICE_FW_DIR}" \
    "${INSTALL_ROOT}/OS64-arm64/lib/${STATIC_LIB_FILENAME}" \
    "${INSTALL_ROOT}/OS64-arm64/include"

create_static_framework \
    "${SIM_FW_DIR}" \
    "${SIM_FAT_DIR}/${STATIC_LIB_FILENAME}" \
    "${INSTALL_ROOT}/SIMULATORARM64-arm64/include"

xcodebuild -create-xcframework \
    -framework "${DEVICE_FW_DIR}/${FRAMEWORK_NAME}.framework" \
    -framework "${SIM_FW_DIR}/${FRAMEWORK_NAME}.framework" \
    -output "${XCFRAMEWORK_OUTPUT}"

echo -e "${GREEN}成功! XCFramework 已生成: ${XCFRAMEWORK_OUTPUT}${NC}"
