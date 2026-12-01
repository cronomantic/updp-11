// screen.h - The machine's VGA screen and its PS/2 keyboard
//
// The picture is drawn scaled to the widget, keeping its 4:3 shape, with no
// smoothing (whole multiples when "pixel perfect"). The keys go to the PS/2
// keyboard by position. The right Ctrl is the host key: with it held, a key
// is a command of the emulator (hostCommand) and does not reach the machine;
// F11 is the debugger and F12 the board's button.
#pragma once

#include <QImage>
#include <QSet>
#include <QTimer>
#include <QWidget>

class Emulator;

class ScreenWidget : public QWidget {
    Q_OBJECT

public:
    ScreenWidget(Emulator *emu, QWidget *parent = nullptr);
    QSize sizeHint() const override;
    void setPixelPerfect(bool on);
    bool pixelPerfect() const { return pixelPerfect_; }
    void releaseKeys();                     // every key up (the focus went away)
    QImage picture() const { return img_; }

public slots:
    void updateFrame();

signals:
    void hostCommand(int key);              // the right Ctrl + a key (Qt::Key)
    void debugKey();                        // F11
    void buttonKey(bool down);              // F12

protected:
    void paintEvent(QPaintEvent *e) override;
    void keyPressEvent(QKeyEvent *e) override;
    void keyReleaseEvent(QKeyEvent *e) override;
    void focusOutEvent(QFocusEvent *e) override;
    bool focusNextPrevChild(bool next) override;

private:
    void send(uint16_t code, bool down);
    void flushCtrl();
    QRect target() const;

    Emulator *emu_;
    QImage img_;
    bool pixelPerfect_ = false;
    bool host_ = false;                     // the right Ctrl is down
    QSet<uint16_t> down_;                   // set 2 codes held
    // Windows sends a false left Ctrl with AltGr, with the same time: the
    // left Ctrl waits for the next event to know
    bool ctrlPending_ = false, fakeCtrl_ = false;
    quint64 ctrlTime_ = 0;
    QTimer ctrlTimer_;
};
