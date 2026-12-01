// main.cpp - The uPDP-11 emulator's desktop application (Qt)
//
//   updp11gui [options] machine.emu
//
// tools/emu.py --gui prepares the machine's images (ROM, font, flash with the
// firmware, symbols) in emu/build/<machine>/ and starts it with them. Without
// arguments it opens the machine of the last time. Options:
//   --rom FILE --font FILE --sym FILE   the prepared files (--sym, several)
//   --flash FILE      the configuration flash (with the firmware)
//   --sd FILE         the SD card (instead of the last one); --nosd: empty
//   --default-sd FILE the card when the settings have none
//   --sdsc            an SDSC card
//   --set W.K=V       change the machine file
//   --dir DIR         where the settings go (gui.ini); the machine's build directory
//   --program FILE    a BASIC program to type and run once the firmware is up
//   --fast            as fast as it goes
//   --debug           start paused, with the debugger
//   --grab S FILE     (tests) after S seconds, a picture of the window, and quit
//   --screen FILE     (tests) at the end, the VGA screen as text
#include <QApplication>
#include <QDir>
#include <QFileInfo>
#include <QMessageBox>
#include <QProxyStyle>
#include <QSettings>

#include "emulator.h"
#include "mainwindow.h"

namespace {

// The Alt key belongs to the machine: no menu bar navigation with it
class Style : public QProxyStyle {
public:
    int styleHint(StyleHint h, const QStyleOption *o, const QWidget *w,
                  QStyleHintReturn *r) const override
    {
        if (h == QStyle::SH_MenuBar_AltKeyNavigation)
            return 0;
        return QProxyStyle::styleHint(h, o, w, r);
    }
};

int fail(const QString &msg)
{
    QMessageBox::critical(nullptr, QObject::tr("uPDP-11 emulator"), msg);
    return 1;
}

}  // namespace

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    QApplication::setApplicationName(QStringLiteral("uPDP-11 emulator"));
    QApplication::setOrganizationName(QStringLiteral("uPDP-11"));
    app.setStyle(new Style);

    QStringList args = app.arguments().mid(1);
    QSettings last(QSettings::IniFormat, QSettings::UserScope, QStringLiteral("uPDP-11"),
                   QStringLiteral("emulator"));
    if (args.isEmpty())                             // the machine of the last time
        args = last.value(QStringLiteral("args")).toStringList();
    else {
        QStringList keep;                           // (not the one-time ones)
        for (int i = 0; i < args.size(); i++) {
            const QString &a = args[i];
            if (a == QLatin1String("--program") || a == QLatin1String("--grab") ||
                a == QLatin1String("--screen")) {
                i += a == QLatin1String("--grab") ? 2 : 1;
                continue;
            }
            if (a == QLatin1String("--debug") || a == QLatin1String("--fast"))
                continue;
            keep << a;
        }
        last.setValue(QStringLiteral("args"), keep);
    }

    EmuOptions eo;
    GuiOptions go;
    QString dir;
    for (int i = 0; i < args.size(); i++) {
        const QString &a = args[i];
        auto next = [&]() -> QString { return i + 1 < args.size() ? args[++i] : QString(); };
        if (a == QLatin1String("--rom"))
            eo.rom = next();
        else if (a == QLatin1String("--font"))
            eo.font = next();
        else if (a == QLatin1String("--sym"))
            eo.syms << next();
        else if (a == QLatin1String("--flash"))
            eo.flash = next();
        else if (a == QLatin1String("--sd")) {
            eo.sd = next();
            go.sdGiven = true;
        } else if (a == QLatin1String("--nosd")) {
            eo.sd.clear();
            go.sdGiven = true;
        } else if (a == QLatin1String("--default-sd"))
            go.defaultSd = next();
        else if (a == QLatin1String("--sdsc"))
            eo.sdsc = true;
        else if (a == QLatin1String("--set"))
            eo.sets << next();
        else if (a == QLatin1String("--dir"))
            dir = next();
        else if (a == QLatin1String("--program"))
            go.program = next();
        else if (a == QLatin1String("--fast"))
            go.speed = 0;
        else if (a == QLatin1String("--debug"))
            go.debug = true;
        else if (a == QLatin1String("--grab")) {
            go.grabAfter = next().toDouble();
            go.grabFile = next();
        } else if (a == QLatin1String("--screen"))
            go.screenFile = next();
        else if (a.startsWith(QLatin1String("--")))
            return fail(QObject::tr("Unknown option: %1").arg(a));
        else
            eo.emu = a;
    }
    if (eo.emu.isEmpty())
        return fail(QObject::tr("No machine: start it with tools/emu.py --gui [machine], "
                                "which prepares its images."));
    if (dir.isEmpty())
        dir = QFileInfo(eo.emu).absolutePath();
    QDir().mkpath(dir);
    go.settings = QDir(dir).filePath(QStringLiteral("gui.ini"));
    if (!go.sdGiven && !go.defaultSd.isEmpty())
        eo.sd = go.defaultSd;

    Emulator emu;
    QString err;
    if (!emu.open(eo, &err))
        return fail(err);
    MainWindow w(&emu, go);
    w.show();
    w.startMachine();
    return app.exec();
}
