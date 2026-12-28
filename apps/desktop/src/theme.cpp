#include "theme.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFontDatabase>
#include <QGuiApplication>
#include <QJSEngine>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStyleHints>

#include "platform.h"

namespace {
QString home(const QString &rel) { return QDir::homePath() + rel; }
const QString kDock = "/.config/macdock/settings.json";
const QString kBar = "/.config/macbar/settings.json";

QJsonObject readJson(const QString &path) {
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly)) return {};
    return QJsonDocument::fromJson(f.readAll()).object();
}

// MacShell ships Open Runde inside its config folder and loads it itself; load the same files so the app matches.
// Without MacShell (Windows, or Linux without it) the copy built into the app is used, so it looks the same everywhere.
void loadOpenRunde() {
    static bool done = false;
    if (done) return;
    done = true;
    const QString dir = home("/.config/quickshell/MacShell/assets/fonts/");
    for (const char *f : {"OpenRunde-Regular.otf", "OpenRunde-Semibold.otf"}) {
        const QString shell = dir + f;
        QFontDatabase::addApplicationFont(QFileInfo::exists(shell) ? shell : QStringLiteral(":/fonts/") + f);
    }
}
}  // namespace

Theme *Theme::instance() {
    static Theme *t = new Theme;
    return t;
}

Theme *Theme::create(QQmlEngine *, QJSEngine *) {
    QJSEngine::setObjectOwnership(instance(), QJSEngine::CppOwnership);
    return instance();
}

Theme::Theme() {
    m_debounce.setSingleShot(true);
    m_debounce.setInterval(120);
    connect(&m_debounce, &QTimer::timeout, this, [this] { load(); watch(); });
    // MacShell rewrites its settings by replacing the file, which drops it from the watcher: watch the folders too.
    connect(&m_watcher, &QFileSystemWatcher::fileChanged, &m_debounce, qOverload<>(&QTimer::start));
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, &m_debounce, qOverload<>(&QTimer::start));
    // Without MacShell the app follows the system's dark/light setting, live.
    connect(QGuiApplication::styleHints(), &QStyleHints::colorSchemeChanged, &m_debounce, qOverload<>(&QTimer::start));
    // Without MacShell, Automatic glass follows the system (e.g. Windows' transparency effects), also live.
    connect(Platform::instance(), &Platform::systemGlassChanged, &m_debounce, qOverload<>(&QTimer::start));
    load();
    watch();
}

void Theme::watch() {
    for (const QString &rel : {kDock, kBar}) {
        const QString p = home(rel);
        if (QFileInfo::exists(p) && !m_watcher.files().contains(p)) m_watcher.addPath(p);
        const QString d = QFileInfo(p).absolutePath();
        if (QFileInfo::exists(d) && !m_watcher.directories().contains(d)) m_watcher.addPath(d);
    }
}

void Theme::load() {
    const QJsonObject dock = readJson(home(kDock));
    const QJsonObject bar = readJson(home(kBar));
    const bool haveShell = !dock.isEmpty() || !bar.isEmpty();

    auto pick = [&](const char *key) { return dock.contains(key) ? dock.value(key) : bar.value(key); };

    bool dark = m_dark;
    if (m_schemeMode != "auto") dark = m_schemeMode == "dark";
    else if (haveShell && pick("darkMode").isBool()) dark = pick("darkMode").toBool();
    else if (!haveShell) {
        // No MacShell: follow the desktop's dark/light preference.
        dark = QGuiApplication::styleHints()->colorScheme() != Qt::ColorScheme::Light;
    }

    QColor accent(pick("accent").toString());
    if (!accent.isValid()) accent = QColor("#0A84FF");

    QString family = pick("fontFamily").toString();
    if (family.isEmpty()) family = "Open Runde";
    if (family == "Open Runde") loadOpenRunde();
    const QStringList families = QFontDatabase::families();
    if (!families.contains(family)) family = QGuiApplication::font().family();
    // Open Runde comes as two faces: bold text uses the Semibold face rather than a synthetic bold (as MacShell does).
    QString bold = family == "Open Runde" && families.contains("Open Runde Semibold") ? "Open Runde Semibold" : family;

    const bool use24h = bar.contains("use24h") ? bar.value("use24h").toBool() : m_use24h;

    // MacShell's Liquid Glass style (its own popovers, or drawn by the compositor) and its glass tuning.
    const bool shellGlass = pick("barStyle").toString() == "liquid" || pick("compositorGlass").toBool();
    const bool systemGlass = !haveShell && Platform::systemGlass();
    const float opacity = float(qBound(0.0, pick("glassOpacity").toDouble(0.42), 1.0));
    const float rim = float(qBound(0.0, pick("glassRim").toDouble(0.45), 1.0));

    if (dark == m_dark && accent == m_accent && family == m_font && bold == m_boldFont && use24h == m_use24h &&
        shellGlass == m_shellGlass && systemGlass == m_systemGlass && opacity == m_glassOpacity && rim == m_glassRim &&
        haveShell == m_hasShell)
        return;
    m_hasShell = haveShell;
    m_systemGlass = systemGlass;
    m_dark = dark;
    m_accent = accent;
    m_font = family;
    m_boldFont = bold;
    m_use24h = use24h;
    m_shellGlass = shellGlass;
    m_glassOpacity = opacity;
    m_glassRim = rim;
    emit changed();
}

void Theme::setSchemeMode(const QString &mode) {
    const QString m = mode == "light" || mode == "dark" ? mode : QStringLiteral("auto");
    if (m == m_schemeMode) return;
    m_schemeMode = m;
    emit schemeModeChanged();
    load();
}

void Theme::setTextScale(qreal scale) {
    const qreal s = qBound(0.85, scale, 1.5);
    if (qFuzzyCompare(s, m_textScale)) return;
    m_textScale = s;
    emit textScaleChanged();
}

void Theme::setGlassMode(const QString &mode) {
    const QString m = mode == "on" || mode == "off" ? mode : QStringLiteral("auto");
    if (m == m_glassMode) return;
    m_glassMode = m;
    emit glassModeChanged();
    emit changed();
}
