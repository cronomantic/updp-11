// emulator.h - The machine running in its own thread, for the windows
//
// The emulation thread runs the machine a millisecond of emulated time at a
// time, holding the mutex meanwhile; between slices it feeds the console and
// the typed text, takes the sound and the picture, and holds back to the
// chosen speed. The windows call the public functions from their own thread:
// each takes the mutex for a moment. A HALT, a breakpoint or a watchpoint
// pause the machine (stopped()).
#pragma once

#include <QByteArray>
#include <QElapsedTimer>
#include <QFile>
#include <QImage>
#include <QList>
#include <QMutex>
#include <QObject>
#include <QSet>
#include <QString>
#include <QStringList>
#include <QThread>
#include <QWaitCondition>

#include "core.h"

struct SDL_AudioStream;

struct EmuOptions {
    QString emu;                // the machine file (.emu)
    QString rom, font;          // prepared by tools/emu.py
    QString flash, sd;          // images (empty: none / the slot empty)
    bool sdsc = false;          // the card is an SDSC one
    QStringList syms;           // symbol files for the debugger
    QStringList sets;           // changes to the machine file (cfg_set)
};

class Emulator : public QObject {
    Q_OBJECT

public:
    explicit Emulator(QObject *parent = nullptr);
    ~Emulator() override;

    bool open(const EmuOptions &o, QString *err);   // before start()
    void start();
    void shutdown();                                // the thread ends, the images are saved

    // What the machine has
    QString name() const { return name_; }
    long clockHz() const { return m_.clock_hz; }
    bool hasScreen() const { return vga_ != nullptr; }
    bool hasKeyboard() const { return kbd_ != nullptr; }
    bool hasSound() const { return snd_ != nullptr || aud_ != nullptr; }
    bool hasConsole() const { return con_ != nullptr; }
    bool hasSwitches() const { return swr_ != nullptr; }
    bool hasButton() const { return buttons_ != 0; }
    bool hasSd() const { return hasSd_; }
    bool hasFlash() const { return hasFlash_; }
    bool canType() const { return kbBuf_ != 0; }    // the firmware's keyboard buffer
    int ledCount() const { return ledCount_; }

    // Running
    void setPaused(bool p);
    bool isPaused() const;
    void setSpeed(int percent);                     // 0: as fast as it goes
    int speed() const { return speed_; }
    void reset();                                   // power-on reset
    QString exec(const QString &path);              // reset and run a .px ("" or the error)

    // Input
    void key(uint16_t set2, bool down);             // PS/2 set 2 (0x100: E0 prefix)
    void button(bool down);                         // the board's button(s)
    void consoleInput(const QByteArray &b);         // to the DL11
    void type(const QByteArray &codes);             // into the keyboard buffer
    bool typing() const;
    void stopTyping();

    // Devices
    bool swapSd(const QString &image, QString *err);        // empty: eject
    bool swapFlash(const QString &image, QString *err);
    QString sdImage() const;
    QString flashImage() const;
    void setSwitches(uint16_t v);
    uint16_t switches() const;
    uint16_t display() const;
    uint32_t leds() const;
    bool startWav(const QString &path, QString *err);
    void stopWav();
    bool recording() const;
    QImage frame() const;                           // the last picture, 640 x 480
    QStringList screenText() const;                 // the VGA's 30 rows of 40 (tests)

    // Debugger (the views call them; changes only make sense while paused)
    const symtab_t *symbols() const { return &sym_; }
    QString disassemble(uint16_t a, int *words) const;
    bool readWord(uint16_t a, uint16_t *v) const;   // no side effects (not the I/O page)
    bool writeWord(uint16_t a, uint16_t v);
    uint16_t reg(int n) const;                      // 0-7, 8 = PSW
    void setReg(int n, uint16_t v);
    uint64_t cycles() const;
    uint64_t instructions() const;
    void step();
    void stepOver();
    void runTo(uint16_t a);
    void toggleBreakpoint(uint16_t a);
    bool isBreakpoint(uint16_t a) const;
    QList<uint16_t> breakpoints() const;
    void clearBreakpoints();
    QString reason() const;                         // of the last stop

    // For the views: an address as "001234 (029C)" and its symbol
    static QString octHex(uint16_t v);
    QString symbolAt(uint16_t a) const;             // "name" or "name+12", or ""

signals:
    void frameReady();
    void consoleOutput(const QByteArray &b);
    void stopped(const QString &why);
    void resumed();
    void statsChanged(double mhz, double percent);
    void ledsChanged(uint32_t leds);
    void typingDone();
    void storageChanged();

private:
    class Worker : public QThread {
    public:
        explicit Worker(Emulator *e) : e_(e) {}
    protected:
        void run() override { e_->loop(); }
    private:
        Emulator *e_;
    };

    static void conOut(void *ctx, uint8_t ch);
    void loop();
    void afterSlice();                              // with the mutex
    void feedTyping();
    void takeSound();
    void stopAt(const QString &why);                // with the mutex
    void setBp(uint16_t a, bool on);
    void setTemp(uint16_t a);

    mutable QMutex mtx_;
    QWaitCondition wake_;
    Worker *thread_ = nullptr;
    machine_t m_{};
    bool opened_ = false;
    symtab_t sym_{};
    QString name_;
    EmuOptions opt_;

    device_t *vga_ = nullptr, *kbd_ = nullptr, *snd_ = nullptr, *con_ = nullptr, *swr_ = nullptr;
    device_t *aud_ = nullptr;               // sound by samples: its stereo mix replaces snd_'s
    struct Gpio { device_t *d; uint16_t led, button; };
    QList<Gpio> gpio_;
    uint16_t buttons_ = 0;
    int ledCount_ = 0;
    uint32_t ledsShown_ = 0;
    bool hasSd_ = false, hasFlash_ = false;

    volatile int stopFlag_ = 0;
    bool paused_ = false, quit_ = false, resync_ = true;
    int speed_ = 100;
    QString reason_;

    QByteArray conOut_, conIn_;
    QByteArray typeQ_;
    uint16_t kbBuf_ = 0, kbHead_ = 0, kbTail_ = 0;

    QImage img_;
    unsigned lastShown_ = ~0u;

    SDL_AudioStream *audio_ = nullptr;
    QFile *wav_ = nullptr;
    quint32 wavSamples_ = 0;

    QSet<uint16_t> userBp_;
    int tempBp_ = -1;
    QByteArray bpMap_;

    QString sdImage_, flashImage_;
};
