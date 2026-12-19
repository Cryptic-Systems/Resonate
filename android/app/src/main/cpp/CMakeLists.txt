cmake_minimum_required(VERSION 3.22.1)
project(resonate_dsp LANGUAGES C CXX)

# Resonate owns playback through Media3. Build the upstream DSP processor as a
# shared library, but do not select its standalone AAudio output backend.
set(DSP_BUILD_SHARED ON CACHE BOOL "" FORCE)
set(DSP_BUILD_STATIC OFF CACHE BOOL "" FORCE)
set(DSP_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(DSP_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(DSP_BACKEND_AAUDIO OFF CACHE BOOL "" FORCE)
add_subdirectory(third_party/DSP-ENGINE dsp_engine_upstream)

find_library(log-lib log)

add_library(dsp_jni SHARED dsp_engine_jni.cpp)
target_include_directories(dsp_jni PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/third_party/DSP-ENGINE/include
    ${CMAKE_CURRENT_SOURCE_DIR}/third_party/DSP-ENGINE/src
)
target_compile_features(dsp_jni PRIVATE cxx_std_17)
target_compile_options(dsp_jni PRIVATE -O2 -fPIC -fno-exceptions -fno-rtti)
target_link_libraries(dsp_jni PRIVATE dsp_engine ${log-lib})


# Pinned LAME 3.100 encoder-only shared-library build. Keeping LAME in its own
# replaceable .so avoids embedding it into the JNI bridge. MPGLIB is excluded.
include(FetchContent)
FetchContent_Declare(
    lame_3100
    URL https://deb.debian.org/debian/pool/main/l/lame/lame_3.100.orig.tar.gz
    URL_HASH SHA256=ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e
)
FetchContent_GetProperties(lame_3100)
if(NOT lame_3100_POPULATED)
    FetchContent_Populate(lame_3100)
endif()

file(GLOB LAME_ENCODER_SOURCES CONFIGURE_DEPENDS
    "${lame_3100_SOURCE_DIR}/libmp3lame/*.c"
)
list(FILTER LAME_ENCODER_SOURCES EXCLUDE REGEX "/mpglib_interface\\.c$")

add_library(lame_mp3 SHARED ${LAME_ENCODER_SOURCES})
target_include_directories(lame_mp3 PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/lame_config"
    "${lame_3100_SOURCE_DIR}/include"
    "${lame_3100_SOURCE_DIR}/libmp3lame"
)
target_compile_definitions(lame_mp3 PRIVATE HAVE_CONFIG_H)
target_compile_options(lame_mp3 PRIVATE -w -ffp-contract=off)
set_target_properties(lame_mp3 PROPERTIES
    POSITION_INDEPENDENT_CODE ON
    C_VISIBILITY_PRESET default
)

add_library(lame_jni SHARED lame_jni.cpp)
target_include_directories(lame_jni PRIVATE
    "${lame_3100_SOURCE_DIR}/include"
)
target_compile_features(lame_jni PRIVATE cxx_std_17)
target_compile_options(lame_jni PRIVATE -O2 -fPIC -fvisibility=hidden -fno-exceptions -fno-rtti)
set_target_properties(lame_jni PROPERTIES
    CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN ON
)
find_library(m-lib m)
target_link_libraries(lame_mp3 PRIVATE ${m-lib})
target_link_libraries(lame_jni PRIVATE lame_mp3 ${m-lib})
