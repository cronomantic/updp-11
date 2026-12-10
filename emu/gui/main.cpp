// main.cpp - The uPDP-11 emulator's desktop application (Qt)
//
//   updp11gui [options] [profile | machine.emu]
//
// The machine is a profile (profiles.h): a machine file of emu/socs, named
// by its profile (tang9k, tang20k, primer20k...) or by its path. Without one it
// opens the profile of the last time (tang20k the first time); Machine >
// Profile changes it. The images are the profile's own compiled ones
// (tools/images.py: build/<profile>/) or the ones chosen in Machine > Images;
// the flash and the SD card are flash.img and sd.img in the profile's data
// directory (emu/build/<profile>/), and the firmware image is written into
// that flash at every start. Options:
//   --rom FILE --font FILE  instead of the profile's images (this time only)
//   --firmware FILE   the firmware image (this time only)
//   --sym FILE        symbols for the debugger (several)
//   --flash FILE      the configuration flash, as it is (no firmware written)
//   --sd FILE         the SD card (instead of the last one); --nosd: empty
//   --default-sd FILE the card when the settings have none
//   --sdsc            an SDSC card
//   --set W.K=V       change the machine file
//   --dir DIR         the data directory (gui.ini, flash.img, sd.img)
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
#include <QPushButton>
#include <QSettings>

#include "emulator.h"
#include "mainwindow.h"
#include "profiles.h"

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

// The images in use are there, or the user chooses others (false: quit)
bool imagesThere(const Profile &p, QSettings &s)
{
    for (;;) {
        QString miss = profiles::missing(p, s);
        if (miss.isEmpty())
            return true;
        QString note = QObject::tr("These images of the profile %1 are missing:\n%2\n\n"
                                   "Build them with python tools/images.py %1, or choose others.")
                           .arg(p.name, miss);
        ImagesDialog d(p, &s, note);
        if (d.exec() != QDialog::Accepted)
            return false;
    }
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
    EmuOptions eo;
    GuiOptions go;
    QString dir, machine, rom, font, firmware;
    bool test = false;
    for (int i = 0; i < args.size(); i++) {
        const QString &a = args[i];
        auto next = [&]() -> QString { return i + 1 < args.size() ? args[++i] : QString(); };
        if (a == QLatin1String("--rom"))
            rom = next();
        else if (a == QLatin1String("--font"))
            font = next();
        else if (a == QLatin1String("--firmware"))
            firmware = next();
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
            test = true;
        } else if (a == QLatin1String("--screen")) {
            go.screenFile = next();
            test = true;
        } else if (a.startsWith(QLatin1String("--")))
            return fail(QObject::tr("Unknown option: %1").arg(a));
        else
            machine = a;
    }

    // the profile: the one given, the last one, tang20k or the first there is
    QStringList all = profiles::names();
    if (machine.isEmpty()) {                        // (if it is still there)
        QString prev = last.value(QStringLiteral("profile")).toString();
        if (all.contains(prev) || QFileInfo(prev).isFile())
            machine = prev;
    }
    if (machine.isEmpty())
        machine = all.contains(QStringLiteral("tang20k")) ? QStringLiteral("tang20k")
                                                          : all.value(0);
    if (machine.isEmpty())
        return fail(QObject::tr("No machine profiles: the machine files (emu/socs/*.emu) are "
                                "not next to the application."));
    Profile p;
    QString err;
    QString emuPath;
    if (!profiles::find(machine, &emuPath, &err) || !profiles::load(emuPath, &p, &err)) {
        return fail(err + QStringLiteral("\n\n") +
                    QObject::tr("Profiles: %1").arg(all.join(QStringLiteral(", "))));
    }
    if (!test)
        last.setValue(QStringLiteral("profile"), all.contains(machine) ? machine : p.emu);

    if (dir.isEmpty())
        dir = p.data;
    QDir().mkpath(dir);
    go.settings = QDir(dir).filePath(QStringLiteral("gui.ini"));
    go.profile = p;
    QSettings set(go.settings, QSettings::IniFormat);

    // the images: the command line's, the ones chosen, or the profile's
    if (rom.isEmpty() && font.isEmpty() && firmware.isEmpty() && !imagesThere(p, set))
        return 1;
    eo.emu = p.emu;
    eo.rom = rom.isEmpty() ? profiles::image(p, set, QStringLiteral("rom")) : rom;
    eo.font = font.isEmpty() ? profiles::image(p, set, QStringLiteral("font")) : font;
    if (rom.isEmpty() && !profiles::symbols(p, set, QStringLiteral("rom")).isEmpty())
        eo.syms << profiles::symbols(p, set, QStringLiteral("rom"));
    if (eo.flash.isEmpty() && p.hasFlash) {
        eo.flash = QDir(dir).filePath(QStringLiteral("flash.img"));
        QString fw = firmware.isEmpty() ? profiles::image(p, set, QStringLiteral("firmware")) : firmware;
        if (!fw.isEmpty()) {
            if (!profiles::writeFirmware(p, fw, eo.flash, &err))
                return fail(err);
            if (firmware.isEmpty() && !profiles::symbols(p, set, QStringLiteral("firmware")).isEmpty())
                eo.syms << profiles::symbols(p, set, QStringLiteral("firmware"));
        }
    }
    if (go.defaultSd.isEmpty() && p.hasSd)
        go.defaultSd = QDir(dir).filePath(QStringLiteral("sd.img"));
    if (!go.sdGiven && !go.defaultSd.isEmpty())
        eo.sd = go.defaultSd;

    Emulator emu;
    if (!emu.open(eo, &err))
        return fail(err);
    MainWindow w(&emu, go);
    w.show();
    w.startMachine();
    return app.exec();
}
