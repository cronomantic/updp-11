// mainwindow.cpp - The main window (mainwindow.h)
#include "mainwindow.h"

#include <QApplication>
#include <QCheckBox>
#include <QCloseEvent>
#include <QDateTime>
#include <QDialog>
#include <QDialogButtonBox>
#include <QDockWidget>
#include <QDir>
#include <QDragEnterEvent>
#include <QFile>
#include <QFileDialog>
#include <QFileInfo>
#include <QGridLayout>
#include <QInputDialog>
#include <QLineEdit>
#include <QMenuBar>
#include <QMessageBox>
#include <QMimeData>
#include <QPainter>
#include <QProcess>
#include <QStatusBar>
#include <QToolBar>
#include <QVBoxLayout>

#include "console.h"
#include "debugger.h"
#include "emulator.h"
#include "screen.h"

namespace {

const int SPEEDS[] = { 25, 50, 100, 200, 400, 0 };
const QString SPANISH = QString::fromUtf16(u"\u00E1\u00E9\u00ED\u00F3\u00FA\u00F1\u00D1\u00FC\u00BF\u00A1\u00AA\u00BA\u00E7\u00C7\u20AC\u03C0");    // console codes 10-1F

QPixmap ledPixmap(bool on)
{
    QPixmap p(12, 12);
    p.fill(Qt::transparent);
    QPainter g(&p);
    g.setRenderHint(QPainter::Antialiasing);
    g.setPen(QColor(0x30, 0x30, 0x30));
    g.setBrush(on ? QColor(0x30, 0xE0, 0x40) : QColor(0x20, 0x40, 0x20));
    g.drawEllipse(1, 1, 10, 10);
    return p;
}

// "\tRight Ctrl+X" after a menu text: the host key shortcut it shows
QString host(const QString &text, const QString &key)
{
    return text + QStringLiteral("\t") + QObject::tr("Right Ctrl+%1").arg(key);
}

}  // namespace

MainWindow::MainWindow(Emulator *emu, const GuiOptions &o, QWidget *parent)
    : QMainWindow(parent), emu_(emu), opt_(o), set_(o.settings, QSettings::IniFormat)
{
    setObjectName(QStringLiteral("main"));
    setAcceptDrops(true);
    setWindowIcon(QIcon());
    if (emu_->hasScreen()) {
        screen_ = new ScreenWidget(emu_, this);
        setCentralWidget(screen_);
        connect(emu_, &Emulator::frameReady, screen_, &ScreenWidget::updateFrame);
        connect(screen_, &ScreenWidget::hostCommand, this, &MainWindow::hostCommand);
        connect(screen_, &ScreenWidget::debugKey, this, [this] { showDebugger(!dbg_->isShown()); });
        connect(screen_, &ScreenWidget::buttonKey, emu_, &Emulator::button);
        if (emu_->hasConsole()) {
            conWin_ = new ConsoleWindow(emu_, tr("Serial console - %1").arg(emu_->name()));
            connect(conWin_, &ConsoleWindow::visibilityChanged, this, [this](bool on) {
                if (aConsole_)
                    aConsole_->setChecked(on);
            });
        }
    } else {
        console_ = new ConsoleView(emu_, this);
        setCentralWidget(console_);
    }
    dbg_ = new Debugger(emu_, this);
    addToolBar(Qt::TopToolBarArea, dbg_->toolBar());

    connect(emu_, &Emulator::stopped, this, &MainWindow::onStopped);
    connect(emu_, &Emulator::resumed, this, &MainWindow::onResumed);
    connect(emu_, &Emulator::statsChanged, this, &MainWindow::onStats);
    connect(emu_, &Emulator::ledsChanged, this, &MainWindow::onLeds);
    connect(emu_, &Emulator::consoleOutput, this, &MainWindow::onConsoleOutput);
    connect(emu_, &Emulator::storageChanged, this, &MainWindow::onStorage);
    connect(emu_, &Emulator::typingDone, this, [this] {
        stTyping_->hide();
        aStopTyping_->setEnabled(false);
    });

    createMenus();
    createStatusBar();
    restoreSettings();
    state_ = tr("Running");
    stState_->setText(state_);
    updateTitle();
    onStorage();
    onLeds(0);
}

// ------------------------------------------------------------------ menus
void MainWindow::createMenus()
{
    QMenuBar *mb = menuBar();

    // ---- File
    QMenu *f = mb->addMenu(tr("File"));
    QAction *a = f->addAction(host(tr("Open..."), QStringLiteral("O")), this, [this] {
        QString p = QFileDialog::getOpenFileName(this, tr("Open"), startDir(),
            tr("Card images and BASIC programs (*.img *.bas *.txt);;Card images (*.img);;"
               "BASIC programs (*.bas *.txt);;All files (*)"));
        if (!p.isEmpty())
            openFile(p);
    });
    a->setStatusTip(tr("A card image (.img) goes into the SD slot; a BASIC program is typed and run"));
    f->addSeparator();
    QAction *sdIn = f->addAction(host(tr("Insert SD card image..."), QStringLiteral("I")), this,
                                 &MainWindow::insertSd);
    QAction *sdNew = f->addAction(tr("New SD card image..."), this, &MainWindow::newSd);
    recentMenu_ = f->addMenu(tr("Recent SD card images"));
    aEject_ = f->addAction(tr("Eject SD card"), this, &MainWindow::ejectSd);
    for (QAction *x : { sdIn, sdNew, aEject_ })
        x->setEnabled(emu_->hasSd());
    recentMenu_->setEnabled(emu_->hasSd());
    f->addSeparator();
    f->addAction(tr("Flash image..."), this, &MainWindow::chooseFlash)->setEnabled(emu_->hasFlash());
    f->addSeparator();
    QAction *lb = f->addAction(host(tr("Load BASIC program and run..."), QStringLiteral("L")), this,
                               [this] { loadBasic(true); });
    QAction *tb = f->addAction(tr("Type BASIC program..."), this, [this] { loadBasic(false); });
    lb->setEnabled(emu_->canType());
    tb->setEnabled(emu_->canType());
    f->addAction(tr("Run executable..."), this, &MainWindow::runExecutable);
    f->addSeparator();
    f->addAction(tr("Save screenshot..."), this, &MainWindow::screenshot)->setEnabled(emu_->hasScreen());
    aRecord_ = f->addAction(tr("Record sound..."), this, &MainWindow::recordSound);
    aRecord_->setEnabled(emu_->hasSound());
    f->addSeparator();
    f->addAction(tr("Quit"), QKeySequence::Quit, this, &QWidget::close);

    // ---- Machine
    QMenu *m = mb->addMenu(tr("Machine"));
    QMenu *pm = m->addMenu(tr("Profile"));
    pm->setStatusTip(tr("The machine: its hardware and its images (emu/socs)"));
    QActionGroup *pg = new QActionGroup(this);
    for (const QString &n : profiles::names()) {
        QAction *x = pm->addAction(n);
        x->setCheckable(true);
        x->setChecked(n == opt_.profile.name);
        pg->addAction(x);
        connect(x, &QAction::triggered, this, [this, n] {
            if (n != opt_.profile.name)
                restart(n);
        });
    }
    pm->setEnabled(!pm->isEmpty());
    m->addAction(tr("Images..."), this, &MainWindow::chooseImages)
        ->setStatusTip(tr("The ROM, the font and the firmware of this profile"));
    m->addSeparator();
    aPause_ = m->addAction(host(tr("Pause"), QStringLiteral("P")), this, &MainWindow::togglePause);
    aPause_->setCheckable(true);
    m->addAction(host(tr("Reset"), QStringLiteral("R")), this, [this] { emu_->reset(); });
    QAction *btn = m->addAction(tr("Press the button") + QStringLiteral("\tF12"), this,
                                &MainWindow::pressButton);
    btn->setEnabled(emu_->hasButton());
    m->addAction(tr("Switches..."), this, &MainWindow::switches)->setEnabled(emu_->hasSwitches());
    QMenu *sp = m->addMenu(tr("Speed"));
    speedGroup_ = new QActionGroup(this);
    for (int s : SPEEDS) {
        QAction *x = sp->addAction(s ? tr("%1 %").arg(s) : tr("As fast as possible"));
        x->setCheckable(true);
        x->setData(s);
        speedGroup_->addAction(x);
        connect(x, &QAction::triggered, this, [this, s] { setSpeed(s); });
    }
    m->addSeparator();
    aStopTyping_ = m->addAction(tr("Stop typing"), this, [this] {
        emu_->stopTyping();
        stTyping_->hide();
        aStopTyping_->setEnabled(false);
    });
    aStopTyping_->setEnabled(false);

    // ---- View
    QMenu *v = mb->addMenu(tr("View"));
    if (screen_) {
        QMenu *sc = v->addMenu(tr("Size"));
        scaleGroup_ = new QActionGroup(this);
        for (int k = 1; k <= 4; k++) {
            QAction *x = sc->addAction(tr("%1 x (%2 x %3)").arg(k).arg(640 * k).arg(480 * k));
            x->setData(k);
            scaleGroup_->addAction(x);
            connect(x, &QAction::triggered, this, [this, k] { setScale(k); });
        }
        aPixel_ = v->addAction(tr("Whole pixels"), this, [this](bool on) { screen_->setPixelPerfect(on); });
        aPixel_->setCheckable(true);
        aPixel_->setStatusTip(tr("The picture only at whole multiples of 640 x 480"));
        aFull_ = v->addAction(host(tr("Full screen"), QStringLiteral("F")), this,
                              &MainWindow::toggleFullScreen);
        aFull_->setCheckable(true);
        v->addSeparator();
    }
    aConsole_ = v->addAction(host(tr("Serial console"), QStringLiteral("C")), this,
                             [this](bool on) { showConsole(on); });
    aConsole_->setCheckable(true);
    aConsole_->setEnabled(conWin_ != nullptr);
    aDebugger_ = v->addAction(tr("Debugger") + QStringLiteral("\tF11"), this,
                              [this](bool on) { showDebugger(on); });
    aDebugger_->setCheckable(true);
    connect(dbg_, &Debugger::shownChanged, aDebugger_, &QAction::setChecked);
    aStatus_ = v->addAction(tr("Status bar"), this, [this](bool on) { statusBar()->setVisible(on); });
    aStatus_->setCheckable(true);
    aStatus_->setChecked(true);

    // ---- Debug
    QMenu *d = mb->addMenu(tr("Debug"));
    d->addAction(tr("Continue"), this, [this] { emu_->setPaused(false); });
    d->addAction(tr("Step") + QStringLiteral("\t") + tr("Right Ctrl+S"), emu_, &Emulator::step);
    d->addAction(tr("Step over") + QStringLiteral("\t") + tr("Right Ctrl+N"), emu_, &Emulator::stepOver);
    d->addAction(tr("Run to cursor"), dbg_, &Debugger::runToCursor);
    d->addSeparator();
    d->addAction(tr("Remove all breakpoints"), this, [this] {
        emu_->clearBreakpoints();
        dbg_->refresh();
    });

    // ---- Help
    QMenu *h = mb->addMenu(tr("Help"));
    h->addAction(tr("Keyboard..."), this, &MainWindow::keyboardHelp);
    h->addAction(tr("About..."), this, &MainWindow::about);
    h->addAction(tr("About Qt..."), qApp, &QApplication::aboutQt);
}

void MainWindow::createStatusBar()
{
    QStatusBar *sb = statusBar();
    stState_ = new QLabel;
    stSpeed_ = new QLabel;
    stSd_ = new QLabel;
    stTyping_ = new QLabel(tr("Typing..."));
    stTyping_->hide();
    stSpeed_->setMinimumWidth(stSpeed_->fontMetrics().horizontalAdvance(QStringLiteral("888.8 MHz (8888 %)")));
    sb->addWidget(stState_, 1);
    sb->addPermanentWidget(stTyping_);
    sb->addPermanentWidget(stSd_);
    sb->addPermanentWidget(stSpeed_);
    for (int i = 0; i < emu_->ledCount(); i++) {
        auto *l = new QLabel;
        l->setPixmap(ledPixmap(false));
        l->setToolTip(tr("LED %1").arg(i));
        sb->addPermanentWidget(l);
        stLeds_ << l;
    }
}

// --------------------------------------------------------------- settings
void MainWindow::restoreSettings()
{
    int k = set_.value(QStringLiteral("scale"), 2).toInt();
    restoreGeometry(set_.value(QStringLiteral("geometry")).toByteArray());
    restoreState(set_.value(QStringLiteral("state")).toByteArray());
    if (!set_.contains(QStringLiteral("geometry"))) {
        if (screen_)
            setScale(k);
        else {                              // the console: some 80 x 25 characters
            QFontMetrics fm(console_->font());
            resize(fm.horizontalAdvance(QLatin1Char('M')) * 82 + 24, fm.lineSpacing() * 26 + 60);
        }
    }
    if (scaleGroup_)
        for (QAction *x : scaleGroup_->actions())
            x->setChecked(x->data().toInt() == k);
    if (aPixel_) {
        bool px = set_.value(QStringLiteral("wholePixels"), false).toBool();
        aPixel_->setChecked(px);
        screen_->setPixelPerfect(px);
    }
    bool st = set_.value(QStringLiteral("statusBar"), true).toBool();
    aStatus_->setChecked(st);
    statusBar()->setVisible(st);
    setSpeed(opt_.speed >= 0 ? opt_.speed : set_.value(QStringLiteral("speed"), 100).toInt());
    if (conWin_) {
        conWin_->restoreGeometry(set_.value(QStringLiteral("consoleGeometry")).toByteArray());
        if (set_.value(QStringLiteral("console"), false).toBool())
            showConsole(true);
    }
    // the card: the command line's, the last one, or the machine's own
    if (emu_->hasSd() && !opt_.sdGiven) {
        QString sd = set_.value(QStringLiteral("sd"), opt_.defaultSd).toString();
        if (set_.value(QStringLiteral("sdEmpty"), false).toBool())
            sd.clear();
        if (sd != emu_->sdImage()) {
            QString err;
            if (!emu_->swapSd(sd, &err))
                emu_->swapSd(QString(), &err);
        }
    }
    fillRecent();
    // the debugger panes are not shown at the start (unless --debug)
    for (QDockWidget *d : dbg_->docks())
        d->hide();
    dbg_->toolBar()->hide();
}

void MainWindow::saveSettings()
{
    if (full_)
        toggleFullScreen();
    bool dbgOn = dbg_->isShown();
    set_.setValue(QStringLiteral("geometry"), saveGeometry());
    set_.setValue(QStringLiteral("state"), saveState());
    set_.setValue(QStringLiteral("debugger"), dbgOn);
    if (scaleGroup_ && scaleGroup_->checkedAction())
        set_.setValue(QStringLiteral("scale"), scaleGroup_->checkedAction()->data());
    if (aPixel_)
        set_.setValue(QStringLiteral("wholePixels"), aPixel_->isChecked());
    set_.setValue(QStringLiteral("statusBar"), aStatus_->isChecked());
    if (opt_.speed < 0)
        set_.setValue(QStringLiteral("speed"), emu_->speed());
    if (conWin_) {
        set_.setValue(QStringLiteral("consoleGeometry"), conWin_->saveGeometry());
        set_.setValue(QStringLiteral("console"), conWin_->isVisible());
    }
    if (emu_->hasSd() && !opt_.sdGiven) {
        set_.setValue(QStringLiteral("sd"), emu_->sdImage());
        set_.setValue(QStringLiteral("sdEmpty"), emu_->sdImage().isEmpty());
    }
    set_.sync();
}

void MainWindow::startMachine()
{
    if (set_.value(QStringLiteral("debugger"), false).toBool() || opt_.debug)
        showDebugger(true);
    if (opt_.debug)
        emu_->setPaused(true);
    emu_->start();
    if (!opt_.program.isEmpty()) {          // after the firmware's start
        startTyping_.setInterval(100);
        connect(&startTyping_, &QTimer::timeout, this, [this] {
            if (emu_->cycles() < uint64_t(emu_->clockHz()) * 12 / 10)
                return;
            startTyping_.stop();
            openFile(opt_.program);
        });
        startTyping_.start();
    }
    if (opt_.grabAfter > 0) {               // (a test: a picture of the window)
        QTimer::singleShot(int(opt_.grabAfter * 1000), this, [this] {
            grab().save(opt_.grabFile);
            close();
        });
    }
    if (screen_)
        screen_->setFocus();
}

void MainWindow::closeEvent(QCloseEvent *e)
{
    if (!opt_.screenFile.isEmpty()) {
        QFile f(opt_.screenFile);
        if (f.open(QIODevice::WriteOnly | QIODevice::Text))
            f.write(emu_->screenText().join(QLatin1Char('\n')).toLatin1() + "\n");
    }
    saveSettings();
    if (conWin_)
        conWin_->close();
    emu_->shutdown();
    e->accept();
}

// ------------------------------------------------------------------ state
void MainWindow::updateTitle()
{
    QString t = tr("uPDP-11 - %1").arg(opt_.profile.name.isEmpty() ? emu_->name() : opt_.profile.name);
    if (emu_->isPaused())
        t += QStringLiteral(" [") + state_ + QStringLiteral("]");
    setWindowTitle(t);
}

void MainWindow::onStopped(const QString &why)
{
    state_ = why;
    stState_->setText(why);
    aPause_->setChecked(true);
    updateTitle();
}

void MainWindow::onResumed()
{
    state_ = tr("Running");
    stState_->setText(state_);
    aPause_->setChecked(false);
    updateTitle();
}

void MainWindow::onStats(double mhz, double percent)
{
    if (emu_->isPaused())
        stSpeed_->setText(tr("paused"));
    else
        stSpeed_->setText(tr("%1 MHz (%2 %)").arg(mhz, 0, 'f', 1).arg(percent, 0, 'f', 0));
}

void MainWindow::onLeds(uint32_t leds)
{
    for (int i = 0; i < stLeds_.size(); i++)
        stLeds_[i]->setPixmap(ledPixmap(leds & (1u << i)));
}

void MainWindow::onStorage()
{
    if (!emu_->hasSd()) {
        stSd_->hide();
        return;
    }
    QString sd = emu_->sdImage();
    stSd_->setText(sd.isEmpty() ? tr("SD: empty") : tr("SD: %1").arg(QFileInfo(sd).fileName()));
    stSd_->setToolTip(sd.isEmpty() ? tr("No card in the slot") : QDir::toNativeSeparators(sd));
    aEject_->setEnabled(!sd.isEmpty());
}

void MainWindow::onConsoleOutput(const QByteArray &b)
{
    if (console_) {
        console_->output(b);
        return;
    }
    if (!conWin_)
        return;
    conWin_->view()->output(b);
    if (!conWin_->isVisible() && !conAutoShown_) {      // the first time the program writes
        conAutoShown_ = true;
        showConsole(true);
    }
}

void MainWindow::changeEvent(QEvent *e)
{
    if (e->type() == QEvent::WindowStateChange && aFull_)
        aFull_->setChecked(isFullScreen());
    QMainWindow::changeEvent(e);
}

// --------------------------------------------------------------- commands
void MainWindow::hostCommand(int key)
{
    switch (key) {
    case Qt::Key_P: togglePause(); break;
    case Qt::Key_R: emu_->reset(); break;
    case Qt::Key_F: toggleFullScreen(); break;
    case Qt::Key_C: if (conWin_) showConsole(!conWin_->isVisible()); break;
    case Qt::Key_I: if (emu_->hasSd()) insertSd(); break;
    case Qt::Key_L: if (emu_->canType()) loadBasic(true); break;
    case Qt::Key_O:
        if (QAction *a = menuBar()->actions().value(0)->menu()->actions().value(0))
            a->trigger();
        break;
    case Qt::Key_S: emu_->step(); break;
    case Qt::Key_N: emu_->stepOver(); break;
    default: break;
    }
}

void MainWindow::togglePause()
{
    emu_->setPaused(!emu_->isPaused());
}

void MainWindow::setScale(int k)
{
    if (!screen_)
        return;
    if (isFullScreen())
        toggleFullScreen();
    showNormal();
    QSize extra = size() - screen_->size();         // the menus, the bars and the docks
    resize(QSize(640 * k, 480 * k) + extra);
    if (scaleGroup_)
        for (QAction *x : scaleGroup_->actions())
            x->setChecked(x->data().toInt() == k);
}

void MainWindow::setSpeed(int percent)
{
    emu_->setSpeed(percent);
    if (speedGroup_)
        for (QAction *x : speedGroup_->actions())
            x->setChecked(x->data().toInt() == percent);
}

void MainWindow::toggleFullScreen()
{
    full_ = !isFullScreen();
    if (full_) {
        menuBar()->hide();
        statusBar()->hide();
        dbg_->toolBar()->hide();
        showFullScreen();
    } else {
        showNormal();
        menuBar()->show();
        statusBar()->setVisible(aStatus_->isChecked());
        dbg_->toolBar()->setVisible(dbg_->isShown());
    }
    if (aFull_)
        aFull_->setChecked(full_);
    if (screen_)
        screen_->setFocus();
}

void MainWindow::showConsole(bool on)
{
    if (!conWin_)
        return;
    conWin_->setVisible(on);
    if (on) {
        conWin_->raise();
        conWin_->activateWindow();
    }
    aConsole_->setChecked(on);
}

void MainWindow::showDebugger(bool on)
{
    if (on && isFullScreen())
        toggleFullScreen();
    dbg_->setShown(on);
    aDebugger_->setChecked(on);
}

void MainWindow::pressButton()
{
    emu_->button(true);
    QTimer::singleShot(200, emu_, [this] { emu_->button(false); });
}

// ------------------------------------------------------------------ files
QString MainWindow::startDir() const
{
    return set_.value(QStringLiteral("lastDir"), QDir::homePath()).toString();
}

void MainWindow::rememberDir(const QString &file)
{
    set_.setValue(QStringLiteral("lastDir"), QFileInfo(file).absolutePath());
}

void MainWindow::openFile(const QString &path)
{
    QString ext = QFileInfo(path).suffix().toLower();
    if (ext == QLatin1String("bas") || ext == QLatin1String("txt")) {
        if (!emu_->canType()) {
            QMessageBox::warning(this, tr("BASIC program"),
                                 tr("This machine has no BASIC to type the program into."));
            return;
        }
        typeBasic(path, true);
    } else if (emu_->hasSd())
        useSd(path);
    else
        QMessageBox::warning(this, tr("Open"), tr("This machine has no SD card slot."));
}

bool MainWindow::useSd(const QString &path)
{
    QString err;
    if (!emu_->swapSd(path, &err)) {
        QMessageBox::warning(this, tr("SD card"), err);
        return false;
    }
    if (!path.isEmpty()) {
        addRecent(path);
        rememberDir(path);
    }
    return true;
}

void MainWindow::insertSd()
{
    QString p = QFileDialog::getOpenFileName(this, tr("Insert SD card image"), startDir(),
                                             tr("Card images (*.img *.bin);;All files (*)"));
    if (!p.isEmpty())
        useSd(p);
}

void MainWindow::newSd()
{
    QString p = QFileDialog::getSaveFileName(this, tr("New SD card image"), startDir() + QStringLiteral("/card.img"),
                                             tr("Card images (*.img)"));
    if (p.isEmpty())
        return;
    bool ok;
    int mb = QInputDialog::getInt(this, tr("New SD card image"),
                                  tr("Size in MB (the firmware uses the first 8):"), 32, 8, 4096, 8, &ok);
    if (!ok)
        return;
    QFile f(p);
    if (!f.open(QIODevice::WriteOnly | QIODevice::Truncate) || !f.resize(qint64(mb) << 20)) {
        QMessageBox::warning(this, tr("New SD card image"), tr("%1: cannot write").arg(p));
        return;
    }
    f.close();
    useSd(p);
}

void MainWindow::ejectSd()
{
    useSd(QString());
}

void MainWindow::addRecent(const QString &path)
{
    QStringList r = set_.value(QStringLiteral("recentSd")).toStringList();
    r.removeAll(path);
    r.prepend(path);
    while (r.size() > 8)
        r.removeLast();
    set_.setValue(QStringLiteral("recentSd"), r);
    fillRecent();
}

void MainWindow::fillRecent()
{
    recentMenu_->clear();
    QStringList r = set_.value(QStringLiteral("recentSd")).toStringList();
    for (const QString &p : r)
        recentMenu_->addAction(QDir::toNativeSeparators(p), this, [this, p] { useSd(p); });
    recentMenu_->setEnabled(emu_->hasSd() && !r.isEmpty());
}

void MainWindow::chooseFlash()
{
    QString p = QFileDialog::getOpenFileName(this, tr("Flash image"), startDir(),
                                             tr("Flash images (*.img *.bin);;All files (*)"));
    if (p.isEmpty())
        return;
    QString err;
    if (!emu_->swapFlash(p, &err)) {
        QMessageBox::warning(this, tr("Flash image"), err);
        return;
    }
    rememberDir(p);
    if (QMessageBox::question(this, tr("Flash image"),
                              tr("The ROM reads the firmware from the flash when it starts. Reset now?"))
        == QMessageBox::Yes)
        emu_->reset();
}

void MainWindow::chooseImages()
{
    ImagesDialog d(opt_.profile, &set_, QString(), this);
    if (d.exec() != QDialog::Accepted)
        return;
    if (QMessageBox::question(this, tr("Images"),
                              tr("The images are loaded when the machine starts. Restart it now?"))
        == QMessageBox::Yes)
        restart(opt_.profile.name);
}

void MainWindow::restart(const QString &profile)
{
    // the arguments: the profile (by name if it is one of emu/socs, else its file)
    QString arg = profiles::names().contains(profile) ? profile : opt_.profile.emu;
    if (!close())
        return;
    if (!QProcess::startDetached(QCoreApplication::applicationFilePath(), { arg }))
        QMessageBox::warning(nullptr, tr("Profile"), tr("The application cannot start again."));
}

// A .px (ld11) run straight away, as the emulator's --exec (docs/loader.md)
void MainWindow::runExecutable()
{
    QString p = QFileDialog::getOpenFileName(this, tr("Run executable"), startDir(),
                                             tr("Executables (*.px);;All files (*)"));
    if (p.isEmpty())
        return;
    QString e = emu_->exec(p);
    if (!e.isEmpty())
        QMessageBox::warning(this, tr("Run executable"), e);
}

void MainWindow::loadBasic(bool run)
{
    QString p = QFileDialog::getOpenFileName(this, run ? tr("Load BASIC program and run") : tr("Type BASIC program"),
                                             startDir(), tr("BASIC programs (*.bas *.txt);;All files (*)"));
    if (!p.isEmpty())
        typeBasic(p, run);
}

bool MainWindow::typeBasic(const QString &path, bool run)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly)) {
        QMessageBox::warning(this, tr("BASIC program"), tr("%1: cannot open").arg(path));
        return false;
    }
    QString text = QString::fromUtf8(f.readAll());
    text.replace(QStringLiteral("\r\n"), QStringLiteral("\n")).replace(QLatin1Char('\r'), QLatin1Char('\n'));
    QByteArray codes;
    if (run)
        codes += "NEW\r";
    int n = 0;
    const QStringList lines = text.split(QLatin1Char('\n'));
    for (const QString &line : lines) {
        n++;
        if (line.trimmed().isEmpty())
            continue;
        for (QChar ch : line) {
            int k = SPANISH.indexOf(ch);
            if (k >= 0)
                codes += char(0x10 + k);
            else if (ch == QLatin1Char('\t'))
                codes += ' ';
            else if (ch.unicode() >= 0x20 && ch.unicode() < 0x7F)
                codes += char(ch.unicode());
            else {
                QMessageBox::warning(this, tr("BASIC program"),
                                     tr("%1, line %2: the console has no '%3'.").arg(path).arg(n).arg(ch));
                return false;
            }
        }
        codes += '\r';
    }
    if (run)
        codes += "RUN\r";
    rememberDir(path);
    emu_->type(codes);
    stTyping_->setText(tr("Typing %1...").arg(QFileInfo(path).fileName()));
    stTyping_->show();
    aStopTyping_->setEnabled(true);
    if (screen_)
        screen_->setFocus();
    return true;
}

void MainWindow::screenshot()
{
    QString name = QStringLiteral("updp11-%1.png").arg(QDateTime::currentDateTime().toString(QStringLiteral("yyyyMMdd-HHmmss")));
    QString p = QFileDialog::getSaveFileName(this, tr("Save screenshot"), startDir() + QLatin1Char('/') + name,
                                             tr("PNG images (*.png);;BMP images (*.bmp)"));
    if (p.isEmpty())
        return;
    if (!emu_->frame().save(p))
        QMessageBox::warning(this, tr("Save screenshot"), tr("%1: cannot write").arg(p));
    rememberDir(p);
}

void MainWindow::recordSound()
{
    if (emu_->recording()) {
        emu_->stopWav();
        aRecord_->setText(tr("Record sound..."));
        return;
    }
    QString name = QStringLiteral("updp11-%1.wav").arg(QDateTime::currentDateTime().toString(QStringLiteral("yyyyMMdd-HHmmss")));
    QString p = QFileDialog::getSaveFileName(this, tr("Record sound"), startDir() + QLatin1Char('/') + name,
                                             tr("WAV files (*.wav)"));
    if (p.isEmpty())
        return;
    QString err;
    if (!emu_->startWav(p, &err)) {
        QMessageBox::warning(this, tr("Record sound"), err);
        return;
    }
    rememberDir(p);
    aRecord_->setText(tr("Stop recording"));
}

void MainWindow::dragEnterEvent(QDragEnterEvent *e)
{
    if (e->mimeData()->hasUrls() && e->mimeData()->urls().size() == 1 && e->mimeData()->urls()[0].isLocalFile())
        e->acceptProposedAction();
}

void MainWindow::dropEvent(QDropEvent *e)
{
    openFile(e->mimeData()->urls()[0].toLocalFile());
    activateWindow();
}

// ---------------------------------------------------------------- dialogs
void MainWindow::switches()
{
    QDialog d(this);
    d.setWindowTitle(tr("Switches"));
    auto *l = new QVBoxLayout(&d);
    auto *g = new QGridLayout;
    QList<QCheckBox *> bits;
    uint16_t cur = emu_->switches();
    for (int b = 15; b >= 0; b--) {
        auto *c = new QCheckBox(QString::number(b));
        c->setChecked(cur & (1u << b));
        g->addWidget(c, 0, 15 - b);
        bits.prepend(c);
    }
    l->addLayout(g);
    auto *val = new QLineEdit(QString::number(cur, 8).rightJustified(6, QLatin1Char('0')));
    auto *disp = new QLabel(tr("Display register: %1").arg(Emulator::octHex(emu_->display())));
    l->addWidget(new QLabel(tr("Value (octal):")));
    l->addWidget(val);
    l->addWidget(disp);
    auto sync = [&] {
        uint16_t v = 0;
        for (int b = 0; b < 16; b++)
            if (bits[b]->isChecked())
                v |= uint16_t(1u << b);
        val->setText(QString::number(v, 8).rightJustified(6, QLatin1Char('0')));
    };
    for (QCheckBox *c : bits)
        connect(c, &QCheckBox::toggled, &d, sync);
    connect(val, &QLineEdit::editingFinished, &d, [&] {
        bool ok;
        uint v = val->text().toUInt(&ok, 8);
        if (ok && v <= 0xFFFF)
            for (int b = 0; b < 16; b++)
                bits[b]->setChecked(v & (1u << b));
    });
    auto *bb = new QDialogButtonBox(QDialogButtonBox::Ok | QDialogButtonBox::Cancel);
    connect(bb, &QDialogButtonBox::accepted, &d, &QDialog::accept);
    connect(bb, &QDialogButtonBox::rejected, &d, &QDialog::reject);
    l->addWidget(bb);
    if (d.exec() == QDialog::Accepted) {
        bool ok;
        uint v = val->text().toUInt(&ok, 8);
        if (ok && v <= 0xFFFF)
            emu_->setSwitches(uint16_t(v));
    }
}

void MainWindow::keyboardHelp()
{
    QMessageBox::information(this, tr("Keyboard"), tr(
        "<p>The PC keyboard is the machine's PS/2 keyboard, by the position of the keys: "
        "the machine's firmware gives them its own layout.</p>"
        "<p>The <b>right Ctrl</b> is the emulator's key; with it held:</p>"
        "<table>"
        "<tr><td>P</td><td>pause / continue</td></tr>"
        "<tr><td>R</td><td>reset</td></tr>"
        "<tr><td>F</td><td>full screen</td></tr>"
        "<tr><td>C</td><td>serial console</td></tr>"
        "<tr><td>O</td><td>open a card image or a BASIC program</td></tr>"
        "<tr><td>I</td><td>insert an SD card image</td></tr>"
        "<tr><td>L</td><td>load a BASIC program and run it</td></tr>"
        "<tr><td>S, N</td><td>step, step over (paused)</td></tr>"
        "</table>"
        "<p><b>F11</b> shows or hides the debugger; <b>F12</b> is the board's button.</p>"
        "<p>A card image or a BASIC program can also be dropped on the window.</p>"));
}

void MainWindow::about()
{
    QMessageBox::about(this, tr("About"), tr(
        "<h3>uPDP-11 emulator</h3>"
        "<p>The machine: %1, at %2 MHz.</p>"
        "<p>A PDP-11 compatible computer on an FPGA board, emulated: the same core in C "
        "as the command line emulator (emu/src), with Qt for the windows and SDL for the sound.</p>")
        .arg(emu_->name()).arg(double(emu_->clockHz()) / 1e6, 0, 'f', 2));
}
