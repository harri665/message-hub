// The hub's AI features, when it has them (GET /api/ai/status): messages that match the search text by meaning,
// an answer to the search text from the messages (Ask AI), and reply suggestions for the open chat. These are the
// desktop versions of the web app's AiSearch and the composer's Suggest button. Photo descriptions need nothing here:
// they come with each attachment (`description`) and the QML shows them.
#include "hub.h"

#include <QDateTime>
#include <QJsonArray>
#include <QJsonObject>
#include <QRegularExpression>
#include <QUrlQuery>

namespace {
constexpr int kMeaningDelay = 600;         // ms after the last keystroke, so typing doesn't send a request per key
constexpr int kMeaningHits = 8;
constexpr qint64 kMeaningFresh = 5 * 60000;

// A hit's text as one short line: its first three messages joined with " · ", at most 220 characters.
QString snippetOf(const QString &text) {
    QString s = text.split('\n').mid(0, 3).join(QStringLiteral(" · "));
    if (s.size() > 220) s = s.left(220) + QChar(0x2026);
    return s;
}
}  // namespace

void Hub::initAi() {
    m_meaningTimer.setSingleShot(true);
    m_meaningTimer.setInterval(kMeaningDelay);
    connect(&m_meaningTimer, &QTimer::timeout, this, &Hub::searchMeaning);
    connect(this, &Hub::filterChanged, this, [this] {
        updateMeaning();
        emit aiAnswerChanged();  // the answer shows only while the search text is its question
    });
    connect(this, &Hub::aiEnabledChanged, this, [this] {
        updateMeaning();
        if (!m_aiEnabled) clearSuggestions();
    });
    // Suggestions belong to the chat they were asked for.
    connect(this, &Hub::currentChanged, this, [this] {
        if (!m_suggestTid.isEmpty() && m_suggestTid != m_tid) clearSuggestions();
    });
    connect(this, &Hub::signedInChanged, this, [this] {
        if (signedIn()) return;
        setAiEnabled(false);
        m_meaningCache.clear();
        m_askQuery.clear();
        m_askAnswer.clear();
        m_askError.clear();
        m_asking = false;
        emit aiAnswerChanged();
    });
}

void Hub::setAiEnabled(bool on) {
    if (on == m_aiEnabled) return;
    m_aiEnabled = on;
    emit aiEnabledChanged();
}

QVariantMap Hub::hitRow(const QVariantMap &h) const {
    QString title = h.value("threadTitle").toString();
    if (title.isEmpty()) title = QStringLiteral("Unknown");
    return {{"key", h.value("chunkId").toString()},
            {"tid", h.value("tid").toString()},
            {"messageId", h.value("messageId").toLongLong()},
            {"title", title},
            {"time", listTimeOf(h.value("firstSentAt"))},
            {"snippet", snippetOf(h.value("text").toString())}};
}

// ---------- search by meaning ----------

void Hub::setMeaning(const QString &state, const QVariantList &hits, const QString &error) {
    m_meaningState = state;
    m_meaningHits = hits;
    m_meaningError = error;
    emit meaningChanged();
}

void Hub::updateMeaning() {
    const QString q = m_filter.trimmed();
    if (!m_aiEnabled || q.size() < 3) {
        m_meaningTimer.stop();
        m_meaningQuery.clear();
        if (!m_meaningState.isEmpty() || !m_meaningHits.isEmpty()) setMeaning({});
        return;
    }
    if (q == m_meaningQuery) return;  // e.g. a space added at the end
    m_meaningQuery = q;
    const auto cached = m_meaningCache.constFind(q);
    if (cached != m_meaningCache.cend() && QDateTime::currentMSecsSinceEpoch() - cached->at < kMeaningFresh) {
        m_meaningTimer.stop();
        setMeaning(QStringLiteral("done"), cached->hits);
        return;
    }
    setMeaning(QStringLiteral("searching"));
    m_meaningTimer.start();
}

void Hub::searchMeaning() {
    const QString q = m_meaningQuery;
    if (q.isEmpty() || !signedIn()) return;
    QUrlQuery qs;
    qs.addQueryItem("q", q);
    qs.addQueryItem("limit", QString::number(kMeaningHits));
    handle(call("GET", "/api/ai/search?" + qs.toString(QUrl::FullyEncoded)),
           [this, q](const QJsonDocument &doc) {
               QVariantList hits;
               for (const auto &v : doc.array()) {
                   if (hits.size() >= kMeaningHits) break;
                   hits << hitRow(v.toObject().toVariantMap());
               }
               const qint64 now = QDateTime::currentMSecsSinceEpoch();
               for (auto it = m_meaningCache.begin(); it != m_meaningCache.end();)
                   it = now - it->at >= kMeaningFresh ? m_meaningCache.erase(it) : std::next(it);
               m_meaningCache.insert(q, {now, hits});
               if (q == m_meaningQuery) setMeaning(QStringLiteral("done"), hits);
           },
           [this, q](int, const QString &e) {
               if (q == m_meaningQuery) setMeaning(QStringLiteral("error"), {}, e);
           });
}

// ---------- Ask AI ----------

QVariantMap Hub::aiAnswer() const { return m_askQuery == m_filter.trimmed() ? m_askAnswer : QVariantMap(); }
QString Hub::aiAnswerError() const { return m_askQuery == m_filter.trimmed() ? m_askError : QString(); }

void Hub::askAi() {
    const QString q = m_filter.trimmed();
    if (m_asking || q.size() < 3 || !signedIn()) return;
    m_asking = true;
    m_askQuery = q;
    m_askAnswer.clear();
    m_askError.clear();
    emit aiAnswerChanged();
    const QByteArray body = QJsonDocument(QJsonObject{{"q", q}}).toJson(QJsonDocument::Compact);
    handle(call("POST", QStringLiteral("/api/ai/ask"), body),
           [this](const QJsonDocument &doc) {
               m_asking = false;
               const QJsonObject o = doc.object();
               // Sources by their number, for the [n] citations in the answer.
               QHash<int, QVariantMap> byN;
               QVariantList sources;
               for (const auto &v : o.value("sources").toArray()) {
                   const QVariantMap s = v.toObject().toVariantMap();
                   QVariantMap row = hitRow(s);
                   row["n"] = s.value("n").toInt();
                   row["title"] = QStringLiteral("[%1] ").arg(s.value("n").toInt()) + row.value("title").toString();
                   byN.insert(s.value("n").toInt(), row);
                   sources << row;
               }
               // The answer as styled text: escaped, line breaks kept, and each [n] that names a source a link to it.
               static const QRegularExpression cite(QStringLiteral(R"(\[(\d+)\])"));
               const QString answer = o.value("answer").toString().trimmed();
               QString html;
               qsizetype last = 0;
               auto it = cite.globalMatch(answer);
               while (it.hasNext()) {
                   const auto m = it.next();
                   const auto src = byN.constFind(m.captured(1).toInt());
                   if (src == byN.cend()) continue;
                   html += answer.mid(last, m.capturedStart() - last).toHtmlEscaped();
                   html += QStringLiteral("<a href=\"cite:%1:%2\">[%3]</a>")
                               .arg(src->value("tid").toString(), src->value("messageId").toString(), m.captured(1));
                   last = m.capturedEnd();
               }
               html += answer.mid(last).toHtmlEscaped();
               html.replace('\n', QStringLiteral("<br>"));
               const QString model = o.value("model").toString().section('/', -1);
               m_askAnswer = {{"html", html},
                              {"sources", sources},
                              {"sourcesLabel", sources.isEmpty() ? QString()
                                               : QStringLiteral("From %1 conversation%2").arg(sources.size()).arg(sources.size() == 1 ? QString() : QStringLiteral("s"))},
                              {"note", QStringLiteral("AI answer%1. Check the messages before relying on it.")
                                           .arg(model.isEmpty() ? QString() : QStringLiteral(" (%1)").arg(model))}};
               emit aiAnswerChanged();
           },
           [this](int, const QString &e) {
               m_asking = false;
               m_askError = e;
               emit aiAnswerChanged();
           });
}

// ---------- reply suggestions ----------

void Hub::suggestReplies() {
    if (m_tid.isEmpty() || !signedIn() || (m_suggesting && m_suggestTid == m_tid)) return;
    const QString tid = m_tid;
    const int gen = ++m_suggestGen;
    m_suggestTid = tid;
    m_suggestions.clear();
    m_suggestError.clear();
    m_suggesting = true;
    emit suggestionsChanged();
    handle(call("POST", QStringLiteral("/api/threads/%1/suggest-replies").arg(tid)),
           [this, gen](const QJsonDocument &doc) {
               if (gen != m_suggestGen) return;  // dropped, or another chat is open now
               m_suggesting = false;
               for (const auto &v : doc.object().value("suggestions").toArray()) {
                   const QString s = v.toString().trimmed();
                   if (!s.isEmpty() && !m_suggestions.contains(s)) m_suggestions << s;
               }
               if (m_suggestions.isEmpty()) m_suggestError = QStringLiteral("No suggestions this time.");
               emit suggestionsChanged();
           },
           [this, gen](int, const QString &e) {
               if (gen != m_suggestGen) return;
               m_suggesting = false;
               m_suggestError = e.isEmpty() ? QStringLiteral("Could not suggest replies.") : e;
               emit suggestionsChanged();
           });
}

void Hub::clearSuggestions() {
    ++m_suggestGen;
    const bool had = m_suggesting || !m_suggestions.isEmpty() || !m_suggestError.isEmpty() || !m_suggestTid.isEmpty();
    m_suggestTid.clear();
    m_suggestions.clear();
    m_suggestError.clear();
    m_suggesting = false;
    if (had) emit suggestionsChanged();
}
