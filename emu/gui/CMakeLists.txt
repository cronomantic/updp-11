# The desktop application of the uPDP-11 emulator (Qt 6 Widgets), docs/emu.md.
# The emulator's core (emu/src) is the same C code as the command line one;
# the sound goes through SDL3. tools/emu.py --gui builds it and starts it.
cmake_minimum_required(VERSION 3.20)
project(updp11gui LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_C_STANDARD 11)
set(CMAKE_AUTOMOC ON)
if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE Release)
endif()

find_package(Qt6 REQUIRED COMPONENTS Widgets)
find_package(SDL3 REQUIRED CONFIG)

set(SRC ${CMAKE_CURRENT_SOURCE_DIR}/../src)
set(CORE
    ${SRC}/cpu.c ${SRC}/config.c ${SRC}/machine.c ${SRC}/devices.c ${SRC}/periph.c
    ${SRC}/serial.c ${SRC}/storage.c ${SRC}/board.c ${SRC}/dis.c ${SRC}/machine_exact.c
    ${SRC}/cc_fetch.c ${SRC}/cc_decode.c ${SRC}/cc_core.c ${SRC}/cc_mem.c ${SRC}/ctime.c
    ${SRC}/ct_table.c ${SRC}/profile.c)

add_executable(updp11gui WIN32
    main.cpp emulator.cpp keymap.cpp screen.cpp console.cpp debugger.cpp mainwindow.cpp
    profiles.cpp
    ${CORE})
target_include_directories(updp11gui PRIVATE ${SRC})
target_link_libraries(updp11gui PRIVATE Qt6::Widgets SDL3::SDL3)
if(CMAKE_C_COMPILER_ID MATCHES "GNU|Clang")
    target_compile_options(updp11gui PRIVATE -Wall -Wextra)
endif()

# The test of the emulation layer (no windows): sim/gui_check.py
add_executable(updp11gui_test test_emulator.cpp emulator.cpp keymap.cpp ${CORE})
target_include_directories(updp11gui_test PRIVATE ${SRC})
target_link_libraries(updp11gui_test PRIVATE Qt6::Gui SDL3::SDL3)
