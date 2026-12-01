// console.cpp - The serial console (console.h)
#include "console.h"

#include <QApplication>
#include <QClipboard>
#include <QContextMenuEvent>
#include <QFontDatabase>
#include <QKeyEvent>
#include <QMenu>
#include <QScrollBar>
#include <QTextBlock>
#include <QVBoxLayout>

#include "emulator.h"

ConsoleView::ConsoleView(Emulator *emu, QWidget *parent) : QPlainTextEdit(parent), emu_(emu)
{
    QFont f = QFontDatabase::systemFont(QFontDatabase::FixedFont);
    f.setPointSize(11);
    setFont(f);
    setReadOnly(true);
    setTextInteractionFlags(Qt::TextSelectableByMouse | Qt::TextSelectableByKeyboard);
    setUndoRedoEnabled(false);
    setMaximumBlockCount(5000);
    setLineWrapMode(QPlainTextEdit::WidgetWidth);
    setFocusPolicy(Qt::StrongFocus);
    QPalette p = palette();
    p.setColor(QPalette::Base, QColor(0x10, 0x10, 0x10));
    p.setColor(QPalette::Text, QColor(0xC8, 0xC8, 0xC8));
    setPalette(p);
    setCursorWidth(8);
}

void ConsoleView::putLine()
{
    QTextCursor c(document());
    c.movePosition(QTextCursor::End);
    c.movePosition(QTextCursor::StartOfBlock, QTextCursor::KeepAnchor);
    c.insertText(line_);
}

void ConsoleView::output(const QByteArray &b)
{
    QScrollBar *sb = verticalScrollBar();
    bool atEnd = sb->value() >= sb->maximum() - 2;
    QTextCursor c(document());
    c.beginEditBlock();
    for (char ch8 : b) {
        uint8_t ch = uint8_t(ch8);
        if (esc_ == 1) {                    // after ESC: "[" starts a sequence
            esc_ = ch == '[' ? 2 : 0;
            continue;
        }
        if (esc_ == 2) {                    // ... until its final byte
            if (ch >= 0x40 && ch <= 0x7E)
                esc_ = 0;
            continue;
        }
        switch (ch) {
        case 0x1B:
            esc_ = 1;
            break;
        case '\r':
            col_ = 0;
            break;
        case '\n':
            putLine();
            c.movePosition(QTextCursor::End);
            c.insertBlock();
            line_.clear();
            col_ = 0;
            break;
        case '\b':
            if (col_ > 0)
                col_--;
            break;
        case '\t':
            col_ = (col_ / 8 + 1) * 8;
            break;
        case 0x07:
            QApplication::beep();
            break;
        default:
            if (ch < 0x20 || ch == 0x7F)
                break;
            if (line_.size() < col_)
                line_ += QString(col_ - line_.size(), QLatin1Char(' '));
            if (col_ < line_.size())
                line_[col_] = QChar(ch);
            else
                line_ += QChar(ch);
            col_++;
        }
    }
    putLine();
    c.endEditBlock();
    QTextCursor end(document());
    end.movePosition(QTextCursor::End);
    end.movePosition(QTextCursor::StartOfBlock);
    end.movePosition(QTextCursor::Right, QTextCursor::MoveAnchor, qMin(col_, int(line_.size())));
    setTextCursor(end);
    if (atEnd)
        sb->setValue(sb->maximum());
}

void ConsoleView::clearScreen()
{
    clear();
    line_.clear();
    col_ = 0;
}

void ConsoleView::paste()
{
    QByteArray t = QApplication::clipboard()->text().toLatin1();
    t.replace("\r\n", "\r");
    t.replace('\n', '\r');
    emu_->consoleInput(t);
}

bool ConsoleView::focusNextPrevChild(bool)
{
    return false;                           // Tab goes to the machine
}

void ConsoleView::keyPressEvent(QKeyEvent *e)
{
    Qt::KeyboardModifiers mods = e->modifiers();
    if ((mods & Qt::ControlModifier) && (mods & Qt::ShiftModifier)) {
        if (e->key() == Qt::Key_C) {
            copy();
            return;
        }
        if (e->key() == Qt::Key_V) {
            paste();
            return;
        }
    }
    QByteArray out;
    switch (e->key()) {
    case Qt::Key_Return:
    case Qt::Key_Enter:
        out = "\r";
        break;
    case Qt::Key_Backspace:
        out = "\b";
        break;
    case Qt::Key_Delete:
        out = "\x7f";
        break;
    case Qt::Key_Escape:
        out = "\x1b";
        break;
    case Qt::Key_Tab:
        out = "\t";
        break;
    case Qt::Key_Up:
        out = "\x1b[A";
        break;
    case Qt::Key_Down:
        out = "\x1b[B";
        break;
    case Qt::Key_Right:
        out = "\x1b[C";
        break;
    case Qt::Key_Left:
        out = "\x1b[D";
        break;
    default:
        out = e->text().toLatin1();
    }
    if (!out.isEmpty())
        emu_->consoleInput(out);
}

void ConsoleView::contextMenuEvent(QContextMenuEvent *e)
{
    QMenu m(this);
    QAction *cp = m.addAction(tr("Copy"), this, &QPlainTextEdit::copy);
    cp->setShortcut(QKeySequence(tr("Ctrl+Shift+C")));
    cp->setEnabled(textCursor().hasSelection());
    QAction *ps = m.addAction(tr("Paste"), this, &ConsoleView::paste);
    ps->setShortcut(QKeySequence(tr("Ctrl+Shift+V")));
    m.addAction(tr("Select All"), this, &QPlainTextEdit::selectAll);
    m.addSeparator();
    m.addAction(tr("Clear"), this, &ConsoleView::clearScreen);
    m.exec(e->globalPos());
}

ConsoleWindow::ConsoleWindow(Emulator *emu, const QString &title, QWidget *parent)
    : QWidget(parent, Qt::Window), view_(new ConsoleView(emu, this))
{
    setWindowTitle(title);
    auto *l = new QVBoxLayout(this);
    l->setContentsMargins(0, 0, 0, 0);
    l->addWidget(view_);
    QFontMetrics fm(view_->font());
    resize(fm.horizontalAdvance(QLatin1Char('M')) * 82 + 24, fm.lineSpacing() * 26 + 12);
}

void ConsoleWindow::showEvent(QShowEvent *e)
{
    QWidget::showEvent(e);
    view_->setFocus();
    emit visibilityChanged(true);
}

void ConsoleWindow::hideEvent(QHideEvent *e)
{
    QWidget::hideEvent(e);
    emit visibilityChanged(false);
}
