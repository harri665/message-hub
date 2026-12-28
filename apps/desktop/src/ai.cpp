// The hub's AI features (Cloudflare Workers AI), as in the web app: search by meaning, an answer to the search with the
// messages it came from, and suggested replies. All of it is off until the hub has them set up (see aiUsage).
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QUrl>

#include "hub.h"

// A model can take its time, and the hub may try a second one: wait longer than for other requests.
QNetworkReply *Hub::callAi(const QByteArray &verb, const QString &path, const QByteArray &body) {
    QNetworkRequest r = request(path);
    r.setTransferTimeout(200000);
    if (verb == "GET") return m_nam.get(r);
    r.setHeader(QNetworkRequest::ContentTypeHeader, "application/json");
    return m_nam.sendCustomRequest(r, verb, body.isEmpty() ? QByteArray("{}") : body);
}

QVariantMap Hub::aiHit(const QJsonObject &o) const {
    QString text = o.value("text").toString().split('\n').mid(0, 3).join(QStringLiteral(" \u00b7 "));
    if (text.size() > 220) text = text.left(220) + QChar(0x2026);
    return {{"n", o.value("n").toInt()}, {"tid", o.value("tid").toString()}, {"title", o.value("threadTitle").toString()},
            {"time", shortTime(o.value("firstSentAt").toVariant())}, {"text", text}, {"messageId", o.value("messageId").toInteger()}};
}

void Hub::aiFilterChanged() {
    const bool want = aiOn() && m_filter.trimmed().size() >= 3;
    if (want) m_aiTimer.start();
    else m_aiTimer.stop();
    m_aiHits.clear();
    m_aiSearchError.clear();
    m_aiSearching = want;
    emit aiSearchChanged();
    if (m_aiAnswer.isEmpty() && !m_aiAsking) return;
    m_aiAnswer.clear();
    m_aiAsking = false;
    emit aiAnswerChanged();
}

void Hub::aiSearch() {
    const QString q = m_filter.trimmed();
    auto done = [this, q](const QVariantList &hits, const QString &error) {
        if (m_filter.trimmed() != q) return;  // a newer search is on its way
        m_aiHits = hits;
        m_aiSearchError = error;
        m_aiSearching = false;
        emit aiSearchChanged();
    };
    handle(callAi("GET", "/api/ai/search?q=" + QString::fromUtf8(QUrl::toPercentEncoding(q))), [this, done](const QJsonDocument &doc) {
        QVariantList hits;
        for (const auto &v : doc.array())
            if (hits.size() < 8) hits << aiHit(v.toObject());
        done(hits, {});
    }, [done](int, const QString &e) { done({}, e); });
}

void Hub::askAi() {
    const QString q = m_filter.trimmed();
    if (q.size() < 3 || m_aiAsking) return;
    m_aiAsking = true;
    m_aiAnswer.clear();
    emit aiAnswerChanged();
    auto done = [this, q](const QVariantMap &answer) {
        if (m_filter.trimmed() != q || !m_aiAsking) return;
        m_aiAsking = false;
        m_aiAnswer = answer;
        emit aiAnswerChanged();
    };
    handle(callAi("POST", "/api/ai/ask", QJsonDocument(QJsonObject{{"q", q}}).toJson()), [this, done](const QJsonDocument &doc) {
        const QJsonObject o = doc.object();
        QVariantList sources;
        for (const auto &v : o.value("sources").toArray()) sources << aiHit(v.toObject());
        done({{"text", o.value("answer").toString()}, {"model", o.value("model").toString().section('/', -1)}, {"error", QString()}, {"sources", sources}});
    }, [done](int, const QString &e) { done({{"text", QString()}, {"model", QString()}, {"error", e}, {"sources", QVariantList{}}}); });
}

void Hub::suggestReplies() {
    const QString tid = m_tid;
    if (tid.isEmpty()) return;
    handle(callAi("POST", "/api/threads/" + tid + "/suggest-replies"), [this, tid](const QJsonDocument &doc) {
        emit suggestionsReady(tid, doc.object().value("suggestions").toVariant().toStringList());
    }, [this, tid](int, const QString &e) {
        if (tid == m_tid) emit notice(e, false);
        emit suggestionsReady(tid, {});
    });
}
