#include <QDateTime>
#include <QDir>
#include <QFont>
#include <QGuiApplication>
#ifdef Q_OS_WIN
#include <QApplication>  // the tray icon and the file dialog are Qt Widgets
#endif
#include <QImageReader>
#include <QJsonDocument>
#include <QJSEngine>
#include <QKeyEvent>
#include <QKeySequence>
#include <QMouseEvent>
#include <QLocalServer>
#include <QMimeDatabase>
#include <QLocalSocket>
#include <QQmlApplicationEngine>
#include <QQuickItem>
#include <QQuickItemGrabResult>
#include <QQuickWindow>
#include <QStyleHints>
#include <QTimer>

#include <chrono>
#include <cstdlib>
#include <thread>

#include "app.h"
#include "hub.h"
#include "platform.h"
#include "theme.h"
#include "updater.h"

// ---------- App ----------

App *App::instance() {
    static App *a = new App;
    return a;
}

App::App() {
    m_islandState.setSingleShot(true);
    m_islandState.setInterval(200);
    connect(&m_islandState, &QTimer::timeout, this, [this] { toIslands(Hub::instance()->islandState(6)); });
    connect(Hub::instance(), &Hub::inboxChanged, &m_islandState, qOverload<>(&QTimer::start));
    connect(Hub::instance(), &Hub::incoming, this, [this](const QVariantMap &m) {
        QJsonObject o = QJsonObject::fromVariantMap(m);
        o.insert("type", "message");
        toIslands(o);
    });
    connect(Hub::instance(), &Hub::sendResult, this, [this](const QString &tid, bool ok, const QString &error) {
        toIslands({{"type", "sent"}, {"tid", tid}, {"ok", ok}, {"error", error}});
    });
    connect(Theme::instance(), &Theme::changed, this, [this] { syncGlass(); });
    // An update finished downloading while the window is closed: install it now (the app comes back in the background).
    connect(Updater::instance(), &Updater::changed, this, [this] {
        if (Updater::instance()->ready() && !m_engine) QTimer::singleShot(1500, this, &App::restartWhenIdle);
    });
    // An update an earlier run downloaded but never installed is ready from the start, so no change is signalled:
    // install it once the app has settled, if it started without a window (with a window, closing it installs it).
    if (Updater::instance()->ready()) QTimer::singleShot(5000, this, &App::restartWhenIdle);
}

QQuickWindow *App::window() const {
    return m_engine ? qobject_cast<QQuickWindow *>(m_engine->rootObjects().value(0)) : nullptr;
}

// ---------- compositor glass ----------
// With glass on, the compositor draws glass behind the window (hyprglass on Hyprland, acrylic on Windows 11) and the
// QML tints it. With glass off from the start nothing is asked of the compositor, so the window is exactly as before.
void App::syncGlass(bool again) {
    Platform::instance()->setGlass(window(), Theme::instance()->glass(), Theme::instance()->dark(), again);
}

// ---------- MacShell's Dynamic Island ----------
// The island connects to the same local socket and sends "island". From then on it gets JSON lines:
//   {"type":"state", signedIn, online, unread, threads:[{tid,title,initials,time,preview,unread,service,isGroup}]}
//   {"type":"message", tid, sender, title, initials, text, service, is_group, time}   (someone wrote to me)
//   {"type":"sent", tid, ok, error}
// and can send {"cmd":"send","tid","text"}, {"cmd":"open","tid"}, {"cmd":"read","tid"}, {"cmd":"refresh"}.
void App::addIslandClient(QLocalSocket *s) {
    if (m_islands.contains(s)) return;
    m_islands << s;
    Hub::instance()->setIslandClients(int(m_islands.size()));
    connect(s, &QObject::destroyed, this, [this, s] {
        m_islands.removeAll(s);
        Hub::instance()->setIslandClients(int(m_islands.size()));
    });
    s->write(QJsonDocument(Hub::instance()->islandState(6)).toJson(QJsonDocument::Compact) + '\n');
}

void App::toIslands(const QJsonObject &message) {
    if (m_islands.isEmpty()) return;
    const QByteArray line = QJsonDocument(message).toJson(QJsonDocument::Compact) + '\n';
    for (QLocalSocket *s : std::as_const(m_islands))
        if (s->state() == QLocalSocket::ConnectedState) s->write(line);
}

void App::handleLine(QLocalSocket *from, const QString &line) {
    if (line == "quit") quit();
    else if (line == "island") addIslandClient(from);
    else if (line.startsWith("glass ")) Theme::instance()->setGlassMode(line.mid(6).trimmed());
    else if (line.startsWith("show")) showWindow(line.mid(5).trimmed());
    else if (line.startsWith("dev ") && qEnvironmentVariableIsSet("MESSAGE_HUB_DEV")) dev(line.mid(4));
    else if (line.startsWith('{')) {
        const QJsonObject o = QJsonDocument::fromJson(line.toUtf8()).object();
        const QString cmd = o.value("cmd").toString(), tid = o.value("tid").toString();
        if (cmd == "send") Hub::instance()->sendTo(tid, o.value("text").toString());
        else if (cmd == "open") showWindow(tid);
        else if (cmd == "read" && !tid.isEmpty()) Hub::instance()->markReadNow(tid);
        else if (cmd == "refresh") Hub::instance()->refresh();
    }
}

App *App::create(QQmlEngine *, QJSEngine *) {
    QJSEngine::setObjectOwnership(instance(), QJSEngine::CppOwnership);
    return instance();
}

void App::showWindow(const QString &tid) {
    if (!tid.isEmpty() && Hub::instance()->signedIn()) Hub::instance()->openThread(tid);
    if (m_engine) {
        if (auto *w = qobject_cast<QQuickWindow *>(m_engine->rootObjects().value(0))) {
            w->show();
            w->raise();
            w->requestActivate();
            Platform::instance()->raise(w);
        }
        return;
    }
    m_engine = new QQmlApplicationEngine(this);
    m_engine->addImageProvider("att", new AttachmentImages);
    QObject::connect(m_engine, &QQmlApplicationEngine::objectCreationFailed, qApp, [] { QCoreApplication::exit(1); },
                     Qt::QueuedConnection);
    m_engine->loadFromModule("MessageHub", "Main");
    Platform::instance()->forgetWindow();
    Platform::instance()->prepareWindow(window());
    // The compositor knows the window once its first frame is up. The tags go out then, and once more a moment later
    // in case the compositor handled them before it had mapped the window (adding a tag twice changes nothing).
    if (QQuickWindow *w = window())
        connect(w, &QQuickWindow::frameSwapped, this, [this] {
            syncGlass();
            QTimer::singleShot(300, this, [this] { syncGlass(true); });
        }, Qt::ConnectionType(Qt::QueuedConnection | Qt::SingleShotConnection));
}

void App::closeWindow() {
    if (!m_engine) return;
    Hub::instance()->releaseView();
    if (auto *w = qobject_cast<QQuickWindow *>(m_engine->rootObjects().value(0))) w->hide();
    QQmlApplicationEngine *e = m_engine;
    m_engine = nullptr;
    QObject::connect(e, &QObject::destroyed, [] { Platform::instance()->trimMemory(); });  // hand the freed memory back
    e->deleteLater();
    QTimer::singleShot(1500, this, &App::restartWhenIdle);
}

// Once a window has been shown, the GPU driver and the Qt Quick runtime stay loaded (roughly 70 MB) even after the
// window is gone. Starting over in background mode brings the process back to its idle size (about 12 MB of its own);
// the inbox comes back from the disk cache and reopening still takes ~0.1 s. Waits for sends that are still going out.
// A downloaded update is installed at this point instead: the updater starts the new version in the background.
void App::restartWhenIdle() {
    if (m_engine || qEnvironmentVariableIsSet("MESSAGE_HUB_NO_RESTART")) return;
    if (!Hub::instance()->idle()) {
        QTimer::singleShot(1000, this, &App::restartWhenIdle);
        return;
    }
    if (Updater::instance()->ready() && Updater::instance()->applyAndExit({"--background"})) return;
    if (!Platform::instance()->restartInBackground()) Platform::instance()->trimMemory();
}

// exit(), not quit(): quit() first asks the window to close, and closing only hides it.
// Quitting is forced: if shutting down hangs (a stuck network call, a worker thread that won't finish), the process ends
// anyway after two seconds. Settings are saved as they change, so nothing is lost.
void App::quit() {
    std::thread([] {
        std::this_thread::sleep_for(std::chrono::seconds(2));
        std::_Exit(0);
    }).detach();
    QCoreApplication::exit(0);
}

// Development aid, only with MESSAGE_HUB_DEV set: `message-hub --dev "grab /tmp/x.png"` drives the running instance.
void App::dev(const QString &cmd) {
    const QString verb = cmd.section(' ', 0, 0), arg = cmd.section(' ', 1);
    auto *w = m_engine ? qobject_cast<QQuickWindow *>(m_engine->rootObjects().value(0)) : nullptr;
    if (verb == "grab" && w) {
        if (auto res = w->contentItem()->grabToImage())
            QObject::connect(res.data(), &QQuickItemGrabResult::ready, res.data(), [res, arg] { res->saveToFile(arg); });
    }
    else if (verb == "send") Hub::instance()->send(arg, 0, 0);
    else if (verb == "filter") Hub::instance()->setFilter(arg);
    else if (verb == "approvals") Hub::instance()->setApprovalsOpen(arg != "off");
    else if (verb == "approve") Hub::instance()->approveSend(arg.toInt());
    else if (verb == "reject") Hub::instance()->rejectSend(arg.toInt());
    else if (verb == "inbox") Hub::instance()->setInboxFilter(arg);  // all | unread | apple | whatsapp
    else if (verb == "older") Hub::instance()->loadOlder();
    else if (verb == "open") Hub::instance()->openThread(arg);
    else if (verb == "reveal") Hub::instance()->revealMessage(arg.toLongLong());
    else if (verb == "archive") Hub::instance()->archiveThread(arg, true);
    else if (verb == "unarchive") Hub::instance()->archiveThread(arg, false);
    else if (verb == "archived") Hub::instance()->setShowArchived(arg != "off");
    else if (verb == "pin") Hub::instance()->pinThread(arg, true);
    else if (verb == "unpin") Hub::instance()->pinThread(arg, false);
    else if (verb == "react") Hub::instance()->react(arg.section(' ', 0, 0).toLongLong(), arg.section(' ', 1));
    else if (verb == "draft") Hub::instance()->setDraft(arg.section(' ', 0, 0), arg.section(' ', 1));
    else if (verb == "record") {  // record start | send | cancel: a voice message in the open chat
        const QVariantList convs = Hub::instance()->current().value("conversations").toList();
        if (arg == "start") Hub::instance()->startRecording(convs.isEmpty() ? 0 : convs.first().toMap().value("id").toInt());
        else Hub::instance()->stopRecording(arg == "send");
    }
    else if (verb == "paste") emit Hub::instance()->filesChosen(Hub::instance()->pasteFiles(), 0);  // as Ctrl+V with files does
    // msgmenu <row>: right-click the message in that row of the open chat (0 is the newest).
    else if (verb == "msgmenu" && w) {
        if (auto *l = w->findChild<QObject *>("messageList")) {
            QQuickItem *item = nullptr;
            QMetaObject::invokeMethod(l, "itemAtIndex", Q_RETURN_ARG(QQuickItem *, item), Q_ARG(int, arg.toInt()));
            if (item) QMetaObject::invokeMethod(item, "openMenu", Q_ARG(QVariant, QVariant::fromValue(item)), Q_ARG(QVariant, item->width() / 2), Q_ARG(QVariant, 10.0));
        }
    }
    else if (verb == "close") closeWindow();
    else if (verb == "login") Hub::instance()->login(arg.section(' ', 0, 0), arg.section(' ', 1));
    else if (verb == "logout") Hub::instance()->logout();
    // viewer open <attachment id> | step <-1|1> | zoomAt <zoom> <x> <y> | toggleZoom <x> <y> | close: drives the image viewer.
    else if (verb == "viewer" && w) {
        if (auto *l = w->findChild<QObject *>("imageViewer")) {
            const QStringList a = arg.split(' ', Qt::SkipEmptyParts);
            const QByteArray method = a.value(0).toLatin1();
            QVariantList v;
            for (int i = 1; i < a.size(); ++i) v << a.at(i).toDouble();
            switch (v.size()) {
            case 0: QMetaObject::invokeMethod(l, method.constData()); break;
            case 1: QMetaObject::invokeMethod(l, method.constData(), Q_ARG(QVariant, v.at(0))); break;
            case 2: QMetaObject::invokeMethod(l, method.constData(), Q_ARG(QVariant, v.at(0)), Q_ARG(QVariant, v.at(1))); break;
            default: QMetaObject::invokeMethod(l, method.constData(), Q_ARG(QVariant, v.at(0)), Q_ARG(QVariant, v.at(1)), Q_ARG(QVariant, v.at(2)));
            }
        }
    }
    else if (verb == "top" && w) {
        if (auto *l = w->findChild<QObject *>("messageList")) QMetaObject::invokeMethod(l, "positionViewAtEnd");
    } else if (verb == "list" && w) {
        if (auto *l = w->findChild<QObject *>("messageList"))
            qWarning("list: contentY=%.0f originY=%.0f contentHeight=%.0f height=%.0f count=%d atYEnd=%d", l->property("contentY").toDouble(),
                     l->property("originY").toDouble(), l->property("contentHeight").toDouble(), l->property("height").toDouble(),
                     l->property("count").toInt(), l->property("atYEnd").toBool());
    }
    else if (verb == "schedule-ui" && w) {  // open the schedule picker for this text, as the clock button does
        if (auto *v = w->findChild<QObject *>("threadView")) QMetaObject::invokeMethod(v, "devSchedule", Q_ARG(QVariant, arg));
    }
    // key <sequence> | mouse <move|click|right|drag> <x> <y> [<x2> <y2>]: real input events, for testing without a display.
    else if (verb == "key" && w) {
        const auto keys = QKeySequence::fromString(arg);
        for (int i = 0; i < keys.count(); ++i)
            for (auto type : {QEvent::KeyPress, QEvent::KeyRelease})
                QCoreApplication::postEvent(w, new QKeyEvent(type, keys[i].key(), keys[i].keyboardModifiers(),
                    keys[i].keyboardModifiers() == Qt::NoModifier && keys[i].key() < 0x80 ? QString(QChar(int(keys[i].key()))).toLower() : QString()));
    }
    else if (verb == "wheel" && w) {  // wheel <x> <y> <angle>: one turn of the mouse wheel (120 is a notch, up)
        const QPointF p(arg.section(' ', 0, 0).toDouble(), arg.section(' ', 1, 1).toDouble());
        QWheelEvent e(p, w->mapToGlobal(p), {}, {0, arg.section(' ', 2, 2).toInt()}, Qt::NoButton, Qt::NoModifier, Qt::NoScrollPhase, false);
        e.setTimestamp(quint64(QDateTime::currentMSecsSinceEpoch()));
        QCoreApplication::sendEvent(w, &e);
    }
    else if (verb == "mouse" && w) {
        const QString what = arg.section(' ', 0, 0);
        const QPointF p(arg.section(' ', 1, 1).toDouble(), arg.section(' ', 2, 2).toDouble());
        const QPointF q = what == "drag" ? QPointF(arg.section(' ', 3, 3).toDouble(), arg.section(' ', 4, 4).toDouble()) : p;
        const auto button = what == "right" ? Qt::RightButton : Qt::LeftButton;
        // Spread over time, with timestamps, as from a real mouse: lists tell a click from a drag by them.
        int at = 0;
        auto post = [&at, w](QEvent::Type t, QPointF pos, Qt::MouseButton b, Qt::MouseButtons held) {
            QTimer::singleShot(at += 15, w, [=] {
                QMouseEvent e(t, pos, w->mapToGlobal(pos), b, held, Qt::NoModifier);
                e.setTimestamp(quint64(QDateTime::currentMSecsSinceEpoch()));
                QCoreApplication::sendEvent(w, &e);
            });
        };
        post(QEvent::MouseMove, p, Qt::NoButton, Qt::NoButton);
        if (what == "move") return;
        post(QEvent::MouseButtonPress, p, button, button);
        if (p != q) for (int i = 1; i <= 8; ++i) post(QEvent::MouseMove, p + (q - p) * i / 8.0, Qt::NoButton, button);
        post(QEvent::MouseButtonRelease, q, button, Qt::NoButton);
    }
    // ui preferences | shortcuts | scheduled | details | emoji | newest: opens that part of the window.
    else if (verb == "ui" && w) QMetaObject::invokeMethod(w, "devOpen", Q_ARG(QVariant, arg));
    else if (verb == "files") {  // files <path>;<path>: sends them in the open chat, as Send does with files waiting
        QList<QUrl> urls;
        for (const QString &p : arg.split(';', Qt::SkipEmptyParts)) urls << QUrl::fromLocalFile(p);
        Hub::instance()->sendFiles(urls, 0);
    }
    else if (verb == "unread") Hub::instance()->markUnread(arg);
    else if (verb == "undo") Hub::instance()->undoArchive();
    else if (verb == "tonew") Hub::instance()->jumpToNew();
    else if (verb == "theme") Theme::instance()->setSchemeMode(arg);  // light | dark | auto
    else if (verb == "settings" && w) {
        if (auto *s = w->findChild<QObject *>("sidebar")) QMetaObject::invokeMethod(s, "openSettings");
    }
    else if (verb == "new" && w) {  // open the New Message view, as the compose button does
        if (auto *s = w->findChild<QObject *>("sidebar")) QMetaObject::invokeMethod(s, "compose");
    }
    else if (verb == "resize" && w) w->resize(arg.section('x', 0, 0).toInt(), arg.section('x', 1).toInt());
#if QT_VERSION >= QT_VERSION_CHECK(6, 8, 0)
    // scheme light|dark|system: override the system's colour mode for this app (MacShell's darkMode still wins).
    else if (verb == "scheme")
        QGuiApplication::styleHints()->setColorScheme(arg == "light" ? Qt::ColorScheme::Light : arg == "dark" ? Qt::ColorScheme::Dark : Qt::ColorScheme::Unknown);
#endif
}

// ---------- attachment images ----------

namespace {
class AttachmentResponse : public QQuickImageResponse {
public:
    QQuickTextureFactory *textureFactory() const override { return QQuickTextureFactory::textureFactoryForImage(image); }
    QString errorString() const override { return error; }
    void done() { emit finished(); }
    QImage image;
    QString error;
};
}  // namespace

AttachmentImages::AttachmentImages() { m_pool.setMaxThreadCount(2); }

QQuickImageResponse *AttachmentImages::requestImageResponse(const QString &id, const QSize &requested) {
    auto *r = new AttachmentResponse;  // the engine keeps it alive until finished() (also when cancelled)
    QThreadPool *pool = &m_pool;
    // Decodes a cached file on a worker thread, at no more than the size the view asked for.
    auto decode = [r, requested, pool](const QString &path) {
        pool->start([r, path, requested] {
            QImageReader reader(path);
            // Cached files have no extension: name the format from the content, so Qt doesn't try every plugin.
            static const QMimeDatabase mimes;
            const QList<QByteArray> formats = QImageReader::imageFormatsForMimeType(mimes.mimeTypeForFile(path, QMimeDatabase::MatchContent).name().toLatin1());
            if (!formats.isEmpty()) reader.setFormat(formats.first());
            reader.setAutoTransform(true);
            QSize size = reader.size();
            // A request for 0x0 is the image viewer's full-size copy: only absurdly large pictures are scaled down.
            const bool unbounded = !(requested.width() > 0 || requested.height() > 0);
            const QSize wanted = unbounded ? QSize(6144, 6144) : requested;
            if (size.isValid() && wanted.isValid() && (wanted.width() > 0 || wanted.height() > 0)) {
                QSize box(wanted.width() > 0 ? wanted.width() : INT_MAX, wanted.height() > 0 ? wanted.height() : INT_MAX);
                if (reader.transformation() & QImageIOHandler::TransformationRotate90) size.transpose();
                if (size.width() > box.width() || size.height() > box.height()) {
                    QSize scaled = size.scaled(box, Qt::KeepAspectRatio);
                    if (reader.transformation() & QImageIOHandler::TransformationRotate90) scaled.transpose();
                    reader.setScaledSize(scaled);
                }
            }
            r->image = reader.read();
            if (r->image.isNull()) r->error = reader.errorString();
            r->done();
        });
    };
    // image://att/avatar/<thread id>?v=<photo version>: a person's or group's profile photo.
    if (id.startsWith(QLatin1String("avatar/"))) {
        const QString tid = id.section('?', 0, 0).mid(7);
        const QString version = id.section("v=", 1).section('&', 0, 0);
        QMetaObject::invokeMethod(Hub::instance(), [r, tid, version, decode] {
            Hub::instance()->fetchAvatar(tid, version, [r, decode](const QString &path, const QString &err) {
                if (!err.isEmpty()) {
                    r->error = err;
                    r->done();
                    return;
                }
                decode(path);
            });
        }, Qt::QueuedConnection);
        return r;
    }
    // image://att/link/<message id>/<image|icon>?v=<version>: the picture or icon of a link card.
    if (id.startsWith(QLatin1String("link/"))) {
        const QString spec = id.section('?', 0, 0).mid(5);
        const qint64 messageId = spec.section('/', 0, 0).toLongLong();
        const QString kind = spec.section('/', 1);
        QMetaObject::invokeMethod(Hub::instance(), [r, messageId, kind, decode] {
            Hub::instance()->fetchLinkImage(messageId, kind, [r, decode](const QString &path, const QString &err) {
                if (!err.isEmpty()) {
                    r->error = err;
                    r->done();
                    return;
                }
                decode(path);
            });
        }, Qt::QueuedConnection);
        return r;
    }
    const qint64 att = id.section('?', 0, 0).toLongLong();
    const bool retry = id.contains("retry=");
    // ?full=1 (the image viewer): the original file at full resolution, not a resized copy.
    const bool full = id.contains("full=1");
    // Ask the hub for the smallest resized copy that covers the size on screen (older hubs ignore it).
    const int want = requested.width() > 0 ? requested.width() : 1280;
    const int width = full ? 0 : want <= 320 ? 320 : want <= 640 ? 640 : 1280;
    QMetaObject::invokeMethod(Hub::instance(), [r, att, width, retry, decode] {
        Hub::instance()->fetchAttachment(att, width, retry, [r, decode](const QString &path, const QString &err) {
            if (!err.isEmpty()) {
                r->error = err;
                r->done();
                return;
            }
            decode(path);
        });
    }, Qt::QueuedConnection);
    return r;
}

// ---------- main ----------

int main(int argc, char *argv[]) {
    Updater::startup();  // first: the installer may start the app just to run its hooks
    Platform::beforeApp();
    QQuickWindow::setDefaultAlphaBuffer(true);  // rounded window corners
#ifdef Q_OS_WIN
    QApplication app(argc, argv);
#else
    QGuiApplication app(argc, argv);
#endif
    QGuiApplication::setApplicationName("message-hub");
    QGuiApplication::setApplicationDisplayName("Messages");
    QGuiApplication::setDesktopFileName("message-hub");
    QGuiApplication::setQuitOnLastWindowClosed(false);
    QImageReader::setAllocationLimit(256);
    // Mouse wheel: lists move 24 px per line the system scrolls, 72 px a notch at the usual 3, and Qt's default
    // deceleration cuts even that to about 40. Twice the lines and a softer stop glide 144 px a notch.
    if (const int lines = QGuiApplication::styleHints()->wheelScrollLines(); lines > 0)
        QGuiApplication::styleHints()->setWheelScrollLines(lines * 2);
    if (!qEnvironmentVariableIsSet("QT_QUICK_FLICKABLE_WHEEL_DECELERATION"))
        qputenv("QT_QUICK_FLICKABLE_WHEEL_DECELERATION", "10000");

    const QStringList args = app.arguments().mid(1);
    QString command = "show";
    if (args.contains("--background")) command = "background";
    if (args.contains("--quit")) command = "quit";
    if (int i = int(args.indexOf("--open")); i >= 0 && i + 1 < args.size()) command = "show " + args.at(i + 1);
    if (int i = int(args.indexOf("--dev")); i >= 0 && i + 1 < args.size()) command = "dev " + args.at(i + 1);
    // --glass on|off|auto: sets (and saves) the window glass option, here or in the running instance.
    QString glass;
    if (int i = int(args.indexOf("--glass")); i >= 0 && i + 1 < args.size()) glass = args.at(i + 1);
    if (!glass.isEmpty() && glass != "on" && glass != "off" && glass != "auto") {
        qWarning("message-hub: --glass takes on, off or auto");
        return 2;
    }

    // One instance: a second launch (Dock, Spotlight, notification) just tells the running one what to do.
    const QString socketPath = qEnvironmentVariable("MESSAGE_HUB_SOCKET", Platform::socketName());
    {
        QLocalSocket probe;
        probe.connectToServer(socketPath);
        if (probe.waitForConnected(300)) {
            if (!glass.isEmpty()) probe.write("glass " + glass.toUtf8() + '\n');
            probe.write(command.toUtf8() + '\n');
            probe.waitForBytesWritten(300);
            return 0;
        }
    }
    if (command == "quit" || command.startsWith("dev ")) return 0;  // nothing running to talk to
    QLocalServer::removeServer(socketPath);
    QLocalServer server;
    server.setSocketOptions(QLocalServer::UserAccessOption);
    if (!server.listen(socketPath)) qWarning("message-hub: cannot listen on %s: %s", qPrintable(socketPath), qPrintable(server.errorString()));
    QObject::connect(&server, &QLocalServer::newConnection, &app, [&server] {
        while (QLocalSocket *s = server.nextPendingConnection()) {
            QObject::connect(s, &QLocalSocket::readyRead, s, [s] {
                while (s->canReadLine()) App::instance()->handleLine(s, QString::fromUtf8(s->readLine()).trimmed());
            });
            QObject::connect(s, &QLocalSocket::disconnected, s, &QObject::deleteLater);
        }
    });

    auto applyFont = [] {
        QFont f(Theme::instance()->font());
        f.setPixelSize(13);
        QGuiApplication::setFont(f);
    };
    applyFont();
    QObject::connect(Theme::instance(), &Theme::changed, &app, applyFont);

    Platform::instance()->init();
    QObject::connect(Platform::instance(), &Platform::showRequested, &app, [] { App::instance()->showWindow(); });
    QObject::connect(Platform::instance(), &Platform::quitRequested, &app, [] { App::instance()->quit(); });
    Hub::instance();
    if (!glass.isEmpty()) Theme::instance()->setGlassMode(glass);
    QObject::connect(Hub::instance(), &Hub::showRequested, &app, [](const QString &tid) { App::instance()->showWindow(tid); });
    Updater::instance();

    if (command.startsWith("show")) App::instance()->showWindow(command.mid(5).trimmed());
    return app.exec();
}
