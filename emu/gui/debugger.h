// debugger.h - The debugger: dockable panes of the main window
//
//   Registers      R0-R7 and the PSW (flags, priority), cycles, instructions;
//                  a double click changes one (paused)
//   Disassembly    the code around the PC (it follows it when the machine
//                  stops) or from an address; a double click on a line sets or
//                  clears a breakpoint; its menu: run to here, PC here
//   Memory         words from an address, in octal, with their characters; a
//                  double click changes one (the I/O page is not read)
//   Stack          the words from SP, with their symbols
//   Breakpoints    the list
// A toolbar runs, pauses, steps, steps over (JSR, EMT, TRAP...) and runs to
// the line chosen in the disassembly. Addresses: octal, 0x... hexadecimal, a
// final point decimal, a register (pc, sp, r0...) or a symbol.
#pragma once

#include <QList>
#include <QObject>
#include <QTimer>

class Emulator;
class QDockWidget;
class QLineEdit;
class QListWidget;
class QMainWindow;
class QTableWidget;
class QToolBar;
class QCheckBox;
class QAction;

class Debugger : public QObject {
    Q_OBJECT

public:
    Debugger(Emulator *emu, QMainWindow *win);
    void setShown(bool on);
    bool isShown() const { return shown_; }
    QList<QDockWidget *> docks() const { return docks_; }
    QToolBar *toolBar() const { return bar_; }
    bool parseAddress(const QString &text, uint16_t *a) const;

public slots:
    void refresh();
    void onStopped(const QString &why);
    void onResumed();
    void runToCursor();

signals:
    void shownChanged(bool on);

private:
    void fillRegisters();
    void fillDisassembly(bool followPc);
    void fillMemory();
    void fillStack();
    void fillBreakpoints();
    void editRegister(int row);
    void editMemory(int row, int col);
    void disasmMenu(const QPoint &p);
    uint16_t disasmStart(uint16_t pc) const;
    void updateActions();

    Emulator *emu_;
    QMainWindow *win_;
    bool shown_ = false;
    QList<QDockWidget *> docks_;
    QToolBar *bar_;
    QAction *aRun_, *aPause_, *aStep_, *aOver_, *aTo_;
    QTableWidget *regs_, *dis_, *mem_, *stack_;
    QListWidget *bps_;
    QLineEdit *disAddr_, *memAddr_;
    QCheckBox *follow_;
    uint16_t disTop_ = 0, memTop_ = 0;
    QList<uint16_t> disLines_;              // the address of each line
    QTimer live_;                           // the registers while running
};
