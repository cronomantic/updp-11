// test_emulator.cpp - Test of the application's emulation layer (Emulator,
// keymap), without windows: python sim/run.py gui (sim/gui_check.py)
//
//   updp11gui_test --rom F --font F --flash F --sym F --sym F --sd F machine.emu
//
// On the Tang Nano 9K with its firmware: typing into the BASIC, a breakpoint and the
// stop, a step, run to an address, step over, pause and continue, the serial
// console, the SD card swapped and its image written, a reset; and the PC
// keys as PS/2 codes. Prints PASS or the failures.
#include <QFile>
#include <QGuiApplication>
#include <QKeyEvent>
#include <QTemporaryDir>
#include <QThread>
#include <cstdio>

#include "emulator.h"
#include "keymap.h"

namespace {

int failures = 0;

void check(bool ok, const QString &what)
{
    if (!ok) {
        failures++;
        std::printf("FAIL: gui %s\n", what.toLocal8Bit().constData());
        std::fflush(stdout);
    }
}

// Run the event loop (the signals of the emulation thread) until cond or s seconds
template <class F> bool waitFor(F cond, double s)
{
    for (int i = 0; i < int(s * 100); i++) {
        QCoreApplication::processEvents();
        if (cond())
            return true;
        QThread::msleep(10);
    }
    QCoreApplication::processEvents();
    return cond();
}

bool screenHas(Emulator &e, const QString &t)
{
    for (const QString &r : e.screenText())
        if (r.contains(t))
            return true;
    return false;
}

void testKeys()
{
    struct { quint32 native; uint16_t set2; } cases[] = {
#if defined(Q_OS_WIN)
        { 0x1E, 0x1C }, { 0x02, 0x16 }, { 0x1C, 0x5A }, { 0x11C, 0x15A }, { 0x14D, 0x174 },
        { 0x2A, 0x12 }, { 0x138, 0x111 }, { 0x56, 0x61 }, { 0x41, 0x83 }, { 0x145, 0x77 },
#else
        { 0x1E + 8, 0x1C }, { 0x02 + 8, 0x16 }, { 0x1C + 8, 0x5A }, { 96 + 8, 0x15A },
        { 106 + 8, 0x174 }, { 0x2A + 8, 0x12 }, { 100 + 8, 0x111 }, { 0x56 + 8, 0x61 },
#endif
    };
    for (auto &c : cases) {
        QKeyEvent e(QEvent::KeyPress, Qt::Key_unknown, Qt::NoModifier, c.native, 0, 0);
        check(keymap::set2(&e) == c.set2, QStringLiteral("keymap: native %1 gives %2, expected %3")
              .arg(c.native, 0, 16).arg(keymap::set2(&e), 0, 16).arg(c.set2, 0, 16));
    }
    QKeyEvent host(QEvent::KeyPress, Qt::Key_Control, Qt::ControlModifier,
#if defined(Q_OS_WIN)
                   0x11D,
#else
                   97 + 8,
#endif
                   0, 0);
    check(keymap::isHostKey(&host), QStringLiteral("keymap: the right Ctrl is the host key"));
    QKeyEvent mac(QEvent::KeyPress, Qt::Key_A, Qt::NoModifier, 0, 0, 0);
    check(keymap::set2(&mac) == 0x1C, QStringLiteral("keymap: with no native code, A by its key"));
}

}  // namespace

int main(int argc, char **argv)
{
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QGuiApplication app(argc, argv);
    testKeys();

    EmuOptions o;
    QStringList a = app.arguments().mid(1);
    for (int i = 0; i < a.size(); i++) {
        if (a[i] == QLatin1String("--rom")) o.rom = a[++i];
        else if (a[i] == QLatin1String("--font")) o.font = a[++i];
        else if (a[i] == QLatin1String("--flash")) o.flash = a[++i];
        else if (a[i] == QLatin1String("--sym")) o.syms << a[++i];
        else if (a[i] == QLatin1String("--sd")) o.sd = a[++i];
        else o.emu = a[i];
    }
    QTemporaryDir tmp;
    Emulator e;
    QString err;
    if (!e.open(o, &err)) {
        std::printf("FAIL: gui open: %s\n", err.toLocal8Bit().constData());
        return 1;
    }
    QString stopped;
    QByteArray con;
    int frames = 0;
    bool typed = false;
    QObject::connect(&e, &Emulator::stopped, [&](const QString &w) { stopped = w; });
    QObject::connect(&e, &Emulator::consoleOutput, [&](const QByteArray &b) { con += b; });
    QObject::connect(&e, &Emulator::frameReady, [&] { frames++; });
    QObject::connect(&e, &Emulator::typingDone, [&] { typed = true; });
    e.setSpeed(0);
    e.start();

    // the firmware's BASIC, typed into
    check(waitFor([&] { return screenHas(e, QStringLiteral("READY.")); }, 20), QStringLiteral("no READY."));
    check(frames > 0, QStringLiteral("no frames"));
    check(e.canType(), QStringLiteral("the keyboard buffer is not known"));
    e.type("PRINT 6*7\r");
    check(waitFor([&] { return typed && screenHas(e, QStringLiteral(" 42")); }, 20),
          QStringLiteral("typing: PRINT 6*7 does not give 42"));

    // a breakpoint at the console's output routine, then a step and run to
    uint16_t putc = 0;
    check(!sym_lookup(e.symbols(), "P_PUTC", &putc), QStringLiteral("no P_PUTC symbol"));
    e.toggleBreakpoint(putc);
    check(e.breakpoints().contains(putc), QStringLiteral("the breakpoint is not in the list"));
    stopped.clear();
    e.type("PRINT 1\r");
    check(waitFor([&] { return !stopped.isEmpty(); }, 20) && e.isPaused() && e.reg(7) == putc,
          QStringLiteral("breakpoint: %1, PC %2").arg(stopped, Emulator::octHex(e.reg(7))));
    check(stopped.startsWith(QStringLiteral("Breakpoint")), QStringLiteral("reason: %1").arg(stopped));
    int w;
    e.disassemble(putc, &w);
    uint16_t next = uint16_t(putc + 2 * w);
    stopped.clear();
    e.step();
    check(e.reg(7) == next && stopped == QStringLiteral("Step"),
          QStringLiteral("step: PC %1, expected %2 (%3)").arg(Emulator::octHex(e.reg(7)), Emulator::octHex(next), stopped));
    e.toggleBreakpoint(putc);
    check(e.breakpoints().isEmpty(), QStringLiteral("the breakpoint does not go"));
    // run to the output routine again (the rest of the line prints), with no
    // breakpoint of the user's left; then step over until a JSR
    uint16_t to = putc;
    stopped.clear();
    e.runTo(to);
    check(waitFor([&] { return !stopped.isEmpty(); }, 10) && e.reg(7) == to,
          QStringLiteral("run to %1: PC %2 (%3)").arg(Emulator::octHex(to), Emulator::octHex(e.reg(7)), stopped));
    check(e.breakpoints().isEmpty(), QStringLiteral("run to leaves a breakpoint"));
    bool over = false;
    for (int k = 0; k < 200 && !over; k++) {
        uint16_t pc = e.reg(7), ir = 0;
        e.readWord(pc, &ir);
        if ((ir & 0177000) == 0004000) {        // a JSR: all of it
            e.disassemble(pc, &w);
            stopped.clear();
            e.stepOver();
            over = waitFor([&] { return !stopped.isEmpty(); }, 10) && e.reg(7) == uint16_t(pc + 2 * w);
            check(over, QStringLiteral("step over the JSR at %1: PC %2").arg(Emulator::octHex(pc),
                                                                             Emulator::octHex(e.reg(7))));
            over = true;
        } else
            e.step();
    }
    check(over, QStringLiteral("no JSR to step over"));

    // pause and continue
    e.setPaused(false);
    QThread::msleep(100);
    e.setPaused(true);
    uint64_t c1 = e.cycles();
    QThread::msleep(100);
    check(e.cycles() == c1, QStringLiteral("paused, the cycles go on"));
    e.setPaused(false);
    check(waitFor([&] { return e.cycles() > c1 + 1000; }, 5), QStringLiteral("continue: no cycles"));

    // a register and memory
    check(waitFor([&] { return screenHas(e, QStringLiteral("READY.")); }, 10), QStringLiteral("no READY."));

    // the SD card: a new image, SAVE onto it, and out
    QString img = tmp.filePath(QStringLiteral("t.img"));
    {
        QFile f(img);
        f.open(QIODevice::WriteOnly);
        f.resize(8 << 20);
    }
    check(e.swapSd(img, &err) && e.sdImage() == img, QStringLiteral("swap SD: %1").arg(err));
    typed = false;
    e.type("10 PRINT 1\rSAVE \"SD:GUI\"\r");
    check(waitFor([&] { return typed; }, 20), QStringLiteral("typing SAVE"));
    QThread::msleep(1500);
    check(e.swapSd(QString(), &err) && e.sdImage().isEmpty(), QStringLiteral("eject: %1").arg(err));
    QFile f(img);
    f.open(QIODevice::ReadOnly);
    QByteArray head = f.read(16);
    check(head.startsWith("uPB1GUI"), QStringLiteral("the card's image: %1").arg(QString::fromLatin1(head.toHex())));

    // the serial console: what the DL11 sends, and what it receives (the
    // firmware does not use it: the ROM's monitor after a reset with no flash)
    check(e.swapFlash(tmp.filePath(QStringLiteral("blank.img")), &err), QStringLiteral("swap flash: %1").arg(err));
    con.clear();
    e.reset();
    check(waitFor([&] { return con.contains("@"); }, 10), QStringLiteral("the monitor does not write on the console: %1")
          .arg(QString::fromLatin1(con)));
    con.clear();
    e.consoleInput("E 1000\r");
    check(waitFor([&] { return con.contains("001000"); }, 10),
          QStringLiteral("the console's input: %1").arg(QString::fromLatin1(con)));

    e.shutdown();
    if (!failures)
        std::printf("PASS: gui (the emulation layer and the keys)\n");
    return failures ? 1 : 0;
}
