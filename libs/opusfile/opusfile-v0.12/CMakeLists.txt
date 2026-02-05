cmake_minimum_required(VERSION 3.10)
project(opusfile C)

# 1. 禁用不需要的功能
option(OP_DISABLE_HTTP "Disable HTTP support" ON)

# 2. 核心包含路径
# 关键修复：必须包含源码自身的 include 目录，否则找不到 opusfile.h
include_directories(${CMAKE_CURRENT_SOURCE_DIR}/include)

# 依赖项路径 (由脚本传入)
include_directories(${OGG_INCLUDE_DIR})
include_directories(${OPUS_INCLUDE_DIR})

# 3. 源码列表
set(SOURCES
    src/info.c
    src/internal.c
    src/opusfile.c
    src/stream.c
)

if(NOT OP_DISABLE_HTTP)
    list(APPEND SOURCES src/http.c)
    add_definitions(-DOP_ENABLE_HTTP)
endif()

# 4. 创建静态库
add_library(opusfile STATIC ${SOURCES})

# 5. 链接依赖
target_link_libraries(opusfile PRIVATE ${OGG_LIBRARY} ${OPUS_LIBRARY})

# 6. 安装规则
install(TARGETS opusfile ARCHIVE DESTINATION lib)
# 确保安装时将 include 目录下的头文件也拷贝到 install 目录
install(DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}/include/ DESTINATION include FILES_MATCHING PATTERN "*.h")