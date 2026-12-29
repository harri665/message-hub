#include "hub.h"

#include <QClipboard>
#include <QDateTime>
#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QHttpMultiPart>
#include <QImage>
#include <QMimeData>
#include <QJSEngine>
#include <QJsonArray>
#include <QJsonObject>
#include <QLocale>
#include <QMimeDatabase>
#include <QNetworkCookie>
#include <QNetworkReply>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QStandardPaths>
#include <QStyleHints>
#include <QTimeZone>
#include <QUrlQuery>
#include <memory>
#include <utility>

#include "platform.h"
#include "searchassist.h"
#include "theme.h"

namespace {
constexpr int kPage = 60;

// MESSAGE_HUB_PROFILE=<dir> keeps a test instance's session and cache apart from the real one (on every system;
// Windows has no XDG_CONFIG_HOME / XDG_CACHE_HOME to do it with).
QString profileDir(const char *sub) {
    const QString p = qEnvironmentVariable("MESSAGE_HUB_PROFILE");
    return p.isEmpty() ? QString() : QDir(p).filePath(QString::fromLatin1(sub));
}
QString configDir() {
    const QString p = profileDir("config");
    return p.isEmpty() ? QStandardPaths::writableLocation(QStandardPaths::AppConfigLocation) : p;
}
QString cacheDir() {
    const QString p = profileDir("cache");
    return p.isEmpty() ? QStandardPaths::writableLocation(QStandardPaths::CacheLocation) : p;
}

QDateTime parseTime(const QVariant &v) {
    QDateTime d = QDateTime::fromString(v.toString(), Qt::ISODateWithMs);
    return d.isValid() ? d.toLocalTime() : QDateTime();
}
QString isoNow() { return QDateTime::currentDateTimeUtc().toString(Qt::ISODateWithMs); }

QString clockText(const QDateTime &d) {
    return QLocale().toString(d.time(), Theme::instance()->use24h() ? QStringLiteral("HH:mm") : QStringLiteral("h:mm AP"));
}

qint64 daysAgo(const QDateTime &d) { return d.date().daysTo(QDate::currentDate()); }

// Inbox time: clock today, "Yesterday", weekday this week, otherwise a short date.
QString listTime(const QDateTime &d) {
    if (!d.isValid()) return {};
    const qint64 days = daysAgo(d);
    if (days <= 0) return clockText(d);
    if (days == 1) return QStringLiteral("Yesterday");
    if (days < 7) return QLocale().dayName(d.date().dayOfWeek(), QLocale::LongFormat);
    if (d.date().year() == QDate::currentDate().year()) return QLocale().toString(d.date(), QStringLiteral("MMM d"));
    return QLocale().toString(d.date(), QLocale::ShortFormat);
}

// Separator between messages, like Messages.app: "Today 21:04", "Yesterday 09:12", "Tuesday 18:40", "Mon, Nov 3 at 10:15".
QString separatorText(const QDateTime &d) {
    const qint64 days = daysAgo(d);
    QString day;
    if (days <= 0) day = QStringLiteral("Today");
    else if (days == 1) day = QStringLiteral("Yesterday");
    else if (days < 7) day = QLocale().dayName(d.date().dayOfWeek(), QLocale::LongFormat);
    else if (d.date().year() == QDate::currentDate().year()) day = QLocale().toString(d.date(), QStringLiteral("ddd, MMM d 'at'"));
    else day = QLocale().toString(d.date(), QStringLiteral("ddd, MMM d, yyyy 'at'"));
    return day + ' ' + clockText(d);
}

QString initialsOf(const QString &name) {
    QStringList parts;
    for (const QString &p : name.split(' ', Qt::SkipEmptyParts)) {
        QString letters;
        for (QChar c : p) if (c.isLetterOrNumber()) letters += c;
        if (!letters.isEmpty()) parts << letters;
    }
    if (parts.isEmpty() || !parts.first().at(0).isLetter()) return QStringLiteral("#");
    QString s = parts.first().left(1);
    if (parts.size() > 1 && parts.last().at(0).isLetter()) s += parts.last().left(1);
    return s.toUpper();
}

// Escaped text with clickable links and line breaks, for Text.StyledText.
// WhatsApp's *bold*, _italic_ and ~strikethrough~: the marks hug the text and stand apart from the words around them.
QString styledText(const QString &text) {
    static const QRegularExpression marks(QStringLiteral(R"((?<![\p{L}\p{N}])([*_~])(?![\s*_~])([^\n]*?[^\s])\1(?![\p{L}\p{N}]))"),
                                          QRegularExpression::UseUnicodePropertiesOption);
    const auto m = marks.match(text);
    if (!m.hasMatch()) return text.toHtmlEscaped();
    const QString tag = m.captured(1) == "*" ? QStringLiteral("b") : m.captured(1) == "_" ? QStringLiteral("i") : QStringLiteral("s");
    return text.left(m.capturedStart()).toHtmlEscaped() + '<' + tag + '>' + styledText(m.captured(2)) + "</" + tag + '>' +
           styledText(text.mid(m.capturedEnd()));
}

QString richText(const QString &body, bool whatsapp = false) {
    static const QRegularExpression url(QStringLiteral(R"((https?://|www\.)[^\s<>"]+[^\s<>".,;:!?)\]']|[\w.+-]+@[\w-]+(?:\.[\w-]+)+)"));
    auto plain = [whatsapp](const QString &s) { return whatsapp ? styledText(s) : s.toHtmlEscaped(); };
    QString out;
    qsizetype last = 0;
    auto it = url.globalMatch(body);
    while (it.hasNext()) {
        const auto m = it.next();
        out += plain(body.mid(last, m.capturedStart() - last));
        const QString link = m.captured(0);
        if (m.captured(1).isEmpty()) {  // an email address
            out += QStringLiteral("<a href=\"mailto:%1\">%1</a>").arg(link.toHtmlEscaped());
            last = m.capturedEnd();
            continue;
        }
        const QString href = link.startsWith(QStringLiteral("www.")) ? "https://" + link : link;
        // A very long address shows shortened ("example.com/some/long/pa..."); the link itself stays whole.
        QString shown = link;
        shown.remove(QRegularExpression(QStringLiteral("^https?://(www\\.)?")));
        if (shown.endsWith('/')) shown.chop(1);
        if (shown.size() > 48) shown = shown.left(46) + QChar(0x2026);
        out += QStringLiteral("<a href=\"%1\">%2</a>").arg(href.toHtmlEscaped(), shown.toHtmlEscaped());
        last = m.capturedEnd();
    }
    out += plain(body.mid(last));
    out.replace('\n', QStringLiteral("<br>"));
    return out;
}

// 1 to 3 emoji and nothing else: shown large, without a bubble.
bool jumboEmoji(const QString &body) {
    if (body.isEmpty() || body.size() > 32) return false;
    int count = 0;
    for (char32_t c : body.toUcs4()) {
        if (c == 0x200D || c == 0xFE0F || (c >= 0x1F3FB && c <= 0x1F3FF) || (c >= 0xE0020 && c <= 0xE007F)) continue;
        if (c == ' ') continue;
        const bool emoji = (c >= 0x1F000 && c <= 0x1FAFF) || (c >= 0x2600 && c <= 0x27BF) || (c >= 0x2300 && c <= 0x23FF) ||
                           c == 0x2764 || c == 0x00A9 || c == 0x00AE || (c >= 0x2B00 && c <= 0x2BFF);
        if (!emoji) return false;
        ++count;
    }
    return count >= 1 && count <= 3;
}

QList<QVariantMap> toRows(const QJsonDocument &doc) {
    QList<QVariantMap> rows;
    const QJsonArray a = doc.array();
    rows.reserve(a.size());
    for (const auto &v : a) rows << v.toObject().toVariantMap();
    return rows;
}

QString oneLine(QString s, int max = 140) {
    s.replace('\n', ' ');
    s = s.simplified();
    return s.size() > max ? s.left(max) + QChar(0x2026) : s;
}
}  // namespace

Hub *Hub::instance() {
    static Hub *h = new Hub;
    return h;
}

Hub *Hub::create(QQmlEngine *, QJSEngine *) {
    QJSEngine::setObjectOwnership(instance(), QJSEngine::CppOwnership);
    return instance();
}

Hub::Hub()
    : m_threadModel({"tid", "title", "initials", "photo", "time", "preview", "unread", "service", "isGroup", "muted", "pinned",
                     "lastPinned", "typing", "draft", "notSent"},
                    "tid"),
      m_resultModel({"key", "messageId", "tid", "title", "initials", "photo", "time", "who", "snippet", "service"},
                    "key"),
      m_messageModel({"key", "id", "fromMe", "kind", "html", "body", "jumbo", "time", "service", "senderName", "showName",
                      "separator", "tail", "statusText", "failed", "pending", "attachments", "reactions", "replyName",
                      "replyBody", "replyId", "newLabel", "unsent", "edited", "network", "stamp"},
                     "key"),
      m_scheduledModel({"key", "id", "text", "status", "error", "service", "sendMs", "retrying"}, "key") {
    m_nam.setTransferTimeout(60000);
    m_nam.setAutoDeleteReplies(false);

    m_threadsTimer.setSingleShot(true);
    connect(&m_threadsTimer, &QTimer::timeout, this, &Hub::loadThreads);
    m_messagesTimer.setSingleShot(true);
    m_messagesTimer.setInterval(150);
    connect(&m_messagesTimer, &QTimer::timeout, this, &Hub::refreshCurrent);
    m_detailTimer.setSingleShot(true);
    m_detailTimer.setInterval(150);
    connect(&m_detailTimer, &QTimer::timeout, this, &Hub::refreshDetail);
    m_searchTimer.setSingleShot(true);
    m_searchTimer.setInterval(250);
    connect(&m_searchTimer, &QTimer::timeout, this, [this] { search(m_filter); });
    m_aiTimer.setSingleShot(true);
    m_aiTimer.setInterval(600);  // as the web app: a pause in typing, not every key
    connect(&m_aiTimer, &QTimer::timeout, this, &Hub::aiSearch);
    m_reconnect.setSingleShot(true);
    connect(&m_reconnect, &QTimer::timeout, this, &Hub::connectLive);
    m_clock.setInterval(60000);
    connect(&m_clock, &QTimer::timeout, this, [this] {
        for (auto &t : m_allThreads) t = decorateThread(t);
        rebuildThreadModel();
        if (!m_tid.isEmpty()) refreshScheduled();  // also keeps the "tomorrow" in their labels right
    });
    m_clock.start();
    // Typing indicators expire on their own (the other side may never say it stopped).
    m_typingSweep.setInterval(2000);
    connect(&m_typingSweep, &QTimer::timeout, this, [this] {
        const qint64 now = QDateTime::currentMSecsSinceEpoch();
        bool changed = false;
        for (auto it = m_typing.begin(); it != m_typing.end();) {
            const auto before = it->size();
            it->removeIf([now](const Typist &t) { return t.until < now; });
            changed |= it->size() != before;
            it = it->isEmpty() ? m_typing.erase(it) : std::next(it);
        }
        if (m_typing.isEmpty()) m_typingSweep.stop();
        if (changed) { redecorateThreads(); emit typingChanged(); }
    });
    m_draftsTimer.setSingleShot(true);
    m_draftsTimer.setInterval(500);
    connect(&m_draftsTimer, &QTimer::timeout, this, [this] {
        QDir().mkpath(QFileInfo(cacheFile("drafts.json")).absolutePath());
        QSaveFile f(cacheFile("drafts.json"));
        if (!f.open(QIODevice::WriteOnly)) return;
        QJsonObject o;
        for (auto it = m_drafts.cbegin(); it != m_drafts.cend(); ++it) o.insert(it.key(), it.value());
        f.write(QJsonDocument(o).toJson(QJsonDocument::Compact));
        f.commit();
    });
    connect(Theme::instance(), &Theme::changed, this, [this] {
        for (auto &t : m_allThreads) t = decorateThread(t);
        rebuildThreadModel();
        applyMessages();
    });

    connect(&m_ws, &QWebSocket::connected, this, [this] {
        m_backoff = 1000;
        m_online = true;
        emit onlineChanged();
        // Catch up on anything missed while disconnected.
        scheduleThreads(0);
        refreshAllScheduled();
        if (!m_tid.isEmpty()) m_messagesTimer.start();
    });
    connect(&m_ws, &QWebSocket::disconnected, this, [this] {
        if (m_online) {
            m_online = false;
            emit onlineChanged();
        }
        if (m_ws.closeCode() == 4401) {
            signedOut();
            return;
        }
        if (signedIn()) {
            m_reconnect.start(m_backoff);
            m_backoff = qMin(m_backoff * 2, 30000);
        }
    });
    connect(&m_ws, &QWebSocket::textMessageReceived, this, &Hub::onLive);

    connect(Platform::instance(), &Platform::activated, this, &Hub::showRequested);  // a notification was clicked
    connect(Platform::instance(), &Platform::readRequested, this, &Hub::markRead);
    connect(Platform::instance(), &Platform::replied, this, &Hub::replyFromNotification);

    connect(this, &Hub::onlineChanged, this, &Hub::inboxChanged);
    connect(this, &Hub::signedInChanged, this, &Hub::inboxChanged);

    initApprovals();
    readConfig();
    // The glass setting is saved with the rest of the config (after reading it, so reading doesn't write it back).
    connect(Theme::instance(), &Theme::glassModeChanged, this, &Hub::writeConfig);
    connect(Theme::instance(), &Theme::schemeModeChanged, this, &Hub::writeConfig);
    connect(Theme::instance(), &Theme::textScaleChanged, this, &Hub::writeConfig);

    // Show the last inbox at once; the hub's answer replaces it when it arrives.
    if (signedIn()) { loadDrafts(); loadOutbox(); }
    QFile f(cacheFile("threads.json"));
    if (signedIn() && f.open(QIODevice::ReadOnly)) applyThreads(toRows(QJsonDocument::fromJson(f.readAll())), false);
    if (signedIn()) {
        loadThreads();
        connectLive();
    }
}

// ---------- config ----------

void Hub::readConfig() {
    QFile f(configDir() + "/config.json");
    if (!f.open(QIODevice::ReadOnly)) return;
    const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
    m_server = o.value("server").toString();
    m_token = o.value("session").toString();
    Theme::instance()->setGlassMode(o.value("glass").toString("auto"));
    Theme::instance()->setSchemeMode(o.value("scheme").toString("auto"));
    Theme::instance()->setTextScale(o.value("textScale").toDouble(1));
    m_enterSends = o.value("enterSends").toBool(true);
    const QJsonObject win = o.value("window").toObject();
    m_windowSize = QSize(qMax(660, win.value("width").toInt(1000)), qMax(440, win.value("height").toInt(700)));
    m_windowMaximized = win.value("maximized").toBool();
}

void Hub::writeConfig() {
    QDir().mkpath(configDir());
    QSaveFile f(configDir() + "/config.json");
    if (!f.open(QIODevice::WriteOnly)) return;
    f.setPermissions(QFileDevice::ReadOwner | QFileDevice::WriteOwner);  // holds the session token
    QJsonObject o{{"server", m_server}};
    if (!m_token.isEmpty()) o.insert("session", m_token);
    if (Theme::instance()->glassMode() != "auto") o.insert("glass", Theme::instance()->glassMode());
    if (Theme::instance()->schemeMode() != "auto") o.insert("scheme", Theme::instance()->schemeMode());
    if (Theme::instance()->textScale() != 1) o.insert("textScale", Theme::instance()->textScale());
    if (!m_enterSends) o.insert("enterSends", false);
    if (m_windowMaximized || m_windowSize != QSize(1000, 700))
        o.insert("window", QJsonObject{{"width", m_windowSize.width()}, {"height", m_windowSize.height()}, {"maximized", m_windowMaximized}});
    f.write(QJsonDocument(o).toJson());
    f.commit();
}

QString Hub::cacheFile(const QString &name) const {
    // One cache per server, so switching servers never mixes inboxes.
    const QString dir = cacheDir() + '/' + QString::number(qHash(m_server), 16);
    return dir + '/' + name;
}

// ---------- network ----------

QNetworkRequest Hub::request(const QString &path) const {
    QNetworkRequest r(QUrl(m_server + path));
    if (!m_token.isEmpty()) r.setRawHeader("Cookie", "mh_session=" + m_token.toUtf8());
    r.setHeader(QNetworkRequest::UserAgentHeader, "MessageHubDesktop/1.0");
    r.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::NoLessSafeRedirectPolicy);
    return r;
}

QNetworkReply *Hub::call(const QByteArray &verb, const QString &path, const QByteArray &body) {
    QNetworkRequest r = request(path);
    if (verb == "GET") return m_nam.get(r);
    r.setHeader(QNetworkRequest::ContentTypeHeader, "application/json");
    return m_nam.sendCustomRequest(r, verb, body.isEmpty() ? QByteArray("{}") : body);
}

void Hub::handle(QNetworkReply *reply, JsonCb ok, FailCb fail) {
    connect(reply, &QNetworkReply::finished, this, [this, reply, ok = std::move(ok), fail = std::move(fail)] {
        reply->deleteLater();
        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        const QByteArray data = reply->readAll();
        const QJsonDocument doc = QJsonDocument::fromJson(data);
        if (status >= 200 && status < 300) {
            if (ok) ok(doc);
            return;
        }
        if (status == 401 && signedIn()) signedOut();
        QString err = doc.object().value("error").toString();
        if (err.isEmpty()) {
            if (status) err = QStringLiteral("The hub answered %1").arg(status);
            else if (reply->error() == QNetworkReply::OperationCanceledError) err = QStringLiteral("The hub did not answer in time");
            else err = reply->errorString();
        }
        if (fail) fail(status, err);
    });
}

void Hub::setError(const QString &e) {
    if (e == m_error) return;
    m_error = e;
    emit errorChanged();
}

void Hub::setBusy(bool b) {
    if (b == m_busy) return;
    m_busy = b;
    emit busyChanged();
}

void Hub::setToken(const QString &t) {
    const bool was = signedIn();
    m_token = t;
    writeConfig();
    if (was != signedIn()) emit signedInChanged();
}

// ---------- sign in ----------

void Hub::login(const QString &serverIn, const QString &password) {
    QString server = serverIn.trimmed();
    while (server.endsWith('/')) server.chop(1);
    if (!server.isEmpty() && !server.contains(QStringLiteral("://"))) server.prepend(QStringLiteral("https://"));
    const QUrl url(server);
    if (!url.isValid() || url.host().isEmpty()) {
        setError(QStringLiteral("Enter the address of your message hub"));
        return;
    }
    if (server != m_server) {
        m_server = server;
        emit serverChanged();
    }
    setError({});
    setBusy(true);
    m_token.clear();
    QNetworkReply *reply = call("POST", "/api/auth/login", QJsonDocument(QJsonObject{{"password", password}}).toJson());
    connect(reply, &QNetworkReply::finished, this, [this, reply] {
        reply->deleteLater();
        setBusy(false);
        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        if (status != 200) {
            QString err = QJsonDocument::fromJson(reply->readAll()).object().value("error").toString();
            if (err.isEmpty())
                err = status ? QStringLiteral("Sign-in failed (the hub answered %1)").arg(status)
                             : QStringLiteral("Could not reach %1. %2").arg(QUrl(m_server).host(), reply->errorString());
            setError(err);
            return;
        }
        const auto cookies = reply->header(QNetworkRequest::SetCookieHeader).value<QList<QNetworkCookie>>();
        for (const auto &c : cookies) {
            if (c.name() != "mh_session") continue;
            setToken(QString::fromUtf8(c.value()));
            loadDrafts();
            loadThreads();
            connectLive();
            return;
        }
        setError(QStringLiteral("The hub did not start a session"));
    });
}

void Hub::logout() {
    if (signedIn()) handle(call("POST", "/api/auth/logout"), {});
    signedOut();
}

void Hub::signedOut() {
    m_ws.abort();
    m_reconnect.stop();
    closeThread();
    m_allThreads.clear();
    m_archivedThreads.clear();
    m_showArchived = false;
    m_archivedCount = m_archivedUnread = 0;
    emit archivedChanged();
    rebuildThreadModel();
    m_links.clear();
    m_linksAsked.clear();
    m_drafts.clear();
    m_draftsTimer.stop();
    m_stash.clear();
    for (const auto &jobs : std::as_const(m_sendQueue)) m_writes -= int(jobs.size());  // never started
    m_sendQueue.clear();
    m_sendingIn.clear();
    m_allScheduled.clear();
    emit allScheduledChanged();
    m_recentEmoji.clear();
    m_recentLoaded = false;
    m_aiUsage.clear();  // the next hub may have no AI features
    emit aiUsageChanged();
    aiFilterChanged();
    m_typing.clear();
    m_reactionSets.clear();
    if (m_recording) stopRecording(false);
    QDir(cacheFile({})).removeRecursively();  // cached messages belong to the session
    setToken({});
}

// ---------- inbox ----------

void Hub::scheduleThreads(int ms) {
    if (!m_threadsTimer.isActive() || m_threadsTimer.remainingTime() > ms) m_threadsTimer.start(ms);
}

void Hub::refresh() {
    scheduleThreads(0);
    if (!m_tid.isEmpty()) m_messagesTimer.start();
    if (!m_online && signedIn()) connectLive();
}

void Hub::loadThreads() {
    if (!signedIn()) return;
    if (m_threadsReply) {  // one at a time: the hub's inbox query is the slowest thing it does
        scheduleThreads(1000);
        return;
    }
    if (m_reactionSets.isEmpty()) loadReactions();
    m_threadsAskedAt = QDateTime::currentMSecsSinceEpoch();
    m_threadsReply = call("GET", "/api/threads?limit=300");
    handle(m_threadsReply, [this](const QJsonDocument &doc) {
        m_threadsReply = nullptr;
        applyThreads(toRows(doc), true);
    }, [this](int, const QString &) { m_threadsReply = nullptr; });
    loadArchived();
}

// The Archived row's numbers, and (while that list is showing) the archived chats themselves.
void Hub::loadArchived() {
    const int gen = m_generation;
    handle(call("GET", "/api/threads/archived-summary"), [this, gen](const QJsonDocument &doc) {
        if (gen != m_generation) return;
        const auto o = doc.object();
        const int n = o.value("archivedCount").toInt(), u = o.value("archivedUnread").toInt();
        if (n == m_archivedCount && u == m_archivedUnread) return;
        m_archivedCount = n;
        m_archivedUnread = u;
        emit archivedChanged();
        if (m_showArchived && n == 0) setShowArchived(false);
    });
    if (!m_showArchived || m_archivedReply) return;
    m_archivedReply = call("GET", "/api/threads?limit=300&archived=1");
    handle(m_archivedReply, [this, gen](const QJsonDocument &doc) {
        m_archivedReply = nullptr;
        if (gen != m_generation) return;
        m_archivedThreads.clear();
        for (const auto &r : toRows(doc)) m_archivedThreads << decorateThread(r);
        rebuildThreadModel();
    }, [this](int, const QString &) { m_archivedReply = nullptr; });
}

void Hub::setShowArchived(bool show) {
    if (show == m_showArchived) return;
    m_showArchived = show;
    m_archivedThreads.clear();
    emit archivedChanged();
    rebuildThreadModel();
    if (show) loadArchived();
}

void Hub::archiveThread(const QString &tid, bool archive) {
    // Move it between the lists at once; the hub's answer settles the real state.
    m_undo = {tid, archive, false};
    auto &from = m_showArchived ? m_archivedThreads : m_allThreads;
    for (int i = 0; i < from.size(); ++i)
        if (from.at(i).value("tid") == tid) { m_undo.pinned = from.at(i).value("pinned").toBool(); from.removeAt(i); break; }  // (archiving also unpins it, in the hub)
    m_archivedCount += archive ? 1 : -1;
    if (m_archivedCount < 0) m_archivedCount = 0;
    emit archivedChanged();
    rebuildThreadModel();
    const QString path = QStringLiteral("/api/threads/%1/%2").arg(tid, archive ? "archive" : "unarchive");
    emit notice(archive ? QStringLiteral("Archived") : QStringLiteral("Unarchived"), true);
    handle(call("POST", path, "{}"), [this, tid](const QJsonDocument &) { scheduleThreads(0); if (tid == m_tid) refreshDetail(); },
           [this](int, const QString &e) { setError(e); scheduleThreads(0); });
}

QVariantMap Hub::decorateThread(QVariantMap t) const {
    const QString title = t.value("title").toString();
    t["initials"] = initialsOf(title);
    t["photo"] = t.value("avatar").toString();  // version of the profile photo; empty when there is none
    t["time"] = listTime(parseTime(t.value("last_at")));
    t["isGroup"] = t.value("is_group").toBool();
    t["muted"] = t.value("muted").toBool();  // muted on the phone: no notifications
    t["pinned"] = !t.value("pinned_at").toString().isEmpty();
    t["lastPinned"] = false;  // set for the list by rebuildThreadModel
    const QString tid = t.value("tid").toString();
    t["typing"] = m_typing.contains(tid);
    // The open chat's draft is in its message box, so the list doesn't repeat it.
    t["draft"] = tid == m_tid ? QString() : oneLine(m_drafts.value(tid), 80);
    t["notSent"] = QString();
    for (const auto &p : tid == m_tid ? m_pending : m_stash.value(tid))
        if (p.value("state") == "failed") { t["notSent"] = oneLine(p.value("body").toString(), 80); break; }
    t["service"] = t.value("last_service").toString().isEmpty() ? QStringLiteral("imessage") : t.value("last_service").toString();

    QString preview;
    if (t.value("last_unsent").toBool()) preview = QStringLiteral("This message was unsent");
    else {
        preview = oneLine(t.value("last_body").toString().remove(QChar(0xFFFC)));
        if (preview.isEmpty() && t.value("last_has_attachment").toBool()) preview = QStringLiteral("Attachment");
    }
    if (t.value("is_group").toBool() && !preview.isEmpty()) {
        const QString who = t.value("last_from_me").toBool() ? QStringLiteral("You")
                                                             : t.value("last_sender_name").toString().section(' ', 0, 0);
        if (!who.isEmpty()) preview = who + QStringLiteral(": ") + preview;
    }
    t["preview"] = preview;
    return t;
}

void Hub::applyThreads(const QList<QVariantMap> &rows, bool save) {
    m_allThreads.clear();
    m_allThreads.reserve(rows.size());
    for (const auto &r : rows) {
        QVariantMap t = decorateThread(r);
        // The open thread is being read right now.
        if (t.value("tid") == m_tid && m_windowActive) t["unread"] = 0;
        // Read somewhere else (the phone, the web app): its notification has done its job. Only when this list was
        // asked for after the notification went up, or it may not know about the new message yet.
        const QString tid = t.value("tid").toString();
        if (save && t.value("unread").toInt() == 0 && m_notifiedAt.contains(tid) && m_notifiedAt.value(tid) < m_threadsAskedAt) {
            m_notifiedAt.remove(tid);
            Platform::instance()->withdraw(tid);
        }
        m_allThreads << t;
    }
    rebuildThreadModel();
    if (save) {
        QDir().mkpath(QFileInfo(cacheFile("threads.json")).absolutePath());
        QSaveFile f(cacheFile("threads.json"));
        if (f.open(QIODevice::WriteOnly)) {
            QJsonArray a;
            for (const auto &t : std::as_const(m_allThreads)) a << QJsonObject::fromVariantMap(t);
            f.write(QJsonDocument(a).toJson(QJsonDocument::Compact));
            f.commit();
        }
    }
    // Keep the open thread's title in step with renamed contacts.
    if (!m_tid.isEmpty() && m_detail.value("title").toString().isEmpty()) {
        for (const auto &t : std::as_const(m_allThreads))
            if (t.value("tid") == m_tid) { m_detail["title"] = t.value("title"); emit currentChanged(); break; }
    }
}

void Hub::rebuildThreadModel() {
    // The same list changes row by row (a chat moves to the top); a search or another filter is a new list.
    const QString view = m_filter.trimmed() + '\n' + m_inboxFilter + (m_showArchived ? "\na" : "");
    const bool other = view != m_threadView;
    m_threadView = view;
    auto show = [this, other](const QList<QVariantMap> &rows) { other ? m_threadModel.resetRows(rows) : m_threadModel.setRows(rows); };
    emit inboxChanged();
    {  // The search box suggests these names after "from:" and "in:".
        QList<SearchAssist::Person> people;
        people.reserve(m_allThreads.size());
        for (const auto &t : std::as_const(m_allThreads)) people << SearchAssist::Person{t.value("title").toString(), t.value("is_group").toBool()};
        SearchAssist::instance()->setPeople(people);
    }
    int unread = 0;
    for (const auto &t : std::as_const(m_allThreads))
        if (!t.value("muted").toBool()) unread += t.value("unread").toInt();  // muted chats don't add to the count
    if (unread != m_unreadTotal) {
        m_unreadTotal = unread;
        emit unreadTotalChanged();
    }
    QList<QVariantMap> source = applyInboxFilter(m_showArchived ? m_archivedThreads : m_allThreads);
    // A line under the last pinned chat parts the pins from the rest.
    for (int i = 0; i < source.size(); ++i)
        if (source.at(i).value("pinned").toBool() && (i + 1 == source.size() || !source.at(i + 1).value("pinned").toBool()))
            source[i]["lastPinned"] = i + 1 < source.size();
    if (m_filter.trimmed().isEmpty()) {
        show(source);
        return;
    }
    // "from: mom pizza" narrows the people list by "pizza" only, and by nothing but the words when there are none.
    bool hadFilters = false;
    const QString f = SearchAssist::freeText(m_filter, &hadFilters);
    QList<QVariantMap> rows;
    if (!hadFilters || !f.isEmpty())
        for (const auto &t : std::as_const(source))
            if (t.value("title").toString().contains(f, Qt::CaseInsensitive)) rows << t;
    show(rows);
}

QString Hub::shortTime(const QVariant &iso) { return listTime(parseTime(iso)); }

void Hub::setFilter(const QString &f) {
    if (f == m_filter) return;
    m_filter = f;
    emit filterChanged();
    aiFilterChanged();
    rebuildThreadModel();
    if (f.trimmed().size() >= 2) {
        setSearchState(true, false);
        m_searchTimer.start();
    } else {
        m_searchTimer.stop();
        m_resultModel.setRows({});
        setSearchState(false, false);
    }
}

void Hub::setSearchState(bool busy, bool more) {
    if (busy == m_searchBusy && more == m_moreResults) return;
    m_searchBusy = busy;
    m_moreResults = more;
    emit searchChanged();
}

void Hub::loadMoreResults() {
    if (!m_searchBusy && m_moreResults) search(m_filter, m_resultModel.rowCount());
}

void Hub::search(const QString &q, int offset) {
    constexpr int kResults = 50;
    const QString query = q.trimmed();
    if (query.size() < 2) return;
    setSearchState(true, m_moreResults);
    QUrlQuery qs;
    qs.addQueryItem("q", query);
    qs.addQueryItem("limit", QString::number(kResults));
    qs.addQueryItem("offset", QString::number(offset));
    handle(call("GET", "/api/search?" + qs.toString(QUrl::FullyEncoded)), [this, query, offset](const QJsonDocument &doc) {
        if (m_filter.trimmed() != query) return;  // a newer search is on its way
        QHash<QString, QString> photos;
        for (const auto *list : {&m_allThreads, &m_archivedThreads})
            for (const auto &t : *list) photos.insert(t.value("tid").toString(), t.value("avatar").toString());
        QList<QVariantMap> rows = offset ? m_resultModel.rows() : QList<QVariantMap>{};
        QSet<QString> have;
        for (const auto &r : std::as_const(rows)) have.insert(r.value("key").toString());
        const QList<QVariantMap> found = toRows(doc);
        for (const auto &m : found) {
            const QString key = "r" + m.value("id").toString();
            if (have.contains(key)) continue;  // a new message moved the pages along
            const QString tid = m.value("tid").toString();
            const QString who = m.value("from_me").toBool() ? QStringLiteral("You") : m.value("sender_name").toString();
            const QString title = m.value("thread_title").toString().isEmpty() ? who : m.value("thread_title").toString();
            // The hub marks the words it found with U+27E6 and U+27E7. Start close to the first, so it is in view.
            QString text = m.value("snippet").toString().isEmpty() ? m.value("body").toString() : m.value("snippet").toString();
            text = oneLine(text.remove(QChar(0xFFFC)), 400);
            const int hit = int(text.indexOf(QChar(0x27E6)));
            if (hit > 40) {
                const int cut = int(text.indexOf(' ', hit - 28));
                text = QChar(0x2026) + text.mid(cut >= 0 && cut < hit ? cut + 1 : hit);
            }
            if (text.isEmpty()) text = m.value("attachments").toList().isEmpty() ? QStringLiteral("Message") : QStringLiteral("Attachment");
            rows << QVariantMap{{"key", key}, {"messageId", m.value("id")}, {"tid", tid}, {"title", title},
                                {"initials", initialsOf(title)}, {"photo", photos.value(tid)},
                                {"time", listTime(parseTime(m.value("sent_at")))},
                                {"who", who == title ? QString() : who.section(' ', 0, 0)}, {"snippet", text},
                                {"service", m.value("service")}};
        }
        m_resultModel.setRows(rows);
        setSearchState(false, found.size() >= kResults);
    }, [this, query](int, const QString &e) {
        if (m_filter.trimmed() != query) return;
        setSearchState(false, false);
        setError(e);
    });
}

// ---------- the open thread ----------

void Hub::openThread(const QString &tid) {
    if (tid.isEmpty()) return;
    if (tid == m_tid) {
        markRead(tid);
        return;
    }
    ++m_generation;
    stashPending();
    m_tid = tid;
    m_msgs.clear();
    m_pending = m_stash.take(tid);
    m_revealId = 0;
    m_latest.clear();
    m_loadingAround = m_loadingNewer = false;
    setDetached(false);
    int unread = 0;
    for (const auto &t : std::as_const(m_showArchived ? m_archivedThreads : m_allThreads))
        if (t.value("tid") == tid) unread = t.value("unread").toInt();
    resetNew(unread);
    m_hasOlder = false;
    m_loadingOlder = false;
    m_detail.clear();

    for (const auto &t : std::as_const(m_allThreads))
        if (t.value("tid") == tid) {
            m_detail = {{"tid", tid}, {"title", t.value("title")}, {"isGroup", t.value("is_group")}, {"conversations", QVariantList{}}};
            break;
        }
    QFile f(cacheFile("t/" + tid + ".json"));
    if (f.open(QIODevice::ReadOnly)) {
        const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
        if (o.contains("detail")) m_detail = o.value("detail").toObject().toVariantMap();
        for (const auto &v : o.value("messages").toArray()) m_msgs << v.toObject().toVariantMap();
        m_hasOlder = m_msgs.size() >= kPage;
    }
    applyMessages();
    emit currentChanged();
    emit olderChanged();

    const int gen = m_generation;
    handle(call("GET", "/api/threads/" + tid), [this, gen](const QJsonDocument &doc) {
        if (gen != m_generation) return;
        m_detail = doc.object().toVariantMap();
        emit currentChanged();
        saveThreadCache(m_tid);
    });
    refreshCurrent();
    refreshScheduled();
    markRead(tid);
    redecorateThreads();  // the list shows drafts of every chat but the open one
    emit typingChanged();
}

void Hub::closeThread() {
    ++m_generation;
    stashPending();
    m_tid.clear();
    m_detail.clear();
    m_msgs.clear();
    m_latest.clear();
    m_revealId = 0;
    m_loadingAround = m_loadingNewer = false;
    setDetached(false);
    resetNew(0);
    m_hasOlder = false;
    m_loadingOlder = false;
    m_messageModel.setRows({});
    m_scheduledModel.setRows({});
    emit currentChanged();
    emit olderChanged();
    emit typingChanged();
}

void Hub::releaseView() {
    closeThread();
    m_filter.clear();
    m_resultModel.setRows({});
    rebuildThreadModel();
    m_windowActive = false;
}

void Hub::saveThreadCache(const QString &tid) {
    if (tid.isEmpty() || tid != m_tid) return;
    QDir().mkpath(QFileInfo(cacheFile("t/x")).absolutePath());
    QSaveFile f(cacheFile("t/" + tid + ".json"));
    if (!f.open(QIODevice::WriteOnly)) return;
    QJsonArray msgs;
    const auto &newest = m_detached ? m_latest : m_msgs;
    for (int i = 0; i < newest.size() && i < kPage; ++i) msgs << QJsonObject::fromVariantMap(newest.at(i));
    f.write(QJsonDocument(QJsonObject{{"detail", QJsonObject::fromVariantMap(m_detail)}, {"messages", msgs}})
                .toJson(QJsonDocument::Compact));
    f.commit();
}

void Hub::refreshCurrent() {
    if (m_tid.isEmpty() || !signedIn()) return;
    const int gen = m_generation;
    const QString tid = m_tid;
    handle(call("GET", QStringLiteral("/api/threads/%1/messages?limit=%2").arg(tid).arg(kPage)), [this, gen, tid](const QJsonDocument &doc) {
        if (gen != m_generation) return;
        QList<QVariantMap> page = toRows(doc);
        std::reverse(page.begin(), page.end());  // newest first
        if (m_detached) {
            // Far from the newest messages: keep them for the way back, unless the two have met.
            const QVariant edge = m_msgs.isEmpty() ? QVariant() : m_msgs.first().value("id");
            if (std::none_of(page.cbegin(), page.cend(), [&edge](const QVariantMap &m) { return m.value("id") == edge; })) {
                m_latest = page;
                m_newFresh = true;
                saveThreadCache(tid);
                refreshWindow();
                return;
            }
            setDetached(false);
        }
        const bool first = m_msgs.isEmpty() || m_msgs.size() < kPage;
        // Keep older messages that were loaded by scrolling up.
        QSet<qint64> ids;
        for (const auto &m : std::as_const(page)) ids.insert(m.value("id").toLongLong());
        const QDateTime oldest = page.isEmpty() ? QDateTime() : parseTime(page.last().value("sent_at"));
        for (const auto &m : std::as_const(m_msgs))
            if (!ids.contains(m.value("id").toLongLong()) && oldest.isValid() && parseTime(m.value("sent_at")) < oldest) page << m;
        m_msgs = page;
        if (first) {
            m_hasOlder = m_msgs.size() >= kPage;
            emit olderChanged();
        }
        // Drop sent placeholders once the real message is back: a message from me, newer than anything that was
        // shown when it was sent, with the same text (or any attachment, for a file). IDs, not clocks, so a Mac whose
        // clock is off doesn't leave duplicates.
        const qint64 now = QDateTime::currentMSecsSinceEpoch();
        QSet<qint64> claimed;
        for (int i = int(m_pending.size()) - 1; i >= 0; --i) {
            const auto &p = m_pending.at(i);
            if (p.value("state") != "sent") continue;
            const qint64 after = p.value("afterId").toLongLong();
            bool landed = now - p.value("created").toLongLong() > 120000;
            for (int j = 0; j < m_msgs.size() && j < 40 && !landed; ++j) {
                const auto &m = m_msgs.at(j);
                const qint64 id = m.value("id").toLongLong();
                if (!m.value("from_me").toBool() || id <= after || claimed.contains(id)) continue;
                landed = p.value("isFile").toBool() ? !m.value("attachments").toList().isEmpty()
                                                    : m.value("body").toString().trimmed() == p.value("body").toString().trimmed();
                if (landed) claimed.insert(id);
            }
            if (landed) m_pending.removeAt(i);
        }
        m_newFresh = true;
        findNew();
        applyMessages();
        saveThreadCache(tid);
    });
}

void Hub::loadOlder() {
    if (m_tid.isEmpty() || !m_hasOlder || m_loadingOlder || m_msgs.isEmpty()) return;
    m_loadingOlder = true;
    emit olderChanged();
    const int gen = m_generation;
    QUrlQuery qs;
    const int limit = m_wantNew ? 200 : kPage;  // bigger steps when looking for the first unread message
    qs.addQueryItem("limit", QString::number(limit));
    qs.addQueryItem("before", m_msgs.last().value("sent_at").toString());
    handle(call("GET", "/api/threads/" + m_tid + "/messages?" + qs.toString(QUrl::FullyEncoded)), [this, gen, limit](const QJsonDocument &doc) {
        if (gen != m_generation) return;
        QList<QVariantMap> older = toRows(doc);
        std::reverse(older.begin(), older.end());
        m_msgs << older;
        m_hasOlder = older.size() >= limit;
        m_loadingOlder = false;
        emit olderChanged();
        findNew();
        applyMessages();
    }, [this, gen](int, const QString &) {
        if (gen != m_generation) return;
        m_loadingOlder = false;
        emit olderChanged();
    });
}

void Hub::applyMessages() {
    if (m_tid.isEmpty()) {
        m_messageModel.setRows({});
        return;
    }
    const bool group = m_detail.value("isGroup").toBool();
    QList<QVariantMap> all;
    all.reserve(m_pending.size() + m_msgs.size());
    if (!m_detached)
        for (const auto &p : std::as_const(m_pending)) all << p;
    for (const auto &m : std::as_const(m_msgs)) all << m;

    QList<QVariantMap> rows;
    rows.reserve(all.size());
    QList<QDateTime> times;
    times.reserve(all.size());
    for (const auto &m : std::as_const(all)) times << parseTime(m.value("sent_at"));

    auto sameSender = [&](int a, int b) {
        const auto &x = all.at(a), &y = all.at(b);
        return x.value("kind") != "system" && y.value("kind") != "system" && x.value("from_me") == y.value("from_me") &&
               (x.value("from_me").toBool() || x.value("sender_name") == y.value("sender_name"));
    };
    // all[i + 1] is the older neighbour (the list runs newest first).
    auto separatorBefore = [&](int i) {  // between all[i] and the message before it in time
        if (i + 1 >= all.size()) return !m_hasOlder;
        const QDateTime &a = times.at(i), &b = times.at(i + 1);
        return a.date() != b.date() || b.secsTo(a) > 3600;
    };

    bool statusShown = m_detached;  // the status goes under the newest message, which isn't here then
    for (int i = 0; i < all.size(); ++i) {
        const QVariantMap &m = all.at(i);
        const bool pending = m.contains("localKey");
        const bool fromMe = m.value("from_me").toBool();
        const bool sep = separatorBefore(i);
        const bool joinsOlder = !sep && i + 1 < all.size() && sameSender(i, i + 1);
        const bool joinsNewer = i > 0 && !separatorBefore(i - 1) && sameSender(i, i - 1);
        // iMessage puts U+FFFC where an attachment sits in the text.
        QString body = m.value("body").toString();
        body.remove(QChar(0xFFFC));
        body = body.trimmed();

        QString statusText;
        bool failed = false;
        if (fromMe && !statusShown) {
            const QString st = pending ? m.value("state").toString() : m.value("status").toString();
            if (st == "failed") { statusText = QStringLiteral("Not Delivered"); failed = true; }
            else if (st == "sending") statusText = QStringLiteral("Sending…");
            else if (!m.value("read_at").toString().isEmpty())
                statusText = QStringLiteral("Read ") + clockText(parseTime(m.value("read_at")));
            else if (!m.value("delivered_at").toString().isEmpty()) statusText = QStringLiteral("Delivered");
            else if (pending || i == 0) statusText = QStringLiteral("Sent");
            statusShown = true;
        } else if (pending && m.value("state") == "failed") {
            statusText = QStringLiteral("Not Delivered");
            failed = true;
        }
        if (!fromMe && i == 0) statusShown = true;  // status only under the last message, as in Messages.app

        QVariantMap row{
            {"key", pending ? m.value("localKey").toString() : "m" + m.value("id").toString()},
            {"id", m.value("id")},
            {"fromMe", fromMe},
            {"kind", m.value("kind").toString().isEmpty() ? QStringLiteral("text") : m.value("kind").toString()},
            {"html", richText(body, m.value("service").toString() == "whatsapp")},
            {"body", body},
            {"jumbo", jumboEmoji(body.trimmed()) && m.value("attachments").toList().isEmpty() && m.value("reply_to_body").isNull()},
            {"time", clockText(times.at(i))},
            {"stamp", times.at(i).isValid() ? separatorText(times.at(i)) : QString()},
            {"service", m.value("service").toString().isEmpty() ? QStringLiteral("imessage") : m.value("service").toString()},
            {"senderName", m.value("sender_name").toString()},
            {"showName", group && !fromMe && !joinsOlder},
            {"separator", sep && times.at(i).isValid() ? separatorText(times.at(i)) : QString()},
            {"tail", !joinsNewer},
            {"statusText", statusText},
            {"failed", failed},
            {"pending", pending},
            {"attachments", m.value("attachments").toList()},
            {"reactions", m.value("reactions").toList()},
            {"replyName", m.value("reply_to_from_me").toBool() ? QStringLiteral("You") : m.value("reply_to_name").toString()},
            {"replyBody", oneLine(m.value("reply_to_body").toString(), 120)},
            {"replyId", m.value("reply_to_id").toLongLong()},
            {"newLabel", m_newId && !pending && m.value("id").toLongLong() == m_newId
                             ? (m_newCount == 1 ? QStringLiteral("1 new message") : QStringLiteral("%1 new messages").arg(m_newCount)) : QString()},
            {"unsent", m.value("unsent").toBool()},
            {"edited", !m.value("edited_at").toString().isEmpty()},
            {"network", m.value("service").toString() == "whatsapp" ? QStringLiteral("whatsapp") : QStringLiteral("apple")},
        };
        rows << row;
    }
    m_messageModel.setRows(rows);
    int newRow = -1;
    for (int i = 0; i < rows.size() && newRow < 0; ++i)
        if (!rows.at(i).value("newLabel").toString().isEmpty()) newRow = i;
    if (newRow != m_newRow) { m_newRow = newRow; emit newChanged(); }
    if (m_wantNew) jumpToNew();
    if (m_revealId) tryReveal();
}

void Hub::refreshDetail() {
    if (m_tid.isEmpty() || !signedIn()) return;
    const int gen = m_generation;
    handle(call("GET", "/api/threads/" + m_tid), [this, gen](const QJsonDocument &doc) {
        if (gen != m_generation) return;
        m_detail = doc.object().toVariantMap();
        emit currentChanged();
        saveThreadCache(m_tid);
    });
}

// ---------- scheduled messages ----------

void Hub::refreshScheduled() {
    if (m_tid.isEmpty() || !signedIn()) return;
    const int gen = m_generation;
    handle(call("GET", "/api/threads/" + m_tid + "/scheduled"), [this, gen](const QJsonDocument &doc) {
        if (gen != m_generation) return;
        QList<QVariantMap> rows;
        for (const auto &v : doc.array()) {
            QVariantMap r = v.toObject().toVariantMap();
            const QString status = r.value("status").toString();
            r["key"] = "s" + r.value("id").toString();
            r["sendMs"] = QDateTime::fromString(r.value("sendAt").toString(), Qt::ISODateWithMs).toMSecsSinceEpoch();
            r["retrying"] = status == "scheduled" && !r.value("error").toString().isEmpty();
            rows << r;
        }
        m_scheduledModel.setRows(rows);
    });
    if (m_hubZone.isEmpty()) {
        handle(call("GET", "/api/status"), [this](const QJsonDocument &doc) {
            const QString z = doc.object().value("timeZone").toString();
            if (z != m_hubZone) { m_hubZone = z; emit hubTimeZoneChanged(); }
        });
    }
}

void Hub::schedule(const QString &textIn, int conversationId, int replyToId, qint64 whenMs) {
    const QString text = textIn.trimmed();
    if (text.isEmpty() || m_tid.isEmpty()) return;
    QJsonObject body{{"text", text}, {"sendAt", QDateTime::fromMSecsSinceEpoch(whenMs, QTimeZone::UTC).toString(Qt::ISODate)}};
    if (conversationId) body.insert("conversationId", conversationId);
    if (replyToId) body.insert("replyTo", replyToId);
    handle(call("POST", "/api/threads/" + m_tid + "/scheduled", QJsonDocument(body).toJson()),
           [this](const QJsonDocument &) { refreshScheduled(); emit scheduleResult(true, {}); },
           [this](int, const QString &e) { emit scheduleResult(false, e); });
}

void Hub::editScheduled(qint64 id, const QString &text, qint64 whenMs) {
    QJsonObject body;
    if (!text.trimmed().isEmpty()) body.insert("text", text.trimmed());
    if (whenMs > 0) body.insert("sendAt", QDateTime::fromMSecsSinceEpoch(whenMs, QTimeZone::UTC).toString(Qt::ISODate));
    handle(call("PATCH", QStringLiteral("/api/scheduled/%1").arg(id), QJsonDocument(body).toJson()),
           [this](const QJsonDocument &) { refreshScheduled(); emit scheduleResult(true, {}); },
           [this](int, const QString &e) { emit scheduleResult(false, e); });
}

void Hub::sendScheduledNow(qint64 id) {
    handle(call("POST", QStringLiteral("/api/scheduled/%1/send-now").arg(id)),
           [this](const QJsonDocument &) { refreshScheduled(); m_messagesTimer.start(); },
           [this](int, const QString &e) { setError(e); refreshScheduled(); });
}

void Hub::cancelScheduled(qint64 id) {
    handle(call("DELETE", QStringLiteral("/api/scheduled/%1").arg(id)),
           [this](const QJsonDocument &) { refreshScheduled(); },
           [this](int, const QString &e) { setError(e); refreshScheduled(); });
}

QString Hub::sendsLabel(qint64 whenMs) const {
    const QDateTime d = QDateTime::fromMSecsSinceEpoch(whenMs).toLocalTime();
    const qint64 days = QDate::currentDate().daysTo(d.date());
    const QString t = clockText(d);
    if (days <= 0) return QStringLiteral("today at ") + t;
    if (days == 1) return QStringLiteral("tomorrow at ") + t;
    if (days < 7) return QLocale().dayName(d.date().dayOfWeek(), QLocale::LongFormat) + QStringLiteral(" at ") + t;
    const QString date = d.date().year() == QDate::currentDate().year() ? QLocale().toString(d.date(), QStringLiteral("MMM d"))
                                                                         : QLocale().toString(d.date(), QStringLiteral("MMM d, yyyy"));
    return date + QStringLiteral(" at ") + t;
}

QVariantList Hub::quickTimes() const {
    const QDateTime now = QDateTime::currentDateTime();
    const QDate today = now.date();
    QVariantList out;
    auto add = [&](const QString &label, const QDate &day, int hour) {
        const QDateTime at(day, QTime(hour, 0));
        out << QVariantMap{{"label", label}, {"time", clockText(at)}, {"ms", at.toMSecsSinceEpoch()}};
    };
    if (now.secsTo(QDateTime(today, QTime(18, 0))) > 15 * 60) add(QStringLiteral("Later today"), today, 18);
    add(QStringLiteral("Tomorrow"), today.addDays(1), 9);
    const int untilMonday = (8 - today.dayOfWeek()) % 7 ? (8 - today.dayOfWeek()) % 7 : 7;  // Monday is 1, Sunday 7
    if (untilMonday > 1) add(QStringLiteral("Monday"), today.addDays(untilMonday), 9);
    return out;
}

QString Hub::localTimeZone() const { return QString::fromUtf8(QTimeZone::systemTimeZoneId()); }

QString Hub::inHubZone(qint64 whenMs) const {
    const QTimeZone z(m_hubZone.toUtf8());
    if (m_hubZone.isEmpty() || !z.isValid()) return {};
    const QDateTime d = QDateTime::fromMSecsSinceEpoch(whenMs, z);
    return QLocale().toString(d.date(), QStringLiteral("ddd, MMM d")) + QStringLiteral(" at ") + clockText(d);
}

// Scroll target: a message that isn't loaded is fetched with the ones around it, however old it is.
void Hub::revealMessage(qint64 id) {
    m_revealId = id;
    tryReveal();
}

void Hub::tryReveal() {
    const auto &rows = m_messageModel.rows();
    const QString key = "m" + QString::number(m_revealId);
    for (int i = 0; i < rows.size(); ++i)
        if (rows.at(i).value("key").toString() == key) {
            const qint64 id = m_revealId;
            m_revealId = 0;
            emit revealRequested(i, id);
            return;
        }
    if (!m_loadingAround) loadAround(m_revealId);
}

void Hub::setDetached(bool on) {
    if (!on) m_anchorId = 0;
    if (on == m_detached) return;
    m_detached = on;
    emit detachedChanged();
}

void Hub::loadAround(qint64 id) {
    if (m_tid.isEmpty() || id <= 0) { m_revealId = 0; return; }
    constexpr int kAround = 80;
    m_loadingAround = true;
    const int gen = m_generation;
    handle(call("GET", QStringLiteral("/api/threads/%1/messages?around=%2&limit=%3").arg(m_tid).arg(id).arg(kAround)), [this, gen, id](const QJsonDocument &doc) {
        if (gen != m_generation) return;
        m_loadingAround = false;
        if (m_revealId != id) {  // found meanwhile, or another one is wanted by now
            if (m_revealId) tryReveal();
            return;
        }
        QList<QVariantMap> page = toRows(doc);
        std::reverse(page.begin(), page.end());  // newest first
        auto indexOf = [](const QList<QVariantMap> &list, qint64 want) {
            for (int i = 0; i < list.size(); ++i)
                if (list.at(i).value("id").toLongLong() == want) return i;
            return -1;
        };
        const int at = indexOf(page, id);
        if (at < 0) {
            m_revealId = 0;
            emit notice(QStringLiteral("That message is no longer in this conversation"), false);
            return;
        }
        const bool older = page.size() - 1 - at >= kAround / 2, newer = at + 1 >= kAround / 2;
        if (!m_detached) m_latest = m_msgs;
        // Where the page reaches the newest messages, the two are one run; otherwise there is a gap between them.
        const qint64 top = page.first().value("id").toLongLong();
        const int joint = indexOf(m_latest, top);
        if (joint >= 0) {
            m_msgs = m_latest.mid(0, joint) + page;
            setDetached(false);
        } else {
            m_msgs = page;
            setDetached(newer);
            m_anchorId = id;
        }
        m_hasOlder = older;
        m_loadingOlder = false;
        emit olderChanged();
        if (!m_detached) findNew();
        applyMessages();
    }, [this, gen](int, const QString &e) {
        if (gen != m_generation) return;
        m_loadingAround = false;
        m_revealId = 0;
        setError(e);
    });
}

void Hub::loadNewer() {
    if (!m_detached || m_loadingNewer || m_loadingAround || m_msgs.isEmpty()) return;
    m_loadingNewer = true;
    const int gen = m_generation;
    const QVariant edge = m_msgs.first().value("id");
    QUrlQuery qs;
    qs.addQueryItem("limit", QString::number(kPage));
    qs.addQueryItem("after", m_msgs.first().value("sent_at").toString());
    handle(call("GET", "/api/threads/" + m_tid + "/messages?" + qs.toString(QUrl::FullyEncoded)), [this, gen, edge](const QJsonDocument &doc) {
        if (gen != m_generation) return;
        m_loadingNewer = false;
        if (!m_detached || m_msgs.isEmpty() || m_msgs.first().value("id") != edge) return;  // moved elsewhere meanwhile
        QList<QVariantMap> page = toRows(doc);
        std::reverse(page.begin(), page.end());
        const bool end = page.size() < kPage;
        m_msgs = page + m_msgs;
        if (end) { setDetached(false); findNew(); }
        applyMessages();
        if (end) refreshCurrent();
    }, [this, gen](int, const QString &) { if (gen == m_generation) m_loadingNewer = false; });
}

void Hub::showLatest() {
    if (!m_detached) return;
    m_revealId = 0;
    m_msgs = m_latest;
    m_latest.clear();
    m_hasOlder = m_msgs.size() >= kPage;
    setDetached(false);
    emit olderChanged();
    findNew();
    applyMessages();
    refreshCurrent();
}

// While detached: new reactions, edits and removals of the messages on screen.
void Hub::refreshWindow() {
    if (!m_detached || !m_anchorId) return;
    const int gen = m_generation;
    handle(call("GET", QStringLiteral("/api/threads/%1/messages?around=%2&limit=200").arg(m_tid).arg(m_anchorId)), [this, gen](const QJsonDocument &doc) {
        if (gen != m_generation || !m_detached) return;
        QHash<qint64, QVariantMap> fresh;
        for (const auto &m : toRows(doc)) fresh.insert(m.value("id").toLongLong(), m);
        for (auto &m : m_msgs)
            if (const auto it = fresh.constFind(m.value("id").toLongLong()); it != fresh.cend()) m = *it;
        applyMessages();
    });
}

void Hub::setWindowActive(bool a) {
    if (a == m_windowActive) return;
    m_windowActive = a;
    emit windowActiveChanged();
    if (a && !m_tid.isEmpty()) {
        // What came in while the window was in the background gets the "new messages" line too.
        for (const auto &t : std::as_const(m_allThreads))
            if (t.value("tid") == m_tid && t.value("unread").toInt() > 0) { resetNew(t.value("unread").toInt()); m_messagesTimer.start(); }
        markRead(m_tid);
        Platform::instance()->withdraw(m_tid);  // clear this chat's notification once it is on screen
    }
}

void Hub::markRead(const QString &tid) {
    bool had = false;
    for (auto &t : m_allThreads)
        if (t.value("tid") == tid && t.value("unread").toInt() > 0) { t["unread"] = 0; had = true; }
    if (had) rebuildThreadModel();
    if (m_notifiedAt.remove(tid)) Platform::instance()->withdraw(tid);
    // WhatsApp read receipts go out even with no unread count (the hub decides), so always tell it.
    handle(call("POST", "/api/threads/" + tid + "/read"), {});
}

// ---------- sending ----------

namespace {
QString serviceFor(const QVariantMap &detail, int conversationId) {
    for (const auto &c : detail.value("conversations").toList()) {
        const QVariantMap cm = c.toMap();
        if (conversationId == 0 || cm.value("id").toInt() == conversationId) return cm.value("lastService").toString();
    }
    return QStringLiteral("imessage");
}
}  // namespace

qint64 Hub::newestId() const {
    qint64 id = 0;
    for (int i = 0; i < m_msgs.size() && i < 40; ++i) id = qMax(id, m_msgs.at(i).value("id").toLongLong());
    return id;
}

void Hub::send(const QString &textIn, int conversationId, int replyToId) {
    const QString text = textIn.trimmed();
    if (text.isEmpty() || m_tid.isEmpty()) return;
    showLatest();
    static int counter = 0;
    QVariantMap p{{"localKey", "p" + QString::number(QDateTime::currentMSecsSinceEpoch()) + '-' + QString::number(++counter)}, {"from_me", true}, {"kind", "text"}, {"body", text},
                  {"sent_at", isoNow()}, {"state", "sending"}, {"service", serviceFor(m_detail, conversationId)},
                  {"created", QDateTime::currentMSecsSinceEpoch()}, {"conversationId", conversationId},
                  {"replyToId", replyToId}, {"afterId", newestId()}};
    m_pending.prepend(p);
    applyMessages();

    moveToTop(m_tid, text);

    QJsonObject body{{"text", text}};
    if (conversationId) body.insert("conversationId", conversationId);
    if (replyToId) body.insert("replyToId", replyToId);
    const QString key = p.value("localKey").toString();
    const QString tid = m_tid;
    queueSend(tid, [this, tid, key, json = QJsonDocument(body).toJson()] {
        handle(call("POST", "/api/threads/" + tid + "/send", json),
               [this, tid, key](const QJsonDocument &) {
                   setPendingState(tid, key, "sent");
                   if (tid == m_tid) m_messagesTimer.start();
                   sendDone(tid);
                   emit sendResult(tid, true, {});
               },
               [this, tid, key](int, const QString &e) {
                   setPendingState(tid, key, "failed");
                   setError(e);
                   sendDone(tid);
                   emit sendResult(tid, false, e);
               });
    });
}

// Move a chat to the top of the inbox with what I just sent, before the hub confirms it.
void Hub::moveToTop(const QString &tid, const QString &text) {
    for (int i = 0; i < m_allThreads.size(); ++i)
        if (m_allThreads.at(i).value("tid") == tid) {
            QVariantMap t = m_allThreads.takeAt(i);
            t["last_body"] = text; t["last_from_me"] = true; t["last_at"] = isoNow(); t["last_unsent"] = false;
            t["last_has_attachment"] = false; t["unread"] = 0;
            m_allThreads.prepend(decorateThread(t));
            sortThreads();
            rebuildThreadModel();
            return;
        }
}

void Hub::sendTo(const QString &tid, const QString &textIn) {
    const QString text = textIn.trimmed();
    if (tid.isEmpty() || text.isEmpty() || !signedIn()) {
        emit sendResult(tid, false, signedIn() ? QStringLiteral("Nothing to send") : QStringLiteral("Not signed in"));
        return;
    }
    if (tid == m_tid) {  // the open chat: the usual path, so the window shows it as it goes out
        send(text, 0, 0);
        return;
    }
    moveToTop(tid, text);
    markRead(tid);  // replying means it has been seen
    ++m_writes;
    handle(call("POST", "/api/threads/" + tid + "/send", QJsonDocument(QJsonObject{{"text", text}}).toJson()),
           [this, tid](const QJsonDocument &) { --m_writes; scheduleThreads(1500); emit sendResult(tid, true, {}); },
           [this, tid](int, const QString &e) { --m_writes; scheduleThreads(0); emit sendResult(tid, false, e); });
}

QJsonObject Hub::islandState(int threads) const {
    QJsonArray list;
    for (int i = 0; i < m_allThreads.size() && i < threads; ++i) {
        const QVariantMap &t = m_allThreads.at(i);
        list << QJsonObject{{"tid", t.value("tid").toString()}, {"title", t.value("title").toString()},
                            {"initials", t.value("initials").toString()}, {"time", t.value("time").toString()},
                            {"preview", t.value("preview").toString()}, {"unread", t.value("unread").toInt()},
                            {"service", t.value("service").toString()}, {"isGroup", t.value("isGroup").toBool()},
                            {"muted", t.value("muted").toBool()}};
    }
    return QJsonObject{{"type", "state"}, {"signedIn", signedIn()}, {"online", m_online}, {"unread", m_unreadTotal},
                       {"threads", list}};
}

void Hub::retry(const QString &localKey) {
    for (int i = 0; i < m_pending.size(); ++i) {
        const QVariantMap p = m_pending.at(i);
        if (p.value("localKey") != localKey || p.value("state") != "failed") continue;
        m_pending.removeAt(i);
        saveOutbox();
        if (p.value("isFile").toBool()) {
            uploadFile(p.value("path").toString(), p.value("conversationId").toInt(), p.value("caption").toString(), p.value("voice").toBool());
            applyMessages();
        }
        else send(p.value("body").toString(), p.value("conversationId").toInt(), p.value("replyToId").toInt());
        return;
    }
}

void Hub::sendFiles(const QList<QUrl> &files, int conversationId, const QString &captionIn) {
    if (m_tid.isEmpty()) return;
    QStringList paths;
    for (const QUrl &u : files) {
        const QString path = u.isLocalFile() ? u.toLocalFile() : u.toString();
        if (QFileInfo(path).isFile()) paths << path;
    }
    const QString caption = captionIn.trimmed();
    if (paths.isEmpty()) {
        if (!caption.isEmpty()) send(caption, conversationId, 0);
        return;
    }
    for (int i = 0; i < paths.size(); ++i) uploadFile(paths.at(i), conversationId, i + 1 == paths.size() ? caption : QString(), false);
    if (!caption.isEmpty()) moveToTop(m_tid, caption);
    applyMessages();
}

void Hub::uploadFile(const QString &path, int conversationId, const QString &caption, bool voice) {
    static int counter = 0;
    const QFileInfo fi(path);
    if (!fi.isReadable()) { setError("Could not read " + fi.fileName()); return; }
    showLatest();

    const QString key = "f" + QString::number(QDateTime::currentMSecsSinceEpoch()) + '-' + QString::number(++counter);
    const QString label = voice ? QString::fromUtf8("\U0001F3A4 Voice message") : QString::fromUtf8("\U0001F4CE ") + fi.fileName();
    m_pending.prepend({{"localKey", key}, {"from_me", true}, {"kind", "text"}, {"body", caption.isEmpty() ? label : label + '\n' + caption},
                       {"sent_at", isoNow()}, {"state", "sending"}, {"service", serviceFor(m_detail, conversationId)},
                       {"created", QDateTime::currentMSecsSinceEpoch()}, {"conversationId", conversationId},
                       {"isFile", true}, {"path", path}, {"caption", caption}, {"voice", voice}, {"afterId", newestId()}});
    const QString tid = m_tid;
    queueSend(tid, [this, tid, p = m_pending.first()] { startUpload(tid, p); });
}

void Hub::startUpload(const QString &tid, const QVariantMap &p) {
    static QMimeDatabase mimes;
    const QString key = p.value("localKey").toString(), path = p.value("path").toString(), caption = p.value("caption").toString();
    const int conversationId = p.value("conversationId").toInt();
    const bool voice = p.value("voice").toBool();
    const QFileInfo fi(path);
    auto *file = new QFile(path);
    if (!file->open(QIODevice::ReadOnly)) {  // moved or deleted since it was added
        delete file;
        setPendingState(tid, key, "failed");
        setError("Could not read " + fi.fileName());
        sendDone(tid);
        return;
    }

    auto *multi = new QHttpMultiPart(QHttpMultiPart::FormDataType);
    auto field = [multi](const char *name, const QByteArray &value) {  // fields first: the hub reads them before the file
        QHttpPart part;
        part.setHeader(QNetworkRequest::ContentDispositionHeader, QByteArray("form-data; name=\"") + name + '"');
        part.setBody(value);
        multi->append(part);
    };
    if (conversationId) field("conversationId", QByteArray::number(conversationId));
    if (!caption.isEmpty()) field("caption", caption.toUtf8());
    if (voice) field("voice", "true");
    QHttpPart filePart;
    filePart.setHeader(QNetworkRequest::ContentTypeHeader, mimes.mimeTypeForFile(fi).name());
    QString name = fi.fileName();
    name.replace('"', '_');
    filePart.setHeader(QNetworkRequest::ContentDispositionHeader,
                       QStringLiteral("form-data; name=\"file\"; filename=\"%1\"").arg(name).toUtf8());
    filePart.setBodyDevice(file);
    file->setParent(multi);
    multi->append(filePart);

    QNetworkReply *reply = m_nam.post(request("/api/threads/" + tid + "/send-file"), multi);
    multi->setParent(reply);
    handle(reply, [this, tid, key](const QJsonDocument &) {
        setPendingState(tid, key, "sent");
        if (tid == m_tid) m_messagesTimer.start();
        scheduleThreads(1500);
        sendDone(tid);
    }, [this, tid, key](int, const QString &e) {
        setPendingState(tid, key, "failed");
        setError(e);
        sendDone(tid);
    });
}

QList<QUrl> Hub::pasteFiles() {
    const QMimeData *md = QGuiApplication::clipboard()->mimeData();
    if (!md) return {};
    QList<QUrl> out;
    if (md->hasUrls())
        for (const QUrl &u : md->urls())
            if (u.isLocalFile() && QFileInfo(u.toLocalFile()).isFile()) out << u;
    if (!out.isEmpty() || !md->hasImage()) return out;
    // A copied picture (a screenshot, an image copied from a browser): saved as a PNG to send like any file.
    const QImage img = qvariant_cast<QImage>(md->imageData());
    if (img.isNull()) return {};
    static int n = 0;
    const QString dir = cacheFile("paste/" + QString::number(QDateTime::currentMSecsSinceEpoch()) + '-' + QString::number(++n));
    QDir().mkpath(dir);
    const QString path = dir + "/image.png";
    if (!img.save(path, "PNG")) { setError(QStringLiteral("Could not paste the picture")); return {}; }
    return {QUrl::fromLocalFile(path)};
}

// The system's file picker. The files go to the chat that was open when it was asked for, if it still is.
void Hub::pickFile(int conversationId) {
    const QString tid = m_tid;
    Platform::instance()->pickFiles(
        QStringLiteral("Send a File"),
        [this, tid, conversationId](const QList<QUrl> &urls) { if (tid == m_tid) emit filesChosen(urls, conversationId); },
        [this](const QString &error) { setError(error); });
}

// ---------- attachments ----------

void Hub::fetchAttachment(qint64 id, int width, bool retry, std::function<void(QString, QString)> done) {
    const QString name = QString::number(id) + (width ? "w" + QString::number(width) : QString());
    const QString path = cacheFile("att/" + name);
    if (QFileInfo::exists(path)) {
        done(path, {});
        return;
    }
    auto it = m_fetching.find(name);
    if (it != m_fetching.end()) {
        it->append(std::move(done));
        return;
    }
    m_fetching.insert(name, {std::move(done)});
    QDir().mkpath(QFileInfo(path).absolutePath());
    auto *part = new QFile(path + ".part");
    QUrlQuery qs;
    if (width) qs.addQueryItem("w", QString::number(width));
    if (retry) qs.addQueryItem("retry", "1");
    QNetworkReply *reply = m_nam.get(request("/api/attachments/" + QString::number(id) + (qs.isEmpty() ? QString() : "?" + qs.toString())));
    part->setParent(reply);
    const bool opened = part->open(QIODevice::WriteOnly);
    // Stream to disk, so a large video never sits in memory.
    connect(reply, &QIODevice::readyRead, reply, [reply, part, opened] {
        if (opened && reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt() == 200) part->write(reply->readAll());
    });
    connect(reply, &QNetworkReply::finished, this, [this, reply, part, path, name, opened] {
        reply->deleteLater();
        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        QString err;
        if (status == 200 && opened) {
            part->write(reply->readAll());
            part->close();
            QFile::remove(path);
            if (!QFile::rename(part->fileName(), path)) err = QStringLiteral("Could not save the attachment");
        } else {
            part->close();
            part->remove();
            err = QJsonDocument::fromJson(reply->readAll()).object().value("error").toString();
            if (err.isEmpty()) err = status ? QStringLiteral("Not available (%1)").arg(status) : reply->errorString();
            if (status == 401 && signedIn()) signedOut();
        }
        const auto callbacks = m_fetching.take(name);
        for (const auto &cb : callbacks) cb(err.isEmpty() ? path : QString(), err);
    });
}

void Hub::fetchAvatar(const QString &tid, const QString &version, std::function<void(QString, QString)> done) {
    // The version is part of the file name: a changed photo is simply a new file, and old ones are never read again.
    const QString name = tid + '-' + version;
    const QString path = cacheFile("av/" + name);
    if (QFileInfo::exists(path)) {
        done(path, {});
        return;
    }
    auto it = m_fetching.find("av:" + name);
    if (it != m_fetching.end()) {
        it->append(std::move(done));
        return;
    }
    m_fetching.insert("av:" + name, {std::move(done)});
    QNetworkReply *reply = m_nam.get(request("/api/avatars/" + tid + "?w=128&v=" + version));
    connect(reply, &QNetworkReply::finished, this, [this, reply, path, name] {
        reply->deleteLater();
        const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        QString err;
        if (status == 200) {
            QDir().mkpath(QFileInfo(path).absolutePath());
            QSaveFile f(path);
            if (!f.open(QIODevice::WriteOnly) || f.write(reply->readAll()) < 0 || !f.commit()) err = QStringLiteral("Could not save the photo");
        } else {
            err = status ? QStringLiteral("No photo (%1)").arg(status) : reply->errorString();
            if (status == 401 && signedIn()) signedOut();
        }
        const auto callbacks = m_fetching.take("av:" + name);
        for (const auto &cb : callbacks) cb(err.isEmpty() ? path : QString(), err);
    });
}

void Hub::openAttachment(qint64 id, const QString &filename) {
    fetchAttachment(id, 0, false, [this, id, filename](const QString &path, const QString &err) {
        if (!err.isEmpty()) { setError(err); return; }
        // Open it under its real name, so the right app picks it up.
        QString name = QFileInfo(filename).fileName();
        if (name.isEmpty()) name = QString::number(id);
        const QString dir = cacheFile("open/" + QString::number(id));
        QDir().mkpath(dir);
        const QString link = dir + '/' + name;
        if (!QFileInfo::exists(link)) QFile::link(path, link);
        QDesktopServices::openUrl(QUrl::fromLocalFile(link));
    });
}

void Hub::copyText(const QString &text) { QGuiApplication::clipboard()->setText(text); }

QString Hub::linkHtml(const QString &text, bool whatsapp) const { return richText(text, whatsapp); }

void Hub::openLink(const QString &url) {
    const QUrl u(url);
    if (u.scheme() == "http" || u.scheme() == "https" || u.scheme() == "mailto" || u.scheme() == "tel") QDesktopServices::openUrl(u);
}

// ---------- pins, mute, reactions, typing, drafts, voice ----------

// Pinned chats first, in the order they were pinned; then the rest, newest first.
void Hub::sortThreads() {
    std::stable_sort(m_allThreads.begin(), m_allThreads.end(), [](const QVariantMap &a, const QVariantMap &b) {
        const QString pa = a.value("pinned_at").toString(), pb = b.value("pinned_at").toString();
        if (pa.isEmpty() != pb.isEmpty()) return !pa.isEmpty();
        if (!pa.isEmpty()) return parseTime(pa) < parseTime(pb);
        return parseTime(a.value("last_at")) > parseTime(b.value("last_at"));
    });
}

void Hub::redecorateThreads() {
    for (auto &t : m_allThreads) t = decorateThread(t);
    for (auto &t : m_archivedThreads) t = decorateThread(t);
    rebuildThreadModel();
}

void Hub::pinThread(const QString &tid, bool pin) {
    for (auto &t : m_allThreads)
        if (t.value("tid") == tid) {
            if (pin == !t.value("pinned_at").toString().isEmpty()) return;
            t["pinned_at"] = pin ? QVariant(isoNow()) : QVariant();
            t = decorateThread(t);
        }
    sortThreads();
    rebuildThreadModel();
    handle(call("POST", QStringLiteral("/api/threads/%1/%2").arg(tid, pin ? "pin" : "unpin"), "{}"),
           [this, tid](const QJsonDocument &) { scheduleThreads(0); if (tid == m_tid) refreshDetail(); },
           [this](int, const QString &e) { setError(e); scheduleThreads(0); });
}

void Hub::muteThread(const QString &tid, bool mute, int hours) {
    for (auto &t : m_allThreads)
        if (t.value("tid") == tid) { t["muted"] = mute; t = decorateThread(t); }
    rebuildThreadModel();
    QJsonObject body{{"muted", mute}};
    body.insert("hours", mute && hours > 0 ? QJsonValue(hours) : QJsonValue());
    handle(call("POST", "/api/threads/" + tid + "/mute", QJsonDocument(body).toJson()),
           [this, tid](const QJsonDocument &) { scheduleThreads(0); if (tid == m_tid) refreshDetail(); },
           [this](int, const QString &e) { setError(e); scheduleThreads(0); });
}

void Hub::loadReactions() {
    handle(call("GET", "/api/reactions"), [this](const QJsonDocument &doc) {
        m_reactionSets = doc.object().toVariantMap();
        applyMessages();  // rows that were built without choices
    });
}

QStringList Hub::reactionChoices(const QString &service) const {
    return m_reactionSets.value(service == "whatsapp" ? QStringLiteral("whatsapp") : QStringLiteral("apple")).toStringList();
}

void Hub::react(qint64 id, const QString &emoji) {
    // Show it at once; the hub's answer settles it (an error puts the real reactions back).
    if (m_detached) m_anchorId = id;
    for (auto &m : m_msgs) {
        if (m.value("id").toLongLong() != id) continue;
        QVariantList list;
        for (const auto &r : m.value("reactions").toList())
            if (!r.toMap().value("fromMe").toBool()) list << r;
        if (!emoji.isEmpty()) list << QVariantMap{{"emoji", emoji}, {"fromMe", true}, {"name", QString()}};
        m["reactions"] = list;
    }
    applyMessages();
    QJsonObject body{{"emoji", emoji.isEmpty() ? QJsonValue() : QJsonValue(emoji)}};
    handle(call("POST", QStringLiteral("/api/messages/%1/react").arg(id), QJsonDocument(body).toJson()),
           [this](const QJsonDocument &) { m_messagesTimer.start(); },
           [this](int, const QString &e) { setError(e); refreshCurrent(); });
}

void Hub::sendTyping(const QString &tid, int conversationId, bool typing, bool audio) {
    if (tid.isEmpty() || !conversationId || !signedIn()) return;
    QJsonObject body{{"conversationId", conversationId}, {"typing", typing}, {"audio", audio}};
    handle(call("POST", "/api/threads/" + tid + "/typing", QJsonDocument(body).toJson()), {});
}

QString Hub::typingLabel() const {
    const auto list = m_typing.value(m_tid);
    if (list.isEmpty()) return {};
    const bool audio = typingAudio();
    const QString verb = audio ? QStringLiteral("recording audio") : QStringLiteral("typing");
    if (!m_detail.value("isGroup").toBool()) return verb;
    QStringList names;
    for (const auto &t : list) if (!t.name.isEmpty()) names << t.name.section(' ', 0, 0);
    if (names.isEmpty()) return verb;
    if (names.size() == 1) return names.first() + QStringLiteral(" is ") + verb;
    const QString last = names.takeLast();
    return names.join(QStringLiteral(", ")) + QStringLiteral(" and ") + last + QStringLiteral(" are ") + verb;
}

bool Hub::typingAudio() const {
    for (const auto &t : m_typing.value(m_tid)) if (t.audio) return true;
    return false;
}

void Hub::dropTyping(const QString &tid, const QString &who) {
    auto it = m_typing.find(tid);
    if (it == m_typing.end()) return;
    if (who.isEmpty()) it->clear();
    else it->removeIf([&](const Typist &t) { return t.who == who; });
    if (it->isEmpty()) m_typing.erase(it);
    redecorateThreads();
    if (tid == m_tid) emit typingChanged();
}

void Hub::loadDrafts() {
    m_drafts.clear();
    QFile f(cacheFile("drafts.json"));
    if (!f.open(QIODevice::ReadOnly)) return;
    const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
    for (auto it = o.begin(); it != o.end(); ++it)
        if (!it.value().toString().trimmed().isEmpty()) m_drafts.insert(it.key(), it.value().toString());
}

void Hub::setDraft(const QString &tid, const QString &text) {
    if (tid.isEmpty()) return;
    const bool empty = text.trimmed().isEmpty();
    if (empty ? !m_drafts.contains(tid) : m_drafts.value(tid) == text) return;
    if (empty) m_drafts.remove(tid);
    else m_drafts.insert(tid, text);
    m_draftsTimer.start();
    if (tid != m_tid) redecorateThreads();  // the open chat's draft isn't shown in the list
}

void Hub::startRecording(int conversationId) {
    if (m_recording || m_tid.isEmpty()) return;
    QDir().mkpath(cacheFile("voice"));
    m_recordPath = cacheFile("voice/" + QString::number(QDateTime::currentMSecsSinceEpoch()) + ".wav");
    const QString err = Platform::instance()->startRecording(m_recordPath);
    if (!err.isEmpty()) { setError(err); return; }
    m_recording = true;
    m_recordConv = conversationId;
    m_recordStart = QDateTime::currentMSecsSinceEpoch();
    emit recordingChanged();
    sendTyping(m_tid, conversationId, true, true);
}

void Hub::stopRecording(bool send) {
    if (!m_recording) return;
    Platform::instance()->stopRecording();
    m_recording = false;
    emit recordingChanged();
    sendTyping(m_tid, m_recordConv, false, true);
    // Under a second is a slip of the finger, as in Messages.
    if (send && QDateTime::currentMSecsSinceEpoch() - m_recordStart >= 1000 && QFileInfo(m_recordPath).size() > 44) {
        uploadFile(m_recordPath, m_recordConv, {}, true);
        moveToTop(m_tid, QStringLiteral("Voice message"));
        applyMessages();
    } else {
        QFile::remove(m_recordPath);
    }
}

// ---------- live updates ----------

void Hub::connectLive() {
    if (!signedIn() || m_server.isEmpty()) return;
    if (m_ws.state() != QAbstractSocket::UnconnectedState) return;
    QUrl u(m_server + "/api/live");
    u.setScheme(u.scheme() == "https" ? "wss" : "ws");
    QNetworkRequest r = request({});
    r.setUrl(u);
    // The hub only lets its own pages open the live feed (it checks Origin against its host), so say where we belong.
    const QUrl base(m_server);
    r.setRawHeader("Origin", (base.scheme() + "://" + base.authority()).toUtf8());
    m_ws.open(r);
}

void Hub::onLive(const QString &text) {
    const QVariantMap ev = QJsonDocument::fromJson(text.toUtf8()).object().toVariantMap();
    const QString type = ev.value("type").toString();
    const int convId = ev.value("conversationId").toInt();
    bool inCurrent = false;
    for (const auto &c : m_detail.value("conversations").toList())
        if (c.toMap().value("id").toInt() == convId) inCurrent = true;

    if (type == "message") {
        const QString tid = ev.value("tid").toString();
        const QVariantMap preview = ev.value("preview").toMap();
        const bool fromMe = ev.value("fromMe").toBool();
        if (inCurrent || (!tid.isEmpty() && tid == m_tid)) m_messagesTimer.start();
        if (!fromMe && !tid.isEmpty()) dropTyping(tid);  // their message is here, so they stopped typing
        bool patched = false;
        if (!tid.isEmpty() && !preview.isEmpty()) {
            for (int i = 0; i < m_allThreads.size(); ++i) {
                if (m_allThreads.at(i).value("tid") != tid) continue;
                QVariantMap t = m_allThreads.takeAt(i);
                t["last_body"] = preview.value("body");
                t["last_from_me"] = fromMe;
                t["last_service"] = preview.value("service");
                t["last_sender_name"] = preview.value("sender_name");
                t["last_has_attachment"] = preview.value("has_attachment");
                t["last_unsent"] = false;
                t["last_at"] = isoNow();
                const bool reading = tid == m_tid && m_windowActive;
                if (!fromMe && !reading) t["unread"] = t.value("unread").toInt() + 1;
                m_allThreads.prepend(decorateThread(t));
                sortThreads();
                rebuildThreadModel();
                patched = true;
                if (reading && !fromMe) markRead(tid);
                break;
            }
        }
        // The local patch shows it at once; the hub's own list follows a little later.
        scheduleThreads(patched ? 5000 : 300);
        // Chats muted on the phone and archived chats stay quiet here too: no notification and no island banner.
        if (!fromMe && !preview.isEmpty() && !preview.value("muted").toBool() && !preview.value("archived").toBool()) {
            QVariantMap m = preview;
            QString who = preview.value("sender_name").toString();
            if (who.isEmpty()) who = preview.value("title").toString();
            QString body = oneLine(preview.value("body").toString().remove(QChar(0xFFFC)), 300);
            if (body.isEmpty() && preview.value("has_attachment").toBool()) body = QStringLiteral("Sent an attachment");
            m["sender"] = who;
            m["initials"] = initialsOf(preview.value("is_group").toBool() && !preview.value("title").toString().isEmpty() ? preview.value("title").toString() : who);
            m["text"] = body;
            m["time"] = clockText(QDateTime::currentDateTime());
            emit incoming(m);
            if (m_islandClients == 0) notify(preview);  // the island shows it instead
        }
    } else if (type == "message-updated") {
        if (inCurrent) { m_messagesTimer.start(); m_detailTimer.start(); }
        scheduleThreads(3000);
    } else if (type == "typing") {
        const QString tid = ev.value("tid").toString();
        if (tid.isEmpty()) return;
        const QString who = ev.value("sender").toString().isEmpty() ? ev.value("conversationId").toString() : ev.value("sender").toString();
        if (!ev.value("typing").toBool()) {
            dropTyping(tid, who);
            return;
        }
        // iMessage repeats nothing while someone types, so it gets longer before it expires than WhatsApp.
        const qint64 until = QDateTime::currentMSecsSinceEpoch() + (ev.value("network").toString() == "whatsapp" ? 25000 : 60000);
        auto &list = m_typing[tid];
        list.removeIf([&](const Typist &t) { return t.who == who; });
        list << Typist{who, ev.value("name").toString(), ev.value("audio").toBool(), until};
        if (!m_typingSweep.isActive()) m_typingSweep.start();
        redecorateThreads();
        if (tid == m_tid) emit typingChanged();
    } else if (type == "conversation-updated") {
        if (inCurrent) m_detailTimer.start();
        scheduleThreads(1500);
    } else if (type == "scheduled") {
        refreshAllScheduled();
        if (ev.value("tid").toString() == m_tid) { refreshScheduled(); m_messagesTimer.start(); }
    } else if (type == "refresh" || type == "send-request") {  // send-request: Claude asked to send, or one was decided
        if (type == "send-request") refreshApprovals();
        else refreshAllScheduled();
        scheduleThreads(1500);
        if (!m_tid.isEmpty()) m_messagesTimer.start();
    }
}

// ---------- notifications ----------

void Hub::notify(const QVariantMap &p) {
    const QString tid = p.value("tid").toString();
    if (m_windowActive && tid == m_tid) return;
    const QString who = p.value("sender_name").toString().isEmpty() ? QStringLiteral("Someone") : p.value("sender_name").toString();
    const QString title = p.value("is_group").toBool() && !p.value("title").toString().isEmpty()
                              ? who + QStringLiteral(" in ") + p.value("title").toString()
                              : who;
    QString body = oneLine(p.value("body").toString(), 300);
    if (body.isEmpty() && p.value("has_attachment").toBool()) body = QStringLiteral("Sent an attachment");

    // With the person's (or group's) photo when there is one. A photo that isn't cached yet is fetched first, but the
    // notification never waits long for it.
    m_notifiedAt.insert(tid, QDateTime::currentMSecsSinceEpoch());
    QString version;
    for (const auto &t : std::as_const(m_allThreads))
        if (t.value("tid") == tid) { version = t.value("avatar").toString(); break; }
    if (version.isEmpty()) {
        Platform::instance()->notify(tid, title, body);
        return;
    }
    auto shown = std::make_shared<bool>(false);
    auto show = [this, tid, title, body, shown](const QString &photo) {
        if (std::exchange(*shown, true) || !m_notifiedAt.contains(tid)) return;  // shown already, or read meanwhile
        Platform::instance()->notify(tid, title, body, photo);
    };
    fetchAvatar(tid, version, [show](const QString &path, const QString &) { show(path); });
    QTimer::singleShot(1500, this, [show] { show({}); });
}
