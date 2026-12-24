# Unit tests and benchmarks for DSP ENGINE

add_executable(unit_tests
    unit_tests.cpp
)
target_include_directories(unit_tests PRIVATE
    ${CMAKE_SOURCE_DIR}/include
    ${CMAKE_SOURCE_DIR}/src
    ${CMAKE_CURRENT_SOURCE_DIR}
)
target_link_libraries(unit_tests PRIVATE dsp_engine)
# Tests use C++ exceptions for assertions; retain the legacy suite's engine build flags.
if(NOT MSVC)
    target_compile_options(unit_tests PRIVATE -fexceptions -frtti)
endif()

# On Windows the shared DLL must sit next to the exe or PATH must include it.
if(WIN32 AND TARGET dsp_engine)
    add_custom_command(TARGET unit_tests POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy_if_different
            $<TARGET_FILE:dsp_engine>
            $<TARGET_FILE_DIR:unit_tests>
        COMMENT "Copy dsp_engine.dll next to unit_tests"
    )
endif()

add_test(NAME unit_tests COMMAND unit_tests)

# Compile the calibration validator in strict floating-point mode independently:
# the DSP engine and legacy suite intentionally use fast-math optimizations.
add_executable(acoustic_calibration_tests
    acoustic_calibration_tests.cpp
)
target_include_directories(acoustic_calibration_tests PRIVATE
    ${CMAKE_SOURCE_DIR}/include
    ${CMAKE_SOURCE_DIR}/src
    ${CMAKE_CURRENT_SOURCE_DIR}
)
target_link_libraries(acoustic_calibration_tests PRIVATE dsp_engine)
if(NOT MSVC)
    target_compile_options(acoustic_calibration_tests PRIVATE -fno-fast-math)
endif()
add_test(NAME acoustic_calibration_tests COMMAND acoustic_calibration_tests)

set_tests_properties(unit_tests PROPERTIES TIMEOUT 30)

add_executable(benchmarks
    benchmarks.cpp
)
target_include_directories(benchmarks PRIVATE
    ${CMAKE_SOURCE_DIR}/include
    ${CMAKE_SOURCE_DIR}/src
)
target_link_libraries(benchmarks PRIVATE dsp_engine)

if(WIN32 AND TARGET dsp_engine)
    add_custom_command(TARGET benchmarks POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy_if_different
            $<TARGET_FILE:dsp_engine>
            $<TARGET_FILE_DIR:benchmarks>
        COMMENT "Copy dsp_engine.dll next to benchmarks"
    )
endif()

# Updated Psychic section-transition detector regression test. The detector is
# consumed only by AdaptiveTrackScanSession on host/background analysis paths.
add_executable(track_section_transition_detector_tests
    track_section_transition_detector_tests.cpp
)
target_include_directories(track_section_transition_detector_tests PRIVATE
    ${CMAKE_SOURCE_DIR}/src
)
if(NOT MSVC)
    target_compile_options(track_section_transition_detector_tests PRIVATE
        -fexceptions -frtti -fno-fast-math
    )
endif()
add_test(NAME track_section_transition_detector_tests
    COMMAND track_section_transition_detector_tests
)

# Psychic output-route policy is independent of Resonate's legacy policy header.
add_executable(psychic_output_device_intelligence_tests
    psychic_output_device_intelligence_tests.cpp
)
target_include_directories(psychic_output_device_intelligence_tests PRIVATE
    ${CMAKE_SOURCE_DIR}/src
)
if(NOT MSVC)
    target_compile_options(psychic_output_device_intelligence_tests PRIVATE
        -fexceptions -frtti -fno-fast-math
    )
endif()
add_test(NAME psychic_output_device_intelligence_tests
    COMMAND psychic_output_device_intelligence_tests
)

# Exercise the public Psychic route-classification ABI, including argument
# validation and conversion of platform evidence into the exported profile.
add_executable(psychic_output_device_c_api_tests
    psychic_output_device_c_api_tests.cpp
)
target_include_directories(psychic_output_device_c_api_tests PRIVATE
    ${CMAKE_SOURCE_DIR}/include
)
target_link_libraries(psychic_output_device_c_api_tests PRIVATE dsp_engine)
if(NOT MSVC)
    target_compile_options(psychic_output_device_c_api_tests PRIVATE
        -fno-fast-math
    )
endif()
add_test(NAME psychic_output_device_c_api_tests
    COMMAND psychic_output_device_c_api_tests
)

# Psychic's evidence-limited bass character classifier consumes the existing
# shared TrackAnalysisSummary; it does not alter Resonate's scan ABI or labels.
add_executable(psychic_bass_character_intelligence_tests
    psychic_bass_character_intelligence_tests.cpp
)
target_include_directories(psychic_bass_character_intelligence_tests PRIVATE
    ${CMAKE_SOURCE_DIR}/src
)
if(NOT MSVC)
    target_compile_options(psychic_bass_character_intelligence_tests PRIVATE
        -fexceptions -frtti -fno-fast-math
    )
endif()
add_test(NAME psychic_bass_character_intelligence_tests
    COMMAND psychic_bass_character_intelligence_tests
)

# Validate the public C ABI for Psychic's evidence-limited bass classifier.
add_executable(psychic_bass_character_c_api_tests
    psychic_bass_character_c_api_tests.cpp
)
target_include_directories(psychic_bass_character_c_api_tests PRIVATE
    ${CMAKE_SOURCE_DIR}/include
)
target_link_libraries(psychic_bass_character_c_api_tests PRIVATE dsp_engine)
if(NOT MSVC)
    target_compile_options(psychic_bass_character_c_api_tests PRIVATE
        -fno-fast-math
    )
endif()
add_test(NAME psychic_bass_character_c_api_tests
    COMMAND psychic_bass_character_c_api_tests
)


# Bounded Tonal PCM-window API. This runs only in the native test target;
# production calls are reserved for the offline/background analysis bridge.
add_executable(tonal_pcm_window_tests
    tonal_pcm_window_tests.cpp
)
target_include_directories(tonal_pcm_window_tests PRIVATE
    ${CMAKE_SOURCE_DIR}/include
    ${CMAKE_SOURCE_DIR}/src
    ${CMAKE_CURRENT_SOURCE_DIR}
)
target_link_libraries(tonal_pcm_window_tests PRIVATE dsp_engine)
if(NOT MSVC)
    target_compile_options(tonal_pcm_window_tests PRIVATE -fno-fast-math)
endif()
add_test(NAME tonal_pcm_window_tests COMMAND tonal_pcm_window_tests)
