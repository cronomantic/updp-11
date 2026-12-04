// mainwindow.h - The emulator's main window
//
// The screen (or, in a machine without one, the serial console), the menus
// (File, Machine, View, Debug, Help), the status bar (state, speed, card,
// LEDs) and the files dropped on it (.img: the SD card; .bas: a BASIC program,
// typed and run). The settings are kept in an .ini file of the machine.
#pragma once

#include <QActionGroup>
#include <QLabel>
#include <QMainWindow>
#include <QSettings>
#include <QStringList>
#include <QTimer>

#include "profiles.h"

class ConsoleView;
class ConsoleWindow;
class Debugger;
class Emulator;
class ScreenWidget;

struct GuiOptions {
    Profile profile;            // the machine's profile
    QString settings;           // the profile's .ini
    QString defaultSd;          // the card when the settings have none
    bool sdGiven = false;       // --sd / --nosd: they win over the settings
    QString program;            // --program: a BASIC program to type and run
    int speed = -1;             // --fast: 0
    bool debug = false;         // --debug: start paused, with the debugger
    double grabAfter = 0;       // --grab: a picture of the window, then quit
    QString grabFile;
    QString screenFile;         // --screen: the VGA text at the end (tests)
};

class MainWindow : public QMainWindow {
    Q_OBJECT

public:
    MainWindow(Emulator *emu, const GuiOptions &o, QWidget *parent = nullptr);
    void startMachine();

protected:
    void closeEvent(QCloseEvent *e) override;
    void dragEnterEvent(QDragEnterEvent *e) override;
    void dropEvent(QDropEvent *e) override;
    void changeEvent(QEvent *e) override;

private slots:
    void onStopped(const QString &why);
    void onResumed();
    void onStats(double mhz, double percent);
    void onLeds(uint32_t leds);
    void onConsoleOutput(const QByteArray &b);
    void onStorage();
    void hostCommand(int key);

private:
    void createMenus();
    void createStatusBar();
    void restoreSettings();
    void saveSettings();
    void setScale(int k);
    void setSpeed(int percent);
    void toggleFullScreen();
    void togglePause();
    void showConsole(bool on);
    void showDebugger(bool on);
    void pressButton();

    void insertSd();
    void newSd();
    void ejectSd();
    bool useSd(const QString &path);
    void chooseFlash();
    void chooseImages();
    void restart(const QString &profile);   // the application again, with a profile
    void loadBasic(bool run);
    void runExecutable();
    bool typeBasic(const QString &path, bool run);
    void screenshot();
    void recordSound();
    void switches();
    void keyboardHelp();
    void about();
    void openFile(const QString &path);
    void addRecent(const QString &path);
    void fillRecent();
    QString startDir() const;
    void rememberDir(const QString &file);
    void updateTitle();

    Emulator *emu_;
    GuiOptions opt_;
    QSettings set_;
    ScreenWidget *screen_ = nullptr;
    ConsoleView *console_ = nullptr;        // the central one (no screen)
    ConsoleWindow *conWin_ = nullptr;       // the window of its own
    bool conAutoShown_ = false;
    Debugger *dbg_ = nullptr;

    QAction *aPause_ = nullptr, *aFull_ = nullptr, *aConsole_ = nullptr, *aDebugger_ = nullptr;
    QAction *aEject_ = nullptr, *aRecord_ = nullptr, *aStatus_ = nullptr, *aPixel_ = nullptr;
    QAction *aStopTyping_ = nullptr;
    QMenu *recentMenu_ = nullptr;
    QActionGroup *scaleGroup_ = nullptr, *speedGroup_ = nullptr;

    QLabel *stState_, *stSpeed_, *stSd_, *stTyping_;
    QList<QLabel *> stLeds_;
    QString state_;
    bool full_ = false;
    QTimer startTyping_;
};
