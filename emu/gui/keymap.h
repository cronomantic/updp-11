// keymap.h - The PC's keys as the PS/2 keyboard of the machine, by position
#pragma once

#include <QKeyEvent>
#include <cstdint>

namespace keymap {

// PS/2 scan code set 2 of a key event: the low byte the code, 0x100 the E0
// prefix; 0 if the key has none. From the native scan code (Windows: set 1;
// Linux: the evdev code + 8), so the position counts, not the layout; with
// none (macOS), from the key itself.
uint16_t set2(const QKeyEvent *e);

// Is it the right Ctrl (the host key of the emulator)?
bool isHostKey(const QKeyEvent *e);

// Is it the left Ctrl / the right Alt (AltGr), for the false Ctrl that
// Windows sends with AltGr?
bool isLeftCtrl(const QKeyEvent *e);
bool isRightAlt(const QKeyEvent *e);

}  // namespace keymap
