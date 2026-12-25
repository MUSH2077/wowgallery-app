cmake_minimum_required(VERSION 3.22.1)
project(wowgallery_js C)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_VISIBILITY_PRESET hidden)

set(QUICKJS_DIR "${CMAKE_CURRENT_LIST_DIR}/../../../third_party/quickjs/src"
    CACHE PATH "Path to unpacked QuickJS upstream sources")

set(WG_JS_SOURCES
    "${CMAKE_CURRENT_LIST_DIR}/wg_js_quickjs.c"
)

if(EXISTS "${QUICKJS_DIR}/quickjs.c")
    list(APPEND WG_JS_SOURCES
        "${QUICKJS_DIR}/quickjs.c"
        "${QUICKJS_DIR}/libregexp.c"
        "${QUICKJS_DIR}/libunicode.c"
        "${QUICKJS_DIR}/cutils.c"
    )
    if(EXISTS "${QUICKJS_DIR}/dtoa.c")
        list(APPEND WG_JS_SOURCES "${QUICKJS_DIR}/dtoa.c")
    endif()
    add_library(wowgallery_js SHARED ${WG_JS_SOURCES})
    target_compile_definitions(wowgallery_js PRIVATE
        WG_HAS_QUICKJS=1
        CONFIG_VERSION="2026-06-04"
        _GNU_SOURCE
    )
    target_include_directories(wowgallery_js PRIVATE "${QUICKJS_DIR}")
else()
    add_library(wowgallery_js SHARED ${WG_JS_SOURCES})
endif()

target_include_directories(wowgallery_js PUBLIC "${CMAKE_CURRENT_LIST_DIR}")
target_compile_options(wowgallery_js PRIVATE -Os -ffunction-sections -fdata-sections -Wno-unused-parameter -Wno-sign-compare)
target_link_options(wowgallery_js PRIVATE -Wl,--gc-sections -Wl,-z,max-page-size=16384)
target_link_libraries(wowgallery_js PRIVATE m)
