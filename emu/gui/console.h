// console.h - The serial console (the DL11) as a teletype-like terminal
//
// What the machine sends is written as a printer would: CR back to the start
// of the line, LF a new line, BS one back, TAB to the next stop of 8, BEL a
// beep; ANSI escape sequences are taken and ignored. The keys go to the
// machine (Enter is CR, Backspace BS, the arrows as ANSI sequences);
// Ctrl+Shift+C copies and Ctrl+Shift+V (or the menu) pastes.
#pragma once

#include <QPlainTextEdit>
#include <QWidget>

class Emulator;

class ConsoleView : public QPlainTextEdit {
    Q_OBJECT

public:
    ConsoleView(Emulator *emu, QWidget *parent = nullptr);

public slots:
    void output(const QByteArray &b);
    void paste();
    void clearScreen();

protected:
    void keyPressEvent(QKeyEvent *e) override;
    void contextMenuEvent(QContextMenuEvent *e) override;
    bool focusNextPrevChild(bool next) override;

private:
    void putLine();

    Emulator *emu_;
    QString line_;                  // the line being written
    int col_ = 0;
    int esc_ = 0;                   // 0, 1 after ESC, 2 inside "ESC ["
};

// The console in a window of its own (machines with a screen)
class ConsoleWindow : public QWidget {
    Q_OBJECT

public:
    ConsoleWindow(Emulator *emu, const QString &title, QWidget *parent = nullptr);
    ConsoleView *view() const { return view_; }

signals:
    void visibilityChanged(bool shown);

protected:
    void showEvent(QShowEvent *e) override;
    void hideEvent(QHideEvent *e) override;

private:
    ConsoleView *view_;
};
