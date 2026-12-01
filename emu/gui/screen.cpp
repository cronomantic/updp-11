// screen.cpp - The VGA screen and the keyboard (screen.h)
#include "screen.h"

#include <QKeyEvent>
#include <QPainter>

#include "emulator.h"
#include "keymap.h"

namespace {
constexpr uint16_t LCTRL = 0x14;            // set 2
}

ScreenWidget::ScreenWidget(Emulator *emu, QWidget *parent)
    : QWidget(parent), emu_(emu), img_(640, 480, QImage::Format_RGB32)
{
    img_.fill(Qt::black);
    setFocusPolicy(Qt::StrongFocus);
    setAttribute(Qt::WA_OpaquePaintEvent);
    setMinimumSize(320, 240);
    ctrlTimer_.setSingleShot(true);
    ctrlTimer_.setInterval(40);
    connect(&ctrlTimer_, &QTimer::timeout, this, &ScreenWidget::flushCtrl);
}

QSize ScreenWidget::sizeHint() const
{
    return QSize(640, 480);
}

void ScreenWidget::setPixelPerfect(bool on)
{
    pixelPerfect_ = on;
    update();
}

void ScreenWidget::updateFrame()
{
    img_ = emu_->frame();
    update();
}

QRect ScreenWidget::target() const
{
    int w = width(), h = height();
    int tw, th;
    if (pixelPerfect_) {
        int k = qMax(1, qMin(w / 640, h / 480));
        tw = 640 * k;
        th = 480 * k;
    } else if (w * 3 > h * 4) {
        th = h;
        tw = h * 4 / 3;
    } else {
        tw = w;
        th = w * 3 / 4;
    }
    return QRect((w - tw) / 2, (h - th) / 2, tw, th);
}

void ScreenWidget::paintEvent(QPaintEvent *)
{
    QPainter p(this);
    p.fillRect(rect(), Qt::black);
    p.setRenderHint(QPainter::SmoothPixmapTransform, false);
    p.drawImage(target(), img_);
}

// --------------------------------------------------------------- keyboard
void ScreenWidget::send(uint16_t code, bool down)
{
    if (!code)
        return;
    if (down)
        down_.insert(code);
    else if (!down_.remove(code))
        return;                             // (it was not down: nothing to release)
    emu_->key(code, down);
}

void ScreenWidget::flushCtrl()
{
    if (ctrlPending_) {
        ctrlPending_ = false;
        send(LCTRL, true);
    }
}

bool ScreenWidget::focusNextPrevChild(bool)
{
    return false;                           // Tab is a key of the machine
}

void ScreenWidget::keyPressEvent(QKeyEvent *e)
{
    if (keymap::isHostKey(e)) {
        host_ = true;
        return;
    }
    if (host_) {                            // a command of the emulator
        if (!e->isAutoRepeat())
            emit hostCommand(e->key());
        return;
    }
    if (e->key() == Qt::Key_F11) {
        if (!e->isAutoRepeat())
            emit debugKey();
        return;
    }
    if (e->key() == Qt::Key_F12) {
        if (!e->isAutoRepeat())
            emit buttonKey(true);
        return;
    }
#if defined(Q_OS_WIN)
    if (keymap::isLeftCtrl(e) && !e->isAutoRepeat()) {
        flushCtrl();
        ctrlPending_ = true;                // (it may be the false one of AltGr)
        ctrlTime_ = e->timestamp();
        ctrlTimer_.start();
        return;
    }
    if (keymap::isRightAlt(e) && ctrlPending_ && e->timestamp() == ctrlTime_) {
        ctrlPending_ = false;               // AltGr: no Ctrl
        fakeCtrl_ = true;
        ctrlTimer_.stop();
    } else
        flushCtrl();
#endif
    send(keymap::set2(e), true);            // (a repeat sends the make code again)
}

void ScreenWidget::keyReleaseEvent(QKeyEvent *e)
{
    if (e->isAutoRepeat())
        return;
    if (keymap::isHostKey(e)) {
        host_ = false;
        return;
    }
    if (e->key() == Qt::Key_F11)
        return;
    if (e->key() == Qt::Key_F12) {
        emit buttonKey(false);
        return;
    }
#if defined(Q_OS_WIN)
    if (keymap::isLeftCtrl(e)) {
        if (fakeCtrl_) {
            fakeCtrl_ = false;
            return;
        }
        flushCtrl();
    }
#endif
    send(keymap::set2(e), false);
}

void ScreenWidget::focusOutEvent(QFocusEvent *e)
{
    releaseKeys();
    QWidget::focusOutEvent(e);
}

void ScreenWidget::releaseKeys()
{
    ctrlPending_ = fakeCtrl_ = host_ = false;
    const QSet<uint16_t> held = down_;
    for (uint16_t c : held)
        send(c, false);
    emit buttonKey(false);
}
