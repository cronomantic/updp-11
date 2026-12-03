// profiles.cpp - The machine profiles for the application (profiles.h)
#include "profiles.h"

#include <QCoreApplication>
#include <QDialogButtonBox>
#include <QDir>
#include <QFileDialog>
#include <QFileInfo>
#include <QGridLayout>
#include <QLabel>
#include <QLineEdit>
#include <QMessageBox>
#include <QPushButton>

#include <cstdio>
#include <cstring>

#include "core.h"

namespace {

QByteArray local(const QString &s)
{
    return QDir::toNativeSeparators(s).toLocal8Bit();
}

QString fromLocal(const char *s)
{
    return s[0] ? QDir::cleanPath(QString::fromLocal8Bit(s)) : QString();
}

QString key(const QString &kind)
{
    return QStringLiteral("images/") + kind;
}

QString own(const Profile &p, const QString &kind)
{
    if (kind == QLatin1String("rom"))
        return p.rom;
    if (kind == QLatin1String("font"))
        return p.font;
    return p.firmware;
}

}  // namespace

namespace profiles {

QString dir()
{
    QByteArray exe = local(QCoreApplication::applicationDirPath());
    char out[PROFILE_PATH];
    if (profile_dir(exe.constData(), out, sizeof out))
        return QString();
    return QDir(QString::fromLocal8Bit(out)).absolutePath();
}

QStringList names()
{
    QString d = dir();
    if (d.isEmpty())
        return {};
    QStringList out;
    for (const QFileInfo &f : QDir(d).entryInfoList({ QStringLiteral("*.emu") }, QDir::Files, QDir::Name))
        out << f.completeBaseName();
    return out;
}

bool find(const QString &arg, QString *emu, QString *err)
{
    QByteArray exe = local(QCoreApplication::applicationDirPath()), a = local(arg);
    char out[PROFILE_PATH], e[PROFILE_PATH + 200];
    if (profile_find(exe.constData(), a.constData(), out, sizeof out, e, sizeof e)) {
        *err = QString::fromLocal8Bit(e);
        return false;
    }
    *emu = QFileInfo(QString::fromLocal8Bit(out)).absoluteFilePath();
    return true;
}

bool load(const QString &emu, Profile *p, QString *err)
{
    profile_t pf;
    char e[PROFILE_PATH + 200];
    QByteArray path = local(emu);
    if (profile_load(&pf, path.constData(), e, sizeof e)) {
        *err = QString::fromLocal8Bit(e);
        return false;
    }
    p->emu = emu;
    p->name = QString::fromLocal8Bit(pf.name);
    p->data = fromLocal(pf.data);
    p->rom = fromLocal(pf.rom);
    p->font = fromLocal(pf.font);
    p->firmware = fromLocal(pf.fw);
    p->romSym = fromLocal(pf.rom_sym);
    p->fwSym = fromLocal(pf.fw_sym);
    p->hasSd = pf.has_sd;
    p->hasFlash = pf.has_flash;
    p->fwAddr = pf.fw_addr;
    return true;
}

QString image(const Profile &p, QSettings &s, const QString &kind)
{
    QString mine = own(p, kind);
    if (mine.isEmpty())
        return QString();                           // the machine has none
    QString chosen = s.value(key(kind)).toString();
    return chosen.isEmpty() ? mine : chosen;
}

QString symbols(const Profile &p, QSettings &s, const QString &kind)
{
    QString img = image(p, s, kind);
    if (img.isEmpty())
        return QString();
    if (img == own(p, kind))
        return kind == QLatin1String("rom") ? p.romSym : p.fwSym;
    QFileInfo f(img);
    QString sym = f.dir().filePath(f.completeBaseName() + QStringLiteral(".sym"));
    return QFileInfo::exists(sym) ? sym : QString();
}

QString missing(const Profile &p, QSettings &s)
{
    QStringList out;
    for (const char *k : { "rom", "font", "firmware" }) {
        QString img = image(p, s, QLatin1String(k));
        if (!img.isEmpty() && !QFileInfo(img).isFile())
            out << QDir::toNativeSeparators(img);
    }
    return out.join(QLatin1Char('\n'));
}

bool writeFirmware(const Profile &p, const QString &firmware, const QString &flash, QString *err)
{
    profile_t pf;
    memset(&pf, 0, sizeof pf);
    QByteArray fw = local(firmware), fl = local(flash), nm = p.name.toLocal8Bit();
    snprintf(pf.fw, sizeof pf.fw, "%s", fw.constData());
    snprintf(pf.name, sizeof pf.name, "%s", nm.constData());
    pf.fw_addr = p.fwAddr;
    char e[PROFILE_PATH + 200];
    if (profile_flash(&pf, fl.constData(), e, sizeof e)) {
        *err = QString::fromLocal8Bit(e);
        return false;
    }
    return true;
}

}  // namespace profiles

ImagesDialog::ImagesDialog(const Profile &p, QSettings *s, const QString &note, QWidget *parent)
    : QDialog(parent), p_(p), s_(s)
{
    setWindowTitle(tr("Images - %1").arg(p.name));
    auto *g = new QGridLayout(this);
    int r = 0;
    QLabel *head = new QLabel(note.isEmpty()
        ? tr("The compiled images of the profile %1. Empty: the profile's own "
             "(build them with python tools/images.py %1).").arg(p.name)
        : note, this);
    head->setWordWrap(true);
    g->addWidget(head, r++, 0, 1, 4);
    const struct { const char *kind; const char *label; const char *filter; } KINDS[] = {
        { "rom", QT_TR_NOOP("ROM"), QT_TR_NOOP("ROM images (*.bin);;All files (*)") },
        { "font", QT_TR_NOOP("Font"), QT_TR_NOOP("Fonts (*.bin);;All files (*)") },
        { "firmware", QT_TR_NOOP("Firmware"), QT_TR_NOOP("Firmware images (*.img);;All files (*)") },
    };
    for (const auto &k : KINDS) {
        QString kind = QLatin1String(k.kind), mine = own(p, kind);
        if (mine.isEmpty())
            continue;                               // the machine has none
        auto *e = new QLineEdit(QDir::toNativeSeparators(s->value(key(kind)).toString()), this);
        e->setPlaceholderText(QDir::toNativeSeparators(mine));
        e->setMinimumWidth(420);
        auto *browse = new QPushButton(tr("Choose..."), this);
        auto *reset = new QPushButton(tr("Profile's"), this);
        reset->setToolTip(tr("The profile's own image"));
        QString filter = tr(k.filter);
        connect(browse, &QPushButton::clicked, this, [this, e, mine, filter] {
            QString start = e->text().isEmpty() ? mine : e->text();
            QString f = QFileDialog::getOpenFileName(this, tr("Image"), QFileInfo(start).absolutePath(),
                                                     filter);
            if (!f.isEmpty())
                e->setText(QDir::toNativeSeparators(f));
        });
        connect(reset, &QPushButton::clicked, e, &QLineEdit::clear);
        g->addWidget(new QLabel(tr(k.label), this), r, 0);
        g->addWidget(e, r, 1);
        g->addWidget(browse, r, 2);
        g->addWidget(reset, r, 3);
        rows_.append({ kind, e });
        r++;
    }
    auto *bb = new QDialogButtonBox(QDialogButtonBox::Ok | QDialogButtonBox::Cancel, this);
    connect(bb, &QDialogButtonBox::accepted, this, &ImagesDialog::accept);
    connect(bb, &QDialogButtonBox::rejected, this, &QDialog::reject);
    g->addWidget(bb, r, 0, 1, 4);
}

void ImagesDialog::accept()
{
    for (const Row &row : rows_) {
        QString f = row.edit->text().trimmed();
        if (!f.isEmpty() && !QFileInfo(f).isFile()) {
            QMessageBox::warning(this, windowTitle(), tr("%1: no such file").arg(f));
            row.edit->setFocus();
            return;
        }
    }
    for (const Row &row : rows_) {
        QString f = row.edit->text().trimmed();
        if (f.isEmpty())
            s_->remove(key(row.kind));
        else
            s_->setValue(key(row.kind), QDir::fromNativeSeparators(QFileInfo(f).absoluteFilePath()));
    }
    s_->sync();
    QDialog::accept();
}
