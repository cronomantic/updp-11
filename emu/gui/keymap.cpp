// keymap.cpp - The PC's keys as PS/2 set 2 codes (keymap.h)
#include "keymap.h"

namespace keymap {
namespace {

// Set 1 (0x100: E0) -> set 2 (0x100: E0)
uint16_t fromSet1(uint16_t s1)
{
    static const uint8_t BASE[0x59] = {
        0x00, 0x76, 0x16, 0x1E, 0x26, 0x25, 0x2E, 0x36, 0x3D, 0x3E, 0x46, 0x45, 0x4E, 0x55, 0x66, 0x0D,
        0x15, 0x1D, 0x24, 0x2D, 0x2C, 0x35, 0x3C, 0x43, 0x44, 0x4D, 0x54, 0x5B, 0x5A, 0x14, 0x1C, 0x1B,
        0x23, 0x2B, 0x34, 0x33, 0x3B, 0x42, 0x4B, 0x4C, 0x52, 0x0E, 0x12, 0x5D, 0x1A, 0x22, 0x21, 0x2A,
        0x32, 0x31, 0x3A, 0x41, 0x49, 0x4A, 0x59, 0x7C, 0x11, 0x29, 0x58, 0x05, 0x06, 0x04, 0x0C, 0x03,
        0x0B, 0x83, 0x0A, 0x01, 0x09, 0x77, 0x7E, 0x6C, 0x75, 0x7D, 0x7B, 0x6B, 0x73, 0x74, 0x79, 0x69,
        0x72, 0x7A, 0x70, 0x71, 0x00, 0x00, 0x61, 0x78, 0x07,
    };
    if (!(s1 & 0x100))
        return s1 < sizeof BASE ? BASE[s1] : 0;
    switch (s1 & 0xFF) {
    case 0x1C: return 0x15A;        // keypad Enter
    case 0x1D: return 0x114;        // right Ctrl
    case 0x35: return 0x14A;        // keypad /
    case 0x38: return 0x111;        // right Alt (AltGr)
    case 0x45: return 0x077;        // Num Lock (Windows marks it E0)
    case 0x47: return 0x16C;        // Home
    case 0x48: return 0x175;        // up
    case 0x49: return 0x17D;        // Page Up
    case 0x4B: return 0x16B;        // left
    case 0x4D: return 0x174;        // right
    case 0x4F: return 0x169;        // End
    case 0x50: return 0x172;        // down
    case 0x51: return 0x17A;        // Page Down
    case 0x52: return 0x170;        // Insert
    case 0x53: return 0x171;        // Delete
    case 0x5B: return 0x11F;        // left Windows
    case 0x5C: return 0x127;        // right Windows
    case 0x5D: return 0x12F;        // Menu
    default: return 0;
    }
}

#if !defined(Q_OS_WIN)
// Linux: evdev code -> set 1 (codes 1-88 are the same)
uint16_t evdevToSet1(quint32 ev)
{
    if (ev >= 1 && ev <= 88)
        return uint16_t(ev);
    switch (ev) {
    case 96: return 0x11C;
    case 97: return 0x11D;
    case 98: return 0x135;
    case 100: return 0x138;
    case 102: return 0x147;
    case 103: return 0x148;
    case 104: return 0x149;
    case 105: return 0x14B;
    case 106: return 0x14D;
    case 107: return 0x14F;
    case 108: return 0x150;
    case 109: return 0x151;
    case 110: return 0x152;
    case 111: return 0x153;
    case 125: return 0x15B;
    case 126: return 0x15C;
    case 127: return 0x15D;
    default: return 0;
    }
}
#endif

// No native code (macOS): the key, on a US layout
uint16_t fromKey(const QKeyEvent *e)
{
    static const uint8_t LETTERS[26] = {
        0x1E, 0x30, 0x2E, 0x20, 0x12, 0x21, 0x22, 0x23, 0x17, 0x24, 0x25, 0x26, 0x32,
        0x31, 0x18, 0x19, 0x10, 0x13, 0x1F, 0x14, 0x16, 0x2F, 0x11, 0x2D, 0x15, 0x2C,
    };
    int k = e->key();
    if (k >= Qt::Key_A && k <= Qt::Key_Z)
        return LETTERS[k - Qt::Key_A];
    if (k >= Qt::Key_1 && k <= Qt::Key_9)
        return uint16_t(0x02 + (k - Qt::Key_1));
    if (k >= Qt::Key_F1 && k <= Qt::Key_F10)
        return uint16_t(0x3B + (k - Qt::Key_F1));
    switch (k) {
    case Qt::Key_0: return 0x0B;
    case Qt::Key_Escape: return 0x01;
    case Qt::Key_Minus: return 0x0C;
    case Qt::Key_Equal: return 0x0D;
    case Qt::Key_Backspace: return 0x0E;
    case Qt::Key_Tab: return 0x0F;
    case Qt::Key_BracketLeft: return 0x1A;
    case Qt::Key_BracketRight: return 0x1B;
    case Qt::Key_Return: return 0x1C;
    case Qt::Key_Enter: return 0x11C;
    case Qt::Key_Control: return 0x1D;
    case Qt::Key_Semicolon: return 0x27;
    case Qt::Key_Apostrophe: return 0x28;
    case Qt::Key_QuoteLeft: return 0x29;
    case Qt::Key_Shift: return 0x2A;
    case Qt::Key_Backslash: return 0x2B;
    case Qt::Key_Comma: return 0x33;
    case Qt::Key_Period: return 0x34;
    case Qt::Key_Slash: return 0x35;
    case Qt::Key_Alt: return 0x38;
    case Qt::Key_Space: return 0x39;
    case Qt::Key_CapsLock: return 0x3A;
    case Qt::Key_F11: return 0x57;
    case Qt::Key_F12: return 0x58;
    case Qt::Key_Home: return 0x147;
    case Qt::Key_Up: return 0x148;
    case Qt::Key_PageUp: return 0x149;
    case Qt::Key_Left: return 0x14B;
    case Qt::Key_Right: return 0x14D;
    case Qt::Key_End: return 0x14F;
    case Qt::Key_Down: return 0x150;
    case Qt::Key_PageDown: return 0x151;
    case Qt::Key_Insert: return 0x152;
    case Qt::Key_Delete: return 0x153;
    default: return 0;
    }
}

// The key as set 1 (0x100: E0)
uint16_t set1(const QKeyEvent *e)
{
    quint32 n = e->nativeScanCode();
    if (!n)
        return fromKey(e);
#if defined(Q_OS_WIN)
    n &= 0x1FF;
    if (n == 0x45)                  // Pause (with E1): not a key of the machine
        return 0;
    return uint16_t(n);
#else
    return n >= 8 ? evdevToSet1(n - 8) : 0;
#endif
}

}  // namespace

uint16_t set2(const QKeyEvent *e)
{
    uint16_t s1 = set1(e);
    return s1 ? fromSet1(s1) : 0;
}

bool isHostKey(const QKeyEvent *e)
{
    return set1(e) == 0x11D;
}

bool isLeftCtrl(const QKeyEvent *e)
{
    return set1(e) == 0x1D;
}

bool isRightAlt(const QKeyEvent *e)
{
    return set1(e) == 0x138;
}

}  // namespace keymap
