// Smaller things around the conversations: the send queue and what is kept of unsent messages, the "new messages" line,
// mark as unread, undo, the list of everything scheduled, what was shared in a chat, and recent emoji.
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocale>
#include <QRegularExpression>
#include <QSaveFile>
#include <QTimeZone>
#include <QUrlQuery>
#include <algorithm>

#include "hub.h"
#include "platform.h"
#include "theme.h"

// ---------- sending, one at a time per chat ----------

void Hub::queueSend(const QString &tid, std::function<void()> job) {
    ++m_writes;
    if (m_sendingIn.contains(tid)) {
        m_sendQueue[tid] << std::move(job);
        return;
    }
    m_sendingIn.insert(tid);
    job();
}

void Hub::sendDone(const QString &tid) {
    if (m_writes > 0) --m_writes;
    auto it = m_sendQueue.find(tid);
    if (it == m_sendQueue.end() || it->isEmpty()) {
        m_sendQueue.remove(tid);
        m_sendingIn.remove(tid);
        return;
    }
    const auto next = it->takeFirst();
    next();
}

void Hub::setPendingState(const QString &tid, const QString &key, const QString &state) {
    const bool open = tid == m_tid;
    if (!open && !m_stash.contains(tid)) return;
    for (auto &p : open ? m_pending : m_stash[tid])
        if (p.value("localKey") == key) {
            p["state"] = state;
            p["created"] = QDateTime::currentMSecsSinceEpoch();
        }
    if (open) applyMessages();
    if (state == "failed") saveOutbox();
    redecorateThreads();  // the list says "Not sent"
}

void Hub::stashPending() {
    if (!m_tid.isEmpty() && !m_pending.isEmpty()) m_stash.insert(m_tid, m_pending);
    m_pending.clear();
}

// Messages that could not be sent are kept on disk, so they are still there to retry after the app restarts (it does
// that by itself when the window closes, to go back to its idle size).
void Hub::saveOutbox() const {
    QJsonObject o;
    auto add = [&o](const QString &tid, const QList<QVariantMap> &list) {
        QJsonArray failed;
        for (const auto &p : list)
            if (p.value("state") == "failed") failed << QJsonObject::fromVariantMap(p);
        if (!failed.isEmpty()) o.insert(tid, failed);
    };
    for (auto it = m_stash.cbegin(); it != m_stash.cend(); ++it) add(it.key(), it.value());
    if (!m_tid.isEmpty()) add(m_tid, m_pending);
    const QString path = cacheFile("outbox.json");
    if (o.isEmpty()) {
        QFile::remove(path);
        return;
    }
    QDir().mkpath(QFileInfo(path).absolutePath());
    QSaveFile f(path);
    if (!f.open(QIODevice::WriteOnly)) return;
    f.write(QJsonDocument(o).toJson(QJsonDocument::Compact));
    f.commit();
}

void Hub::loadOutbox() {
    QFile f(cacheFile("outbox.json"));
    if (!f.open(QIODevice::ReadOnly)) return;
    const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
    for (auto it = o.begin(); it != o.end(); ++it)
        for (const auto &v : it.value().toArray()) m_stash[it.key()] << v.toObject().toVariantMap();
}

// ---------- the "new messages" line ----------

void Hub::resetNew(int count) {
    m_newCount = count;
    m_newId = 0;
    m_newRow = -1;
    m_newFresh = false;
    m_wantNew = false;
    emit newChanged();
}

// The first new message is the count-th one from someone else, counting back from the newest.
void Hub::findNew() {
    if (!m_newCount || m_newId || !m_newFresh) return;
    int left = m_newCount;
    for (const auto &m : std::as_const(m_msgs)) {
        if (m.value("from_me").toBool() || m.value("kind") == "system") continue;
        if (--left == 0) {
            m_newId = m.value("id").toLongLong();
            return;
        }
    }
    // The hub can count more than there is (a deleted message): the oldest one, then.
    if (!m_hasOlder && !m_msgs.isEmpty()) m_newId = m_msgs.last().value("id").toLongLong();
}

void Hub::jumpToNew() {
    showLatest();
    m_wantNew = m_newCount > 0 && !m_newId;
    if (m_newId) revealMessage(m_newId);
    else if (m_wantNew) loadOlder();
}

// ---------- read state, undo, preferences ----------

void Hub::markUnread(const QString &tid) {
    if (tid.isEmpty()) return;
    if (tid == m_tid) closeThread();
    for (auto *list : {&m_allThreads, &m_archivedThreads})
        for (auto &t : *list)
            if (t.value("tid") == tid && t.value("unread").toInt() == 0) t["unread"] = 1;
    redecorateThreads();
    handle(call("POST", "/api/threads/" + tid + "/unread"), [this](const QJsonDocument &) { scheduleThreads(0); },
           [this](int status, const QString &e) {
               setError(status == 404 ? QStringLiteral("Update your hub to mark chats as unread") : e);
               scheduleThreads(0);
           });
}

void Hub::undoArchive() {
    const auto u = m_undo;
    if (u.tid.isEmpty()) return;
    m_undo = {};
    m_archivedCount = qMax(0, m_archivedCount + (u.archived ? -1 : 1));
    emit archivedChanged();
    handle(call("POST", QStringLiteral("/api/threads/%1/%2").arg(u.tid, u.archived ? "unarchive" : "archive")),
           [this, u](const QJsonDocument &) {
               if (u.tid == m_tid) refreshDetail();
               // Archiving took the pin away, so it goes back on.
               if (u.archived && u.pinned)
                   handle(call("POST", "/api/threads/" + u.tid + "/pin"), [this](const QJsonDocument &) { scheduleThreads(0); },
                          [this](int, const QString &e) { setError(e); scheduleThreads(0); });
               else scheduleThreads(0);
           },
           [this](int, const QString &e) { setError(e); scheduleThreads(0); });
}

void Hub::setEnterSends(bool on) {
    if (on == m_enterSends) return;
    m_enterSends = on;
    writeConfig();
    emit enterSendsChanged();
}

void Hub::rememberWindow(int width, int height, bool maximized) {
    // A maximized window keeps the size it goes back to.
    const QSize size = maximized ? m_windowSize : QSize(width, height);
    if (size == m_windowSize && maximized == m_windowMaximized) return;
    m_windowSize = size;
    m_windowMaximized = maximized;
    writeConfig();
}

// A reply typed into a notification. If it can't be sent there may be no window to say so: a notification does, and the
// text waits in the chat as its draft (the open chat shows a failed message itself).
void Hub::replyFromNotification(const QString &tid, const QString &text) {
    if (text.trimmed().isEmpty()) return;
    const bool open = tid == m_tid;
    if (!open) {
        m_notifyReplies.insert(tid, text.trimmed());
        auto *once = new QObject(this);
        connect(this, &Hub::sendResult, once, [this, once, tid](const QString &sentTid, bool ok, const QString &error) {
            if (sentTid != tid) return;
            once->deleteLater();
            const QString reply = m_notifyReplies.take(tid);
            if (ok || reply.isEmpty()) return;
            const QString had = m_drafts.value(tid);
            setDraft(tid, had.isEmpty() ? reply : had + '\n' + reply);
            m_notifiedAt.insert(tid, QDateTime::currentMSecsSinceEpoch());
            Platform::instance()->notify(tid, QStringLiteral("Reply not sent"), error + QStringLiteral(". It is kept as a draft."));
        });
    }
    sendTo(tid, text);
}

// ---------- everything scheduled ----------

void Hub::refreshAllScheduled() {
    if (!signedIn()) return;
    handle(call("GET", "/api/scheduled"), [this](const QJsonDocument &doc) {
        QVariantList rows;
        for (const auto &v : doc.array()) {
            const QJsonObject s = v.toObject();
            const QString title = s.value("threadTitle").toString();
            rows << QVariantMap{{"id", s.value("id").toInteger()}, {"tid", s.value("tid").toString()},
                                {"title", title.isEmpty() ? QStringLiteral("Unknown") : title}, {"text", s.value("text").toString()},
                                {"service", s.value("service").toString()}, {"status", s.value("status").toString()},
                                {"error", s.value("error").toString()},
                                {"sendMs", QDateTime::fromString(s.value("sendAt").toString(), Qt::ISODateWithMs).toMSecsSinceEpoch()}};
        }
        std::sort(rows.begin(), rows.end(), [](const QVariant &a, const QVariant &b) {
            return a.toMap().value("sendMs").toLongLong() < b.toMap().value("sendMs").toLongLong();
        });
        if (rows == m_allScheduled) return;
        m_allScheduled = rows;
        emit allScheduledChanged();
    });
}

// ---------- time zones ----------

void Hub::setTimeZone(const QString &tid, const QString &zone) {
    const QJsonObject body{{"timeZone", zone.isEmpty() ? QJsonValue() : QJsonValue(zone)}};
    handle(call("POST", "/api/threads/" + tid + "/time-zone", QJsonDocument(body).toJson()),
           [this, tid](const QJsonDocument &doc) {
               if (tid == m_tid) {
                   m_detail["timeZone"] = doc.object().value("timeZone").toVariant();
                   emit currentChanged();
                   refreshDetail();
               }
               emit timeZoneSaved(tid, true);
           },
           [this, tid](int, const QString &e) { setError(e); emit timeZoneSaved(tid, false); });
}

void Hub::loadTimeZones() {
    handle(call("GET", "/api/time-zones"), [this](const QJsonDocument &doc) { emit timeZonesReady(doc.array().toVariantList(), {}); },
           [this](int, const QString &e) { emit timeZonesReady({}, e); });
}

QVariantMap Hub::theirTime(const QString &zone) const {
    const QTimeZone z(zone.toUtf8());
    if (zone.isEmpty() || !z.isValid()) return {};
    const QDateTime now = QDateTime::currentDateTime();
    const QDateTime there = now.toTimeZone(z);
    const QLocale l;
    const QString time = l.toString(there.time(), Theme::instance()->use24h() ? QStringLiteral("HH:mm") : QStringLiteral("h:mm AP"));
    const qint64 ahead = now.date().daysTo(there.date());
    const QString day = ahead == 0 ? QString() : ahead == 1 ? QStringLiteral("tomorrow") : ahead == -1 ? QStringLiteral("yesterday")
                                                                                         : l.toString(there.date(), QStringLiteral("dddd"));
    return {{"time", time}, {"day", day}, {"full", l.toString(there.date(), QStringLiteral("dddd, MMMM d")) + QStringLiteral(" at ") + time}};
}

// ---------- shared in a chat ----------

void Hub::loadShared(const QString &tid, const QString &kind, int offset) {
    constexpr int kSharedPage = 40;
    QUrlQuery qs;
    qs.addQueryItem("q", "has: " + kind);
    qs.addQueryItem("tid", tid);
    qs.addQueryItem("limit", QString::number(kSharedPage));
    qs.addQueryItem("offset", QString::number(offset));
    handle(call("GET", "/api/search?" + qs.toString(QUrl::FullyEncoded)), [this, tid, kind, offset](const QJsonDocument &doc) {
        static const QRegularExpression url(QStringLiteral(R"((?:https?://|www\.)[^\s<>"]+[^\s<>".,;:!?)\]'])"));
        static const QRegularExpression shortened(QStringLiteral("^https?://(www\\.)?"));
        QVariantList items;
        const QJsonArray found = doc.array();
        for (const auto &v : found) {
            const QJsonObject m = v.toObject();
            const QDateTime at = QDateTime::fromString(m.value("sent_at").toString(), Qt::ISODateWithMs).toLocalTime();
            const QVariantMap base{{"messageId", m.value("id").toInteger()},
                                   {"when", QLocale().toString(at.date(), at.date().year() == QDate::currentDate().year() ? QStringLiteral("MMM d") : QStringLiteral("MMM d, yyyy"))}};
            if (kind == "link") {
                auto it = url.globalMatch(m.value("body").toString());
                while (it.hasNext()) {
                    const QString link = it.next().captured();
                    QVariantMap row = base;
                    row["url"] = link.startsWith("www.") ? "https://" + link : link;
                    row["name"] = QString(link).remove(shortened);
                    items << row;
                }
                continue;
            }
            for (const auto &a : m.value("attachments").toArray()) {
                const QVariantMap att = a.toObject().toVariantMap();
                const QString mime = att.value("mime").toString();
                const bool media = mime.startsWith("image/") || mime.startsWith("video/") || mime.startsWith("audio/");
                if (kind == "file" ? media : !mime.startsWith(kind + '/')) continue;
                QVariantMap row = base;
                row["id"] = att.value("id");
                row["mime"] = mime;
                row["name"] = att.value("filename").toString().isEmpty() ? QStringLiteral("File") : att.value("filename").toString();
                row["width"] = att.value("width").toInt();
                row["height"] = att.value("height").toInt();
                items << row;
            }
        }
        emit sharedReady(tid, kind, offset, items, found.size() >= kSharedPage, {});
    }, [this, tid, kind, offset](int, const QString &e) { emit sharedReady(tid, kind, offset, {}, false, e); });
}

// ---------- recent emoji ----------

QStringList Hub::recentEmoji() {
    if (!m_recentLoaded) {
        m_recentLoaded = true;
        QFile f(cacheFile("emoji.json"));
        if (f.open(QIODevice::ReadOnly))
            for (const auto &v : QJsonDocument::fromJson(f.readAll()).array()) m_recentEmoji << v.toString();
    }
    return m_recentEmoji;
}

void Hub::noteEmoji(const QString &emoji) {
    recentEmoji();
    m_recentEmoji.removeAll(emoji);
    m_recentEmoji.prepend(emoji);
    while (m_recentEmoji.size() > 24) m_recentEmoji.removeLast();
    QDir().mkpath(QFileInfo(cacheFile("emoji.json")).absolutePath());
    QSaveFile f(cacheFile("emoji.json"));
    if (!f.open(QIODevice::WriteOnly)) return;
    f.write(QJsonDocument(QJsonArray::fromStringList(m_recentEmoji)).toJson(QJsonDocument::Compact));
    f.commit();
}
