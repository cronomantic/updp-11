// debugger.cpp - The debugger's panes (debugger.h)
#include "debugger.h"

#include <QAction>
#include <QCheckBox>
#include <QDockWidget>
#include <QFontDatabase>
#include <QHBoxLayout>
#include <QHeaderView>
#include <QInputDialog>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMainWindow>
#include <QMenu>
#include <QMessageBox>
#include <QPushButton>
#include <QStyle>
#include <QTableWidget>
#include <QToolBar>
#include <QVBoxLayout>

#include "emulator.h"

namespace {

constexpr int DIS_LINES = 48;
constexpr int MEM_ROWS = 32;
constexpr int STACK_ROWS = 24;
const char *const REG_NAMES[] = { "R0", "R1", "R2", "R3", "R4", "R5", "SP", "PC", "PSW" };

QTableWidget *table(int cols, const QStringList &heads)
{
    auto *t = new QTableWidget(0, cols);
    t->setHorizontalHeaderLabels(heads);
    t->verticalHeader()->hide();
    t->setEditTriggers(QAbstractItemView::NoEditTriggers);
    t->setSelectionBehavior(QAbstractItemView::SelectRows);
    t->setSelectionMode(QAbstractItemView::SingleSelection);
    t->setFont(QFontDatabase::systemFont(QFontDatabase::FixedFont));
    t->verticalHeader()->setDefaultSectionSize(t->fontMetrics().height() + 4);
    t->horizontalHeader()->setStretchLastSection(true);
    t->setWordWrap(false);
    return t;
}

void setCell(QTableWidget *t, int r, int c, const QString &s)
{
    QTableWidgetItem *it = t->item(r, c);
    if (!it) {
        it = new QTableWidgetItem;
        t->setItem(r, c, it);
    }
    it->setText(s);
}

QString psw(uint16_t p)
{
    return QStringLiteral("%1  %2%3%4%5  pri %6%7")
        .arg(Emulator::octHex(p))
        .arg(p & 010 ? 'N' : '-').arg(p & 4 ? 'Z' : '-').arg(p & 2 ? 'V' : '-')
        .arg(p & 1 ? 'C' : '-').arg((p >> 5) & 7).arg(p & 020 ? QStringLiteral("  T") : QString());
}

QDockWidget *dock(QMainWindow *w, const QString &title, const QString &name, QWidget *inner)
{
    auto *d = new QDockWidget(title, w);
    d->setObjectName(name);
    d->setWidget(inner);
    d->setAllowedAreas(Qt::AllDockWidgetAreas);
    d->hide();
    return d;
}

}  // namespace

Debugger::Debugger(Emulator *emu, QMainWindow *win) : QObject(win), emu_(emu), win_(win)
{
    // ---- toolbar
    bar_ = new QToolBar(tr("Debug"), win);
    bar_->setObjectName(QStringLiteral("debugBar"));
    QStyle *st = win->style();
    aRun_ = bar_->addAction(st->standardIcon(QStyle::SP_MediaPlay), tr("Continue"),
                            [this] { emu_->setPaused(false); });
    aPause_ = bar_->addAction(st->standardIcon(QStyle::SP_MediaPause), tr("Pause"),
                              [this] { emu_->setPaused(true); });
    bar_->addSeparator();
    aStep_ = bar_->addAction(st->standardIcon(QStyle::SP_ArrowRight), tr("Step"),
                             [this] { emu_->step(); });
    aOver_ = bar_->addAction(st->standardIcon(QStyle::SP_ArrowForward), tr("Step over"),
                             [this] { emu_->stepOver(); });
    aTo_ = bar_->addAction(st->standardIcon(QStyle::SP_MediaSeekForward), tr("Run to cursor"),
                           this, &Debugger::runToCursor);
    aStep_->setToolTip(tr("One instruction (Right Ctrl+S)"));
    aOver_->setToolTip(tr("One instruction; a JSR, EMT, TRAP, IOT or BPT all of it (Right Ctrl+O)"));
    aTo_->setToolTip(tr("Run up to the line chosen in the disassembly"));
    bar_->setToolButtonStyle(Qt::ToolButtonTextBesideIcon);
    bar_->hide();

    // ---- registers
    regs_ = table(2, { tr("Register"), tr("Value") });
    regs_->setRowCount(11);
    for (int i = 0; i < 9; i++)
        setCell(regs_, i, 0, QLatin1String(REG_NAMES[i]));
    setCell(regs_, 9, 0, tr("Cycles"));
    setCell(regs_, 10, 0, tr("Instructions"));
    regs_->setColumnWidth(0, regs_->fontMetrics().horizontalAdvance(QStringLiteral("Instructions__")));
    connect(regs_, &QTableWidget::cellDoubleClicked, this, [this](int r, int) { editRegister(r); });
    docks_ << dock(win, tr("Registers"), QStringLiteral("dockRegs"), regs_);

    // ---- disassembly
    auto *dw = new QWidget;
    auto *dl = new QVBoxLayout(dw);
    dl->setContentsMargins(2, 2, 2, 2);
    auto *dh = new QHBoxLayout;
    disAddr_ = new QLineEdit;
    disAddr_->setPlaceholderText(tr("Address or symbol"));
    follow_ = new QCheckBox(tr("Follow the PC"));
    follow_->setChecked(true);
    dh->addWidget(new QLabel(tr("Go to:")));
    dh->addWidget(disAddr_, 1);
    dh->addWidget(follow_);
    dl->addLayout(dh);
    dis_ = table(5, { QString(), tr("Address"), tr("Words"), tr("Label"), tr("Instruction") });
    dis_->setRowCount(DIS_LINES);
    dis_->setColumnWidth(0, 18);
    dis_->setContextMenuPolicy(Qt::CustomContextMenu);
    dl->addWidget(dis_);
    connect(disAddr_, &QLineEdit::returnPressed, this, [this] {
        uint16_t a;
        if (!parseAddress(disAddr_->text(), &a)) {
            QMessageBox::warning(win_, tr("Disassembly"), tr("%1: not an address").arg(disAddr_->text()));
            return;
        }
        follow_->setChecked(false);
        disTop_ = uint16_t(a & ~1);
        fillDisassembly(false);
    });
    connect(follow_, &QCheckBox::toggled, this, [this](bool on) {
        if (on)
            fillDisassembly(true);
    });
    connect(dis_, &QTableWidget::cellDoubleClicked, this, [this](int r, int) {
        if (r < disLines_.size()) {
            emu_->toggleBreakpoint(disLines_[r]);
            fillDisassembly(false);
            fillBreakpoints();
        }
    });
    connect(dis_, &QTableWidget::customContextMenuRequested, this, &Debugger::disasmMenu);
    docks_ << dock(win, tr("Disassembly"), QStringLiteral("dockDis"), dw);

    // ---- memory
    auto *mw = new QWidget;
    auto *ml = new QVBoxLayout(mw);
    ml->setContentsMargins(2, 2, 2, 2);
    auto *mh = new QHBoxLayout;
    memAddr_ = new QLineEdit(QStringLiteral("1000"));
    memAddr_->setPlaceholderText(tr("Address or symbol"));
    mh->addWidget(new QLabel(tr("Address:")));
    mh->addWidget(memAddr_, 1);
    ml->addLayout(mh);
    QStringList mheads{ tr("Address") };
    for (int i = 0; i < 8; i++)
        mheads << QStringLiteral("+%1").arg(2 * i, 0, 8);
    mheads << tr("Characters");
    mem_ = table(10, mheads);
    mem_->setRowCount(MEM_ROWS);
    mem_->setSelectionBehavior(QAbstractItemView::SelectItems);
    ml->addWidget(mem_);
    memTop_ = 01000;
    connect(memAddr_, &QLineEdit::returnPressed, this, [this] {
        uint16_t a;
        if (!parseAddress(memAddr_->text(), &a)) {
            QMessageBox::warning(win_, tr("Memory"), tr("%1: not an address").arg(memAddr_->text()));
            return;
        }
        memTop_ = uint16_t(a & ~017);
        fillMemory();
    });
    connect(mem_, &QTableWidget::cellDoubleClicked, this, &Debugger::editMemory);
    docks_ << dock(win, tr("Memory"), QStringLiteral("dockMem"), mw);

    // ---- stack
    stack_ = table(3, { tr("Address"), tr("Value"), tr("Symbol") });
    stack_->setRowCount(STACK_ROWS);
    docks_ << dock(win, tr("Stack"), QStringLiteral("dockStack"), stack_);

    // ---- breakpoints
    auto *bw = new QWidget;
    auto *bl = new QVBoxLayout(bw);
    bl->setContentsMargins(2, 2, 2, 2);
    bps_ = new QListWidget;
    bps_->setFont(QFontDatabase::systemFont(QFontDatabase::FixedFont));
    bl->addWidget(bps_);
    auto *bh = new QHBoxLayout;
    auto *bRemove = new QPushButton(tr("Remove"));
    auto *bClear = new QPushButton(tr("Remove all"));
    bh->addWidget(bRemove);
    bh->addWidget(bClear);
    bh->addStretch();
    bl->addLayout(bh);
    connect(bRemove, &QPushButton::clicked, this, [this] {
        QListWidgetItem *it = bps_->currentItem();
        if (!it)
            return;
        emu_->toggleBreakpoint(uint16_t(it->data(Qt::UserRole).toUInt()));
        fillBreakpoints();
        fillDisassembly(false);
    });
    connect(bClear, &QPushButton::clicked, this, [this] {
        emu_->clearBreakpoints();
        fillBreakpoints();
        fillDisassembly(false);
    });
    connect(bps_, &QListWidget::itemDoubleClicked, this, [this](QListWidgetItem *it) {
        follow_->setChecked(false);
        disTop_ = uint16_t(it->data(Qt::UserRole).toUInt());
        fillDisassembly(false);
    });
    docks_ << dock(win, tr("Breakpoints"), QStringLiteral("dockBps"), bw);

    win->addDockWidget(Qt::RightDockWidgetArea, docks_[0]);
    win->addDockWidget(Qt::RightDockWidgetArea, docks_[3]);
    win->addDockWidget(Qt::BottomDockWidgetArea, docks_[1]);
    win->addDockWidget(Qt::BottomDockWidgetArea, docks_[2]);
    win->tabifyDockWidget(docks_[2], docks_[4]);
    win->tabifyDockWidget(docks_[1], docks_[2]);
    docks_[1]->raise();

    live_.setInterval(300);
    connect(&live_, &QTimer::timeout, this, [this] {
        fillRegisters();
        fillStack();
    });
    connect(emu_, &Emulator::stopped, this, &Debugger::onStopped);
    connect(emu_, &Emulator::resumed, this, &Debugger::onResumed);
    updateActions();
}

void Debugger::setShown(bool on)
{
    if (on == shown_)
        return;
    shown_ = on;
    bar_->setVisible(on);
    for (QDockWidget *d : docks_)
        d->setVisible(on);
    if (on) {
        refresh();
        if (!emu_->isPaused())
            live_.start();
    } else
        live_.stop();
    emit shownChanged(on);
}

void Debugger::refresh()
{
    fillRegisters();
    fillDisassembly(follow_->isChecked());
    fillMemory();
    fillStack();
    fillBreakpoints();
    updateActions();
}

void Debugger::onStopped(const QString &)
{
    live_.stop();
    updateActions();
    if (shown_)
        refresh();
}

void Debugger::onResumed()
{
    updateActions();
    if (shown_)
        live_.start();
}

void Debugger::updateActions()
{
    bool p = emu_->isPaused();
    aRun_->setEnabled(p);
    aPause_->setEnabled(!p);
    aStep_->setEnabled(p);
    aOver_->setEnabled(p);
    aTo_->setEnabled(p);
}

bool Debugger::parseAddress(const QString &text, uint16_t *a) const
{
    QString t = text.trimmed();
    if (t.isEmpty())
        return false;
    QString lo = t.toLower();
    static const QStringList regs{ "r0", "r1", "r2", "r3", "r4", "r5", "sp", "pc" };
    int r = regs.indexOf(lo);
    if (r < 0 && lo == QLatin1String("r6"))
        r = 6;
    if (r < 0 && lo == QLatin1String("r7"))
        r = 7;
    if (r >= 0) {
        *a = emu_->reg(r);
        return true;
    }
    bool ok = false;
    uint v;
    if (lo.startsWith(QLatin1String("0x")))
        v = lo.mid(2).toUInt(&ok, 16);
    else if (lo.endsWith(QLatin1Char('.')))
        v = lo.chopped(1).toUInt(&ok, 10);
    else
        v = lo.toUInt(&ok, 8);
    if (ok && v <= 0xFFFF) {
        *a = uint16_t(v);
        return true;
    }
    QByteArray n = t.toUpper().toLatin1();
    return !sym_lookup(emu_->symbols(), n.constData(), a) ||
           !sym_lookup(emu_->symbols(), t.toLatin1().constData(), a);
}

// -------------------------------------------------------------- registers
void Debugger::fillRegisters()
{
    for (int i = 0; i < 8; i++) {
        uint16_t v = emu_->reg(i);
        QString s = Emulator::octHex(v);
        QString sym = emu_->symbolAt(v);
        if (!sym.isEmpty() && (i >= 6 || v >= 01000))
            s += QStringLiteral("  ") + sym;
        setCell(regs_, i, 1, s);
    }
    setCell(regs_, 8, 1, psw(emu_->reg(8)));
    setCell(regs_, 9, 1, QString::number(emu_->cycles()));
    setCell(regs_, 10, 1, QString::number(emu_->instructions()));
}

void Debugger::editRegister(int row)
{
    if (row > 8 || !emu_->isPaused())
        return;
    bool ok;
    QString cur = QString::number(emu_->reg(row), 8);
    QString t = QInputDialog::getText(win_, tr("Register"), tr("%1 (octal, 0x hexadecimal):")
                                      .arg(QLatin1String(REG_NAMES[row])), QLineEdit::Normal, cur, &ok);
    if (!ok)
        return;
    uint16_t v;
    if (!parseAddress(t, &v)) {
        QMessageBox::warning(win_, tr("Register"), tr("%1: not a number").arg(t));
        return;
    }
    emu_->setReg(row, v);
    refresh();
}

// ------------------------------------------------------------ disassembly
uint16_t Debugger::disasmStart(uint16_t pc) const
{
    // a start a few instructions before the PC whose decoding lands on it
    for (int back = 24; back > 0; back -= 2) {
        uint16_t a = uint16_t(pc - back), w0;
        int n = 0;
        bool readable = true;
        while (a < pc && n < 12 && (readable = emu_->readWord(a, &w0))) {
            int w;
            emu_->disassemble(a, &w);
            a = uint16_t(a + 2 * w);
            n++;
        }
        if (readable && a == pc && n >= 3)
            return uint16_t(pc - back);
    }
    return pc;
}

void Debugger::fillDisassembly(bool followPc)
{
    uint16_t pc = emu_->reg(7);
    if (followPc) {
        bool inView = false;
        for (int i = 4; i < disLines_.size() - 8; i++)
            inView |= disLines_[i] == pc;
        if (!inView)
            disTop_ = disasmStart(pc);
    }
    disLines_.clear();
    uint16_t a = disTop_;
    QFont bold = dis_->font();
    bold.setBold(true);
    int pcRow = -1;
    for (int r = 0; r < DIS_LINES; r++) {
        int words;
        uint16_t w;
        bool there = emu_->readWord(a, &w);
        QString text = there ? emu_->disassemble(a, &words) : tr("(no memory here)");
        if (!there)
            words = 1;
        if (a == pc)
            pcRow = r;
        QStringList ws;
        for (int k = 0; k < words; k++)
            ws << (emu_->readWord(uint16_t(a + 2 * k), &w) ? QString::number(w, 8).rightJustified(6, QLatin1Char('0'))
                                                           : QStringLiteral("------"));
        const char *lab = sym_exact(emu_->symbols(), a);
        setCell(dis_, r, 0, emu_->isBreakpoint(a) ? QStringLiteral("●") : QString());
        setCell(dis_, r, 1, Emulator::octHex(a));
        setCell(dis_, r, 2, ws.join(QLatin1Char(' ')));
        setCell(dis_, r, 3, lab ? QString::fromLatin1(lab) + QLatin1Char(':') : QString());
        setCell(dis_, r, 4, text);
        dis_->item(r, 0)->setForeground(QColor(0xD0, 0x20, 0x20));
        for (int c = 0; c < 5; c++) {
            QTableWidgetItem *it = dis_->item(r, c);
            it->setBackground(a == pc ? QColor(0xFF, 0xF0, 0xA0) : QBrush());
            it->setFont(a == pc ? bold : dis_->font());
        }
        disLines_ << a;
        a = uint16_t(a + 2 * words);
    }
    dis_->resizeColumnToContents(1);
    dis_->resizeColumnToContents(2);
    dis_->resizeColumnToContents(3);
    if (pcRow >= 0 && followPc)
        dis_->scrollToItem(dis_->item(pcRow, 1), QAbstractItemView::PositionAtCenter);
}

void Debugger::disasmMenu(const QPoint &p)
{
    int r = dis_->rowAt(p.y());
    if (r < 0 || r >= disLines_.size())
        return;
    uint16_t a = disLines_[r];
    QMenu m;
    m.addAction(emu_->isBreakpoint(a) ? tr("Clear breakpoint") : tr("Set breakpoint"), [this, a] {
        emu_->toggleBreakpoint(a);
        fillDisassembly(false);
        fillBreakpoints();
    });
    QAction *to = m.addAction(tr("Run to here"), [this, a] { emu_->runTo(a); });
    QAction *pcHere = m.addAction(tr("Set the PC here"), [this, a] {
        emu_->setReg(7, a);
        refresh();
    });
    to->setEnabled(emu_->isPaused());
    pcHere->setEnabled(emu_->isPaused());
    m.addSeparator();
    m.addAction(tr("Go to the PC"), [this] {
        follow_->setChecked(true);
        disTop_ = disasmStart(emu_->reg(7));
        fillDisassembly(false);
    });
    m.exec(dis_->viewport()->mapToGlobal(p));
}

void Debugger::runToCursor()
{
    int r = dis_->currentRow();
    if (r < 0 || r >= disLines_.size()) {
        QMessageBox::information(win_, tr("Run to cursor"),
                                 tr("Choose a line in the disassembly first."));
        return;
    }
    emu_->runTo(disLines_[r]);
}

// ----------------------------------------------------------------- memory
void Debugger::fillMemory()
{
    for (int r = 0; r < MEM_ROWS; r++) {
        uint16_t a = uint16_t(memTop_ + 16 * r);
        setCell(mem_, r, 0, Emulator::octHex(a));
        QString chars;
        for (int k = 0; k < 8; k++) {
            uint16_t w;
            if (emu_->readWord(uint16_t(a + 2 * k), &w)) {
                setCell(mem_, r, 1 + k, QString::number(w, 8).rightJustified(6, QLatin1Char('0')));
                for (int b = 0; b < 2; b++) {
                    int c = (w >> (8 * b)) & 0xFF;
                    chars += c >= 0x20 && c < 0x7F ? QChar(c) : QChar('.');
                }
            } else {
                setCell(mem_, r, 1 + k, QStringLiteral("------"));
                chars += QStringLiteral("  ");
            }
        }
        setCell(mem_, r, 9, chars);
    }
    mem_->resizeColumnsToContents();
}

void Debugger::editMemory(int row, int col)
{
    if (col < 1 || col > 8)
        return;
    if (!emu_->isPaused()) {
        QMessageBox::information(win_, tr("Memory"), tr("Pause the machine to change its memory."));
        return;
    }
    uint16_t a = uint16_t(memTop_ + 16 * row + 2 * (col - 1)), w = 0;
    emu_->readWord(a, &w);
    bool ok;
    QString t = QInputDialog::getText(win_, tr("Memory"), tr("The word at %1 (octal, 0x hexadecimal):")
                                      .arg(Emulator::octHex(a)), QLineEdit::Normal,
                                      QString::number(w, 8), &ok);
    if (!ok)
        return;
    uint16_t v;
    if (!parseAddress(t, &v) || !emu_->writeWord(a, v))
        QMessageBox::warning(win_, tr("Memory"), tr("Cannot write %1 there.").arg(t));
    refresh();
}

// ------------------------------------------------------------------ stack
void Debugger::fillStack()
{
    uint16_t sp = emu_->reg(6);
    for (int r = 0; r < STACK_ROWS; r++) {
        uint16_t a = uint16_t(sp + 2 * r), w;
        setCell(stack_, r, 0, Emulator::octHex(a));
        if (emu_->readWord(a, &w)) {
            setCell(stack_, r, 1, Emulator::octHex(w));
            setCell(stack_, r, 2, emu_->symbolAt(w));
        } else {
            setCell(stack_, r, 1, QStringLiteral("------"));
            setCell(stack_, r, 2, QString());
        }
    }
    stack_->resizeColumnsToContents();
}

// ------------------------------------------------------------ breakpoints
void Debugger::fillBreakpoints()
{
    bps_->clear();
    for (uint16_t a : emu_->breakpoints()) {
        QString s = Emulator::octHex(a);
        QString sym = emu_->symbolAt(a);
        if (!sym.isEmpty())
            s += QStringLiteral("  ") + sym;
        auto *it = new QListWidgetItem(s, bps_);
        it->setData(Qt::UserRole, uint(a));
    }
}
