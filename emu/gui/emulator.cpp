// emulator.cpp - The machine in its own thread (emulator.h)
#include "emulator.h"

#include <SDL3/SDL.h>

#include <QFile>
#include <QFileInfo>
#include <QMutexLocker>
#include <algorithm>
#include <cstring>
#include <vector>

namespace {

constexpr int KB_N = 16;                // the firmware's keyboard ring (keyboard.s)

// What a slice leaves to say, emitted once the mutex is free (a slot may call
// back into the emulator)
struct Emits {
    bool frame = false;
    QByteArray con;
    bool leds = false;
    uint32_t ledv = 0;
    bool typed = false;
    QString stopped;
};

int rdWord(void *ctx, uint16_t a, uint16_t *v)
{
    machine_t *m = static_cast<machine_t *>(ctx);
    return machine_peek(m, machine_translate(m, a), v);
}

// samples: values (frames x channels)
void wavHeader(QFile *f, quint32 samples, int ch)
{
    quint32 data = samples * 2, rate = 48000;
    uint8_t h[44] = { 'R', 'I', 'F', 'F', 0, 0, 0, 0, 'W', 'A', 'V', 'E', 'f', 'm', 't', ' ',
                      16, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 16, 0,
                      'd', 'a', 't', 'a', 0, 0, 0, 0 };
    quint32 v[4] = { 36 + data, rate, rate * 2 * quint32(ch), data };
    int at[4] = { 4, 24, 28, 40 };
    h[22] = uint8_t(ch);                            // channels
    h[32] = uint8_t(2 * ch);                        // bytes per frame
    for (int k = 0; k < 4; k++)
        for (int j = 0; j < 4; j++)
            h[at[k] + j] = uint8_t(v[k] >> (8 * j));
    f->seek(0);
    f->write(reinterpret_cast<const char *>(h), sizeof h);
    f->seek(f->size());
}

}  // namespace

Emulator::Emulator(QObject *parent) : QObject(parent), img_(640, 480, QImage::Format_RGB32)
{
    img_.fill(Qt::black);
}

Emulator::~Emulator()
{
    shutdown();
}

void Emulator::conOut(void *ctx, uint8_t ch)
{
    static_cast<Emulator *>(ctx)->conOut_.append(char(ch));
}

bool Emulator::open(const EmuOptions &o, QString *err)
{
    opt_ = o;
    char e[300] = "";
    QList<QByteArray> sets;
    for (const QString &s : o.sets)
        sets.append(s.toLocal8Bit());
    std::vector<const char *> setp;
    for (const QByteArray &s : sets)
        setp.push_back(s.constData());
    setp.push_back(nullptr);
    QByteArray emu = o.emu.toLocal8Bit(), rom = o.rom.toLocal8Bit();
    if (machine_init(&m_, emu.constData(), o.rom.isEmpty() ? nullptr : rom.constData(),
                     setp.data(), e, sizeof e)) {
        *err = QString::fromLocal8Bit(e);
        return false;
    }
    opened_ = true;
    QByteArray flash = o.flash.toLocal8Bit(), sd = o.sd.toLocal8Bit();
    board_opts_t bo{ o.flash.isEmpty() ? nullptr : flash.constData(),
                     o.sd.isEmpty() ? nullptr : sd.constData(), o.sdsc ? 1 : 0 };
    if (board_attach(&m_, &bo, e, sizeof e)) {
        *err = QString::fromLocal8Bit(e);
        return false;
    }
    hasSd_ = board_has(&m_, "sd");
    hasFlash_ = board_has(&m_, "flash");
    sdImage_ = o.sd;
    flashImage_ = o.flash;

    const cfg_item_t *soc = cfg_find(&m_.cfg, "soc");
    name_ = soc ? QString::fromLatin1(soc->name) : QFileInfo(o.emu).baseName();
    for (int i = 0; i < m_.ndev; i++) {
        device_t *d = &m_.dev[i];
        if (!strcmp(d->type, "vga") && !vga_)
            vga_ = d;
        else if (!strcmp(d->type, "ps2") && !kbd_)
            kbd_ = d;
        else if (!strcmp(d->type, "sound") && !snd_)
            snd_ = d;
        else if (!strcmp(d->type, "audio") && !aud_)
            aud_ = d;
        else if (!strcmp(d->type, "dl11") && !con_)
            con_ = d;
        else if (!strcmp(d->type, "swr") && !swr_)
            swr_ = d;
        else if (!strcmp(d->type, "gpio")) {
            Gpio g{ d, 0, 0 };
            for (int k = 0; k < m_.cfg.nitems; k++) {
                const cfg_item_t *it = &m_.cfg.item[k];
                if (strcmp(it->name, d->name))
                    continue;
                char a[16];
                for (int b = 0; !cfg_list(it, "attach", b, a, sizeof a); b++) {
                    if (!strcmp(a, "led")) {
                        g.led |= uint16_t(1u << b);
                        ledCount_++;
                    } else if (!strcmp(a, "button"))
                        g.button |= uint16_t(1u << b);
                }
            }
            buttons_ |= g.button;
            gpio_.append(g);
        }
    }
    if (con_ == nullptr)
        con_ = machine_dev(&m_, "con");
    if (vga_ && !o.font.isEmpty()) {
        QByteArray f = o.font.toLocal8Bit();
        if (vga_load_font(vga_, f.constData())) {
            *err = tr("%1: not a 2048-byte font").arg(o.font);
            return false;
        }
    }
    for (const QString &s : o.syms) {
        QByteArray p = s.toLocal8Bit();
        if (sym_load(&sym_, p.constData()) < 0) {
            *err = tr("%1: cannot read the symbols").arg(s);
            return false;
        }
    }
    if (!sym_lookup(&sym_, "KB_BUF", &kbBuf_) && !sym_lookup(&sym_, "KB_HEAD", &kbHead_) &&
        !sym_lookup(&sym_, "KB_TAIL", &kbTail_)) {
        // the firmware's keyboard buffer: "Load BASIC program" types into it
    } else
        kbBuf_ = 0;

    m_.host.ctx = this;
    m_.host.con_out = conOut;
    m_.host.halted = nullptr;                       // a HALT stops machine_run
    bpMap_ = QByteArray(4096, 0);
    m_.bp = reinterpret_cast<uint8_t *>(bpMap_.data());

    if ((snd_ || aud_) && SDL_InitSubSystem(SDL_INIT_AUDIO)) {
        // with an audio device, its stereo mix (the square wave of the sound inside)
        SDL_AudioSpec spec{ SDL_AUDIO_F32, aud_ ? 2 : 1, 48000 };
        audio_ = SDL_OpenAudioDeviceStream(SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK, &spec, nullptr, nullptr);
        if (audio_)
            SDL_ResumeAudioStreamDevice(audio_);
    }
    return true;
}

void Emulator::start()
{
    if (thread_ || !opened_)
        return;
    thread_ = new Worker(this);
    thread_->start();
}

void Emulator::shutdown()
{
    if (thread_) {
        {
            QMutexLocker l(&mtx_);
            quit_ = true;
            stopFlag_ = 1;
            wake_.wakeAll();
        }
        thread_->wait();
        delete thread_;
        thread_ = nullptr;
    }
    if (!opened_)
        return;
    stopWav();
    board_save(&m_);
    if (audio_) {
        SDL_DestroyAudioStream(audio_);
        audio_ = nullptr;
        SDL_QuitSubSystem(SDL_INIT_AUDIO);
    }
    board_free(&m_);
    m_.bp = nullptr;
    machine_free(&m_);
    sym_free(&sym_);
    opened_ = false;
}

// ------------------------------------------------------------------- loop
void Emulator::loop()
{
    QElapsedTimer wall;
    wall.start();
    uint64_t slice = uint64_t(m_.clock_hz) / 1000;  // a millisecond of emulated time
    qint64 t0 = 0, st0 = 0;
    uint64_t c0 = 0, sc0 = 0;
    for (;;) {
        Emits em;
        int speed;
        uint64_t cyc;
        {
            QMutexLocker l(&mtx_);
            if (paused_ && !quit_) {
                emit statsChanged(0, 0);
                while (paused_ && !quit_)
                    wake_.wait(&mtx_);
            }
            if (quit_)
                break;
            if (resync_) {                          // real time starts again
                t0 = st0 = wall.nsecsElapsed() / 1000;
                c0 = sc0 = m_.cycles;
                resync_ = false;
            }
            machine_run(&m_, m_.cycles + slice, &stopFlag_);
            if (m_.brk == BRK_HALT)
                stopAt(tr("HALT at %1").arg(octHex(uint16_t(m_.cpu.r[7] - 2))));
            else if (m_.brk == BRK_BP)
                stopAt(tr("Breakpoint at %1").arg(octHex(m_.cpu.r[7])));
            else if (m_.brk == BRK_WP)
                stopAt(tr("Watchpoint: %1 %2").arg(m_.brk_write ? tr("write to") : tr("read of"),
                                                   octHex(m_.brk_addr)));
            if (paused_)
                em.stopped = reason_;
            // the console: the text the user typed, as the DL11 takes it
            if (con_ && !conIn_.isEmpty() && dl11_input(&m_, con_, uint8_t(conIn_.at(0))))
                conIn_.remove(0, 1);
            if (!typeQ_.isEmpty()) {
                feedTyping();
                em.typed = typeQ_.isEmpty();
            }
            takeSound();
            if (vga_ && static_cast<vga_t *>(vga_->st)->shown != lastShown_) {
                lastShown_ = static_cast<vga_t *>(vga_->st)->shown;
                vga_render(vga_, reinterpret_cast<uint32_t *>(img_.bits()));
                em.frame = true;
            }
            uint32_t lv = leds();
            if (lv != ledsShown_) {
                ledsShown_ = lv;
                em.leds = true;
                em.ledv = lv;
            }
            em.con.swap(conOut_);
            speed = speed_;
            cyc = m_.cycles;
        }
        if (em.frame)
            emit frameReady();
        if (!em.con.isEmpty())
            emit consoleOutput(em.con);
        if (em.leds)
            emit ledsChanged(em.ledv);
        if (em.typed)
            emit typingDone();
        if (!em.stopped.isEmpty())
            emit stopped(em.stopped);

        qint64 now = wall.nsecsElapsed() / 1000;
        if (now - st0 >= 500000) {                  // the speed, twice a second
            double mhz = double(cyc - sc0) / double(now - st0);
            emit statsChanged(mhz, mhz * 1e8 / double(m_.clock_hz));
            st0 = now;
            sc0 = cyc;
        }
        if (speed > 0) {                            // hold back to the chosen speed
            qint64 want = t0 + qint64(double(cyc - c0) * 1e6 / double(m_.clock_hz) * 100.0 / speed);
            if (want > now + 2000)
                QThread::usleep(quint64(want - now));
            else if (now - want > 200000) {         // far behind (a slow host): no catching up
                t0 = now;
                c0 = cyc;
            }
        }
    }
}

void Emulator::stopAt(const QString &why)
{
    paused_ = true;
    reason_ = why;
    if (tempBp_ >= 0) {                             // the breakpoint of run to / step over
        if (!userBp_.contains(uint16_t(tempBp_)))
            setBp(uint16_t(tempBp_), false);
        tempBp_ = -1;
    }
}

void Emulator::feedTyping()
{
    uint16_t head, tail;
    if (rdWord(&m_, kbHead_, &head) || rdWord(&m_, kbTail_, &tail))
        return;
    while (!typeQ_.isEmpty() && (tail + 1) % KB_N != head) {
        uint16_t a = uint16_t(kbBuf_ + tail), w;
        uint32_t pa = machine_translate(&m_, uint16_t(a & ~1));
        if (machine_peek(&m_, pa, &w))
            return;
        uint8_t c = uint8_t(typeQ_.at(0));
        w = (a & 1) ? uint16_t((w & 0x00FF) | (c << 8)) : uint16_t((w & 0xFF00) | c);
        machine_poke(&m_, pa, w);
        tail = uint16_t((tail + 1) % KB_N);
        machine_poke(&m_, machine_translate(&m_, kbTail_), tail);
        typeQ_.remove(0, 1);
    }
}

void Emulator::takeSound()
{
    if (!snd_ && !aud_)
        return;
    static float buf[4096];
    int n;
    float k = aud_ ? 32768.0f : 32767.0f;
    if (!aud_)
        sound_catch_up(&m_, snd_);
    // values: frames x channels
    while ((n = aud_ ? 2 * audio_read(aud_, buf, 2048) : sound_read(snd_, buf, 4096)) > 0) {
        if (wav_) {
            QByteArray b(n * 2, Qt::Uninitialized);
            for (int i = 0; i < n; i++) {
                float v = buf[i] * k;
                int16_t x = int16_t(v > 32767.0f ? 32767 : v < -32768.0f ? -32768 : v);
                b[2 * i] = char(x & 0xFF);
                b[2 * i + 1] = char((uint16_t(x) >> 8) & 0xFF);
            }
            wav_->write(b);
            wavSamples_ += quint32(n);
        }
        if (audio_ && SDL_GetAudioStreamQueued(audio_) < int(sizeof(float)) * 48000 / 5 * (aud_ ? 2 : 1))
            SDL_PutAudioStreamData(audio_, buf, n * int(sizeof(float)));
    }
}

// ---------------------------------------------------------------- running
void Emulator::setPaused(bool p)
{
    bool changed = false;
    QString why;
    if (p) {
        stopFlag_ = 1;
        QMutexLocker l(&mtx_);
        if (!paused_) {
            stopAt(tr("Paused"));
            why = reason_;
            changed = true;
        }
    } else {
        QMutexLocker l(&mtx_);
        if (paused_) {
            paused_ = false;
            m_.cpu.halted = 0;                      // after a HALT, on (as CONT)
            m_.bp_skip = 1;                         // off the breakpoint it stopped at
            resync_ = true;
            stopFlag_ = 0;
            wake_.wakeAll();
            changed = true;
        }
    }
    if (changed && p)
        emit stopped(why);
    else if (changed)
        emit resumed();
}

bool Emulator::isPaused() const
{
    QMutexLocker l(&mtx_);
    return paused_;
}

void Emulator::setSpeed(int percent)
{
    QMutexLocker l(&mtx_);
    speed_ = percent;
    resync_ = true;
}

void Emulator::reset()
{
    {
        QMutexLocker l(&mtx_);
        machine_reset(&m_);
        typeQ_.clear();
        conIn_.clear();
        lastShown_ = ~0u;
        resync_ = true;
    }
    emit storageChanged();
}

// A power-on reset, then the executable run as libsys's exec runs it (machine_exec,
// docs/loader.md); on an error the machine boots as usual and the error comes back
QString Emulator::exec(const QString &path)
{
    char err[512] = "";
    {
        QMutexLocker l(&mtx_);
        machine_reset(&m_);
        typeQ_.clear();
        conIn_.clear();
        lastShown_ = ~0u;
        resync_ = true;
        if (machine_exec(&m_, QFile::encodeName(path).constData(), err, sizeof err))
            machine_reset(&m_);
        else
            err[0] = 0;
    }
    emit storageChanged();
    return QString::fromLocal8Bit(err);
}

// ------------------------------------------------------------------ input
void Emulator::key(uint16_t set2, bool down)
{
    QMutexLocker l(&mtx_);
    if (!kbd_ || !set2)
        return;
    if (set2 & 0x100)
        ps2_send(&m_, kbd_, 0xE0);
    if (!down)
        ps2_send(&m_, kbd_, 0xF0);
    ps2_send(&m_, kbd_, uint8_t(set2));
}

void Emulator::button(bool down)
{
    QMutexLocker l(&mtx_);
    for (const Gpio &g : gpio_) {
        if (!g.button)
            continue;
        gpio_t *s = static_cast<gpio_t *>(g.d->st);
        gpio_set_pins(&m_, g.d, down ? uint16_t(s->ext | g.button) : uint16_t(s->ext & ~g.button));
    }
}

void Emulator::consoleInput(const QByteArray &b)
{
    QMutexLocker l(&mtx_);
    conIn_ += b;
}

void Emulator::type(const QByteArray &codes)
{
    QMutexLocker l(&mtx_);
    if (kbBuf_)
        typeQ_ += codes;
}

bool Emulator::typing() const
{
    QMutexLocker l(&mtx_);
    return !typeQ_.isEmpty();
}

void Emulator::stopTyping()
{
    QMutexLocker l(&mtx_);
    typeQ_.clear();
}

// ---------------------------------------------------------------- devices
bool Emulator::swapSd(const QString &image, QString *err)
{
    {
        QMutexLocker l(&mtx_);
        char e[300];
        QByteArray p = image.toLocal8Bit();
        if (board_swap(&m_, "sd", image.isEmpty() ? nullptr : p.constData(), opt_.sdsc, e, sizeof e)) {
            *err = QString::fromLocal8Bit(e);
            return false;
        }
        sdImage_ = image;
    }
    emit storageChanged();
    return true;
}

bool Emulator::swapFlash(const QString &image, QString *err)
{
    {
        QMutexLocker l(&mtx_);
        char e[300];
        QByteArray p = image.toLocal8Bit();
        if (board_swap(&m_, "flash", image.isEmpty() ? nullptr : p.constData(), 0, e, sizeof e)) {
            *err = QString::fromLocal8Bit(e);
            return false;
        }
        flashImage_ = image;
    }
    emit storageChanged();
    return true;
}

QString Emulator::sdImage() const
{
    QMutexLocker l(&mtx_);
    return sdImage_;
}

QString Emulator::flashImage() const
{
    QMutexLocker l(&mtx_);
    return flashImage_;
}

void Emulator::setSwitches(uint16_t v)
{
    QMutexLocker l(&mtx_);
    if (swr_)
        swr_set(swr_, v);
}

uint16_t Emulator::switches() const
{
    QMutexLocker l(&mtx_);
    uint16_t v = 0;
    if (swr_)
        machine_vread(const_cast<machine_t *>(&m_), uint16_t(swr_->base & 0xFFFF), &v);
    return v;
}

uint16_t Emulator::display() const
{
    QMutexLocker l(&mtx_);
    return swr_ ? swr_display(swr_) : 0;
}

uint32_t Emulator::leds() const
{
    // (with or without the mutex: it only reads)
    uint32_t v = 0;
    int k = 0;
    for (const Gpio &g : gpio_) {
        const gpio_t *s = static_cast<const gpio_t *>(g.d->st);
        for (int b = 0; b < 16; b++)
            if (g.led & (1u << b)) {
                if (s->dir & s->out & (1u << b))
                    v |= 1u << k;
                k++;
            }
    }
    return v;
}

bool Emulator::startWav(const QString &path, QString *err)
{
    QMutexLocker l(&mtx_);
    if (!snd_ && !aud_) {
        *err = tr("The machine has no sound.");
        return false;
    }
    QFile *f = new QFile(path);
    if (!f->open(QIODevice::WriteOnly | QIODevice::Truncate)) {
        *err = tr("%1: cannot write").arg(path);
        delete f;
        return false;
    }
    wavSamples_ = 0;
    wavHeader(f, 0, aud_ ? 2 : 1);
    wav_ = f;
    return true;
}

void Emulator::stopWav()
{
    QMutexLocker l(&mtx_);
    if (!wav_)
        return;
    wavHeader(wav_, wavSamples_, aud_ ? 2 : 1);
    wav_->close();
    delete wav_;
    wav_ = nullptr;
}

bool Emulator::recording() const
{
    QMutexLocker l(&mtx_);
    return wav_ != nullptr;
}

QImage Emulator::frame() const
{
    QMutexLocker l(&mtx_);
    return img_.copy();
}

QStringList Emulator::screenText() const
{
    QMutexLocker l(&mtx_);
    QStringList rows;
    if (!vga_)
        return rows;
    const vga_t *v = static_cast<const vga_t *>(vga_->st);
    for (int r = 0; r < 30; r++) {
        QString line;
        for (int c = 0; c < 40; c++) {
            int ch = v->screen[r * 40 + c] & 0xFF;
            line += ch >= 0x20 && ch < 0x7F ? QChar(ch) : QChar('.');
        }
        rows << line;
    }
    return rows;
}

// --------------------------------------------------------------- debugger
QString Emulator::octHex(uint16_t v)
{
    return QStringLiteral("%1 (%2)").arg(v, 6, 8, QLatin1Char('0'))
        .arg(QString::number(v, 16).toUpper().rightJustified(4, QLatin1Char('0')));
}

QString Emulator::symbolAt(uint16_t a) const
{
    if (const char *s = sym_exact(&sym_, a))
        return QString::fromLatin1(s);
    uint16_t off;
    const char *s = sym_below(&sym_, a, &off);
    if (s && off < 01000)
        return QStringLiteral("%1+%2").arg(QString::fromLatin1(s)).arg(off, 0, 8);
    return QString();
}

QString Emulator::disassemble(uint16_t a, int *words) const
{
    QMutexLocker l(&mtx_);
    char buf[160];
    uint16_t w[3];
    int n = dis(a, rdWord, const_cast<machine_t *>(&m_), &sym_, buf, sizeof buf, w);
    if (words)
        *words = n > 0 ? n : 1;
    return QString::fromLatin1(buf);
}

bool Emulator::readWord(uint16_t a, uint16_t *v) const
{
    QMutexLocker l(&mtx_);
    return !rdWord(const_cast<machine_t *>(&m_), uint16_t(a & ~1), v);
}

bool Emulator::writeWord(uint16_t a, uint16_t v)
{
    QMutexLocker l(&mtx_);
    a &= uint16_t(~1);
    if (!machine_poke(&m_, machine_translate(&m_, a), v))
        return true;
    return !machine_vwrite(&m_, a, v);              // a device register
}

uint16_t Emulator::reg(int n) const
{
    QMutexLocker l(&mtx_);
    return n < 8 ? m_.cpu.r[n] : m_.cpu.psw;
}

void Emulator::setReg(int n, uint16_t v)
{
    QMutexLocker l(&mtx_);
    if (n < 8)
        m_.cpu.r[n] = v;
    else
        m_.cpu.psw = v;
}

uint64_t Emulator::cycles() const
{
    QMutexLocker l(&mtx_);
    return m_.cycles;
}

uint64_t Emulator::instructions() const
{
    QMutexLocker l(&mtx_);
    return m_.cpu.instret;
}

QString Emulator::reason() const
{
    QMutexLocker l(&mtx_);
    return reason_;
}

void Emulator::step()
{
    Emits em;
    {
        QMutexLocker l(&mtx_);
        if (!paused_)
            return;
        static volatile int noStop = 0;
        m_.steps = 1;
        m_.bp_skip = 1;
        m_.cpu.halted = 0;
        machine_run(&m_, m_.cycles + uint64_t(m_.clock_hz) * 10, &noStop);
        m_.steps = 0;
        if (m_.brk == BRK_STEPS)
            reason_ = tr("Step");
        else if (m_.brk == BRK_HALT)
            reason_ = tr("HALT at %1").arg(octHex(uint16_t(m_.cpu.r[7] - 2)));
        else if (m_.brk == BRK_WP)
            reason_ = tr("Watchpoint: %1").arg(octHex(m_.brk_addr));
        else
            reason_ = m_.cpu.waiting ? tr("WAIT with no interrupt (10 s)") : tr("Running (10 s)");
        em.stopped = reason_;
        if (vga_ && static_cast<vga_t *>(vga_->st)->shown != lastShown_) {
            lastShown_ = static_cast<vga_t *>(vga_->st)->shown;
            vga_render(vga_, reinterpret_cast<uint32_t *>(img_.bits()));
            em.frame = true;
        }
        em.con.swap(conOut_);
    }
    if (em.frame)
        emit frameReady();
    if (!em.con.isEmpty())
        emit consoleOutput(em.con);
    emit stopped(em.stopped);
}

void Emulator::stepOver()
{
    uint16_t next = 0;
    bool over = false;
    {
        QMutexLocker l(&mtx_);
        if (!paused_)
            return;
        uint16_t pc = m_.cpu.r[7], ir;
        if (!rdWord(&m_, pc, &ir)) {
            // JSR, EMT, TRAP, IOT and BPT come back to the next instruction
            over = (ir & 0177000) == 0004000 || (ir & 0177000) == 0104000 || ir == 4 || ir == 3;
            next = uint16_t(pc + 2 * (1 + cpu_n_ext(ir)));
        }
        if (over)
            setTemp(next);
    }
    if (over)
        setPaused(false);
    else
        step();
}

void Emulator::runTo(uint16_t a)
{
    {
        QMutexLocker l(&mtx_);
        setTemp(uint16_t(a & ~1));
    }
    setPaused(false);
}

void Emulator::setBp(uint16_t a, bool on)
{
    uint8_t bit = uint8_t(1u << ((a >> 1) & 7));
    if (on)
        m_.bp[a >> 4] |= bit;
    else
        m_.bp[a >> 4] &= uint8_t(~bit);
}

void Emulator::setTemp(uint16_t a)
{
    if (tempBp_ >= 0 && !userBp_.contains(uint16_t(tempBp_)))
        setBp(uint16_t(tempBp_), false);
    tempBp_ = a;
    setBp(a, true);
}

void Emulator::toggleBreakpoint(uint16_t a)
{
    QMutexLocker l(&mtx_);
    a &= uint16_t(~1);
    if (userBp_.contains(a)) {
        userBp_.remove(a);
        if (tempBp_ != a)
            setBp(a, false);
    } else {
        userBp_.insert(a);
        setBp(a, true);
    }
}

bool Emulator::isBreakpoint(uint16_t a) const
{
    QMutexLocker l(&mtx_);
    return userBp_.contains(uint16_t(a & ~1));
}

QList<uint16_t> Emulator::breakpoints() const
{
    QMutexLocker l(&mtx_);
    QList<uint16_t> v = userBp_.values();
    std::sort(v.begin(), v.end());
    return v;
}

void Emulator::clearBreakpoints()
{
    QMutexLocker l(&mtx_);
    for (uint16_t a : userBp_)
        if (tempBp_ != a)
            setBp(a, false);
    userBp_.clear();
}
