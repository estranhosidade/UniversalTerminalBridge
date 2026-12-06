cmake_minimum_required(VERSION 3.24)
project(UniversalTerminalBridge LANGUAGES C CXX)

if(NOT WIN32 OR NOT MSVC)
    message(FATAL_ERROR "UniversalTerminalBridge native components require Windows and MSVC (Visual Studio 2022 C++ tools).")
endif()

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

find_program(MIDL_EXECUTABLE midl REQUIRED)
set(GENERATED_DIR "${CMAKE_CURRENT_BINARY_DIR}/midl")
file(MAKE_DIRECTORY "${GENERATED_DIR}")

set(MIDL_HEADER "${GENERATED_DIR}/TerminalHandoff.h")
set(MIDL_IID "${GENERATED_DIR}/TerminalHandoff_i.c")
set(MIDL_PROXY "${GENERATED_DIR}/TerminalHandoff_p.c")
set(MIDL_DLLDATA "${GENERATED_DIR}/dlldata.c")

add_custom_command(
    OUTPUT "${MIDL_HEADER}" "${MIDL_IID}" "${MIDL_PROXY}" "${MIDL_DLLDATA}"
    COMMAND "${MIDL_EXECUTABLE}"
        /nologo /env x64 /robust /Oicf
        /h TerminalHandoff.h
        /iid TerminalHandoff_i.c
        /proxy TerminalHandoff_p.c
        /dlldata dlldata.c
        /out "${GENERATED_DIR}"
        "${CMAKE_CURRENT_SOURCE_DIR}/idl/TerminalHandoff.idl"
    DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/idl/TerminalHandoff.idl"
    VERBATIM
)

add_custom_target(GenerateTerminalHandoffIdl DEPENDS
    "${MIDL_HEADER}" "${MIDL_IID}" "${MIDL_PROXY}" "${MIDL_DLLDATA}")

add_library(UniversalTerminalBridgeProxy SHARED
    "${MIDL_IID}"
    "${MIDL_PROXY}"
    src/proxy_dllmain.c
    src/UniversalTerminalBridgeProxy.def
)
add_dependencies(UniversalTerminalBridgeProxy GenerateTerminalHandoffIdl)
target_include_directories(UniversalTerminalBridgeProxy PRIVATE "${GENERATED_DIR}")
target_compile_definitions(UniversalTerminalBridgeProxy PRIVATE REGISTER_PROXY_DLL)
target_link_libraries(UniversalTerminalBridgeProxy PRIVATE rpcrt4 rpcns4 oleaut32 uuid)
set_target_properties(UniversalTerminalBridgeProxy PROPERTIES
    OUTPUT_NAME "UniversalTerminalBridgeProxy"
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/out/$<CONFIG>"
    LIBRARY_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/out/$<CONFIG>"
)

add_executable(UniversalTerminalBridgeHost WIN32
    src/BridgeHost.cpp
    "${MIDL_IID}"
)
add_dependencies(UniversalTerminalBridgeHost GenerateTerminalHandoffIdl)
target_include_directories(UniversalTerminalBridgeHost PRIVATE "${GENERATED_DIR}")
target_compile_definitions(UniversalTerminalBridgeHost PRIVATE UNICODE _UNICODE WIN32_LEAN_AND_MEAN NOMINMAX)
target_link_libraries(UniversalTerminalBridgeHost PRIVATE ole32 oleaut32 advapi32 shell32 uuid)
set_target_properties(UniversalTerminalBridgeHost PROPERTIES
    OUTPUT_NAME "UniversalTerminalBridgeHost"
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/out/$<CONFIG>"
)

install(TARGETS UniversalTerminalBridgeHost UniversalTerminalBridgeProxy
    RUNTIME DESTINATION bin
    LIBRARY DESTINATION bin
)
