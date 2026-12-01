#pragma once

#include <QHash>
#include <QSet>
#include <QSize>
#include <QJsonDocument>
#include <QNetworkAccessManager>
#include <QObject>
#include <QTimer>
#include <QUrl>
#include <QVariantMap>
#include <QWebSocket>
#include <functional>
#include <qqmlintegration.h>

#include "listmodel.h"

class QQmlEngine;
class QJSEngine;
class QNetworkReply;

// Everything that talks to the message hub: sign-in, the inbox, the open thread, sending, search, the live socket,
// attachments and desktop notifications. Lives for the whole process, so the socket and notifications keep working
// after the window is closed (the window and all of QML are freed then, see main.cpp).
class Hub : public QObject {
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(QString server READ server NOTIFY serverChanged)
    Q_PROPERTY(bool signedIn READ signedIn NOTIFY signedInChanged)
    Q_PROPERTY(bool online READ online NOTIFY onlineChanged)
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged)
    Q_PROPERTY(QString error READ error NOTIFY errorChanged)
    Q_PROPERTY(JsonListModel *threads READ threads CONSTANT)
    Q_PROPERTY(JsonListModel *messages READ messages CONSTANT)
    Q_PROPERTY(JsonListModel *results READ results CONSTANT)
    Q_PROPERTY(QString filter READ filter WRITE setFilter NOTIFY filterChanged)
    Q_PROPERTY(QString currentTid READ currentTid NOTIFY currentChanged)
    Q_PROPERTY(QVariantMap current READ current NOTIFY currentChanged)
    Q_PROPERTY(bool hasOlder READ hasOlder NOTIFY olderChanged)
    Q_PROPERTY(bool loadingOlder READ loadingOlder NOTIFY olderChanged)
    Q_PROPERTY(int unreadTotal READ unreadTotal NOTIFY unreadTotalChanged)
    Q_PROPERTY(bool showArchived READ showArchived NOTIFY archivedChanged)
    Q_PROPERTY(int archivedCount READ archivedCount NOTIFY archivedChanged)
    Q_PROPERTY(int archivedUnread READ archivedUnread NOTIFY archivedChanged)
    Q_PROPERTY(bool windowActive READ windowActive WRITE setWindowActive NOTIFY windowActiveChanged)
    // Today's Cloudflare Workers AI use, for the gear menu: { owner, hubUsed, remaining, limit, accountKnown };
    // empty when the hub's AI features are off.
    Q_PROPERTY(QVariantMap aiUsage READ aiUsage NOTIFY aiUsageChanged)
    // Messages the hub will send later in the open chat (and failed ones, with their error).
    Q_PROPERTY(JsonListModel *scheduled READ scheduled CONSTANT)
    Q_PROPERTY(QString hubTimeZone READ hubTimeZone NOTIFY hubTimeZoneChanged)
    // Who is typing in the open chat: "" for nobody, "typing" in a 1:1 chat, "Ana is typing" in a group.
    Q_PROPERTY(QString typingLabel READ typingLabel NOTIFY typingChanged)
    Q_PROPERTY(bool typingAudio READ typingAudio NOTIFY typingChanged)  // recording a voice message rather than typing
    Q_PROPERTY(bool recording READ recording NOTIFY recordingChanged)    // I am recording a voice message

public:
    static Hub *instance();
    static Hub *create(QQmlEngine *, QJSEngine *);

    QString server() const { return m_server; }
    bool signedIn() const { return !m_token.isEmpty(); }
    bool online() const { return m_online; }
    bool busy() const { return m_busy; }
    QString error() const { return m_error; }
    JsonListModel *threads() { return &m_threadModel; }
    JsonListModel *messages() { return &m_messageModel; }
    JsonListModel *results() { return &m_resultModel; }
    JsonListModel *scheduled() { return &m_scheduledModel; }
    QString hubTimeZone() const { return m_hubZone; }
    QString typingLabel() const;
    bool typingAudio() const;
    bool recording() const { return m_recording; }
    QString filter() const { return m_filter; }
    void setFilter(const QString &f);
    QString currentTid() const { return m_tid; }
    QVariantMap current() const { return m_detail; }
    bool hasOlder() const { return m_hasOlder; }
    bool loadingOlder() const { return m_loadingOlder; }
    int unreadTotal() const { return m_unreadTotal; }
    bool showArchived() const { return m_showArchived; }
    int archivedCount() const { return m_archivedCount; }
    int archivedUnread() const { return m_archivedUnread; }
    bool windowActive() const { return m_windowActive; }
    QVariantMap aiUsage() const { return m_aiUsage; }
    void setWindowActive(bool a);

    Q_INVOKABLE void login(const QString &server, const QString &password);
    Q_INVOKABLE void logout();
    Q_INVOKABLE void openThread(const QString &tid);
    Q_INVOKABLE void closeThread();
    Q_INVOKABLE void loadOlder();
    Q_INVOKABLE void send(const QString &text, int conversationId, int replyToId);
    Q_INVOKABLE void retry(const QString &localKey);
    // The system's file picker; the chosen files come back through filesChosen() (the composer stages them).
    Q_INVOKABLE void pickFile(int conversationId);
    // Sends files one after another; the caption goes with the last one.
    Q_INVOKABLE void sendFiles(const QList<QUrl> &files, int conversationId, const QString &caption = {});
    // What the clipboard holds as files: copied files, or a copied picture saved as a PNG. Empty when it holds text.
    Q_INVOKABLE QList<QUrl> pasteFiles();
    // Voice messages: records the microphone until stopRecording(); send = false throws the recording away.
    // The hub turns it into each service's voice note (iMessage audio message, WhatsApp voice note).
    Q_INVOKABLE void startRecording(int conversationId);
    Q_INVOKABLE void stopRecording(bool send);
    Q_INVOKABLE void openAttachment(qint64 id, const QString &filename);
    // The in-app image viewer (imageviewer.cpp): save a photo with the system's Save As dialog, copy it to the clipboard,
    // fetch the original file (originalReady() gives its path, for animated GIFs), and remember the real size of photos
    // the hub had no size for, so their rows don't change height when they scroll back into view.
    Q_INVOKABLE void saveAttachment(qint64 id, const QString &filename, const QString &mime);
    Q_INVOKABLE void copyImage(qint64 id);
    Q_INVOKABLE void fetchOriginal(qint64 id);
    Q_INVOKABLE QSize knownImageSize(qint64 id) const { return m_imageSizes.value(id); }
    Q_INVOKABLE void noteImageSize(qint64 id, int w, int h) { if (w > 0 && h > 0) m_imageSizes.insert(id, QSize(w, h)); }
    // Scheduled messages: the hub sends them at whenMs (milliseconds since the epoch), so the app can be closed. scheduleResult() reports the outcome.
    Q_INVOKABLE void schedule(const QString &text, int conversationId, int replyToId, qint64 whenMs);
    Q_INVOKABLE void editScheduled(qint64 id, const QString &text, qint64 whenMs);
    Q_INVOKABLE void sendScheduledNow(qint64 id);  // also the retry for a failed one
    Q_INVOKABLE void cancelScheduled(qint64 id);   // also dismisses a failed one
    Q_INVOKABLE QString sendsLabel(qint64 whenMs) const;  // "tomorrow at 9:00 AM"
    Q_INVOKABLE QVariantList quickTimes() const;           // [{ label, time, ms }]: later today 18:00, tomorrow 9:00, Monday 9:00
    Q_INVOKABLE QString localTimeZone() const;
    Q_INVOKABLE QString inHubZone(qint64 whenMs) const;    // that moment as the hub's TIME_ZONE shows it
    // Pin a chat to the top of the list, or unpin it (kept in the hub, so every app shows the same pins).
    Q_INVOKABLE void pinThread(const QString &tid, bool pin);
    // Mute a chat (hours 0: until unmuted) or unmute it. WhatsApp chats are muted on the phone too.
    Q_INVOKABLE void muteThread(const QString &tid, bool mute, int hours);
    // Reactions: the ones a message's service can send (iMessage's tapbacks, a row of WhatsApp emoji), and sending
    // mine (an empty emoji takes mine away).
    Q_INVOKABLE QStringList reactionChoices(const QString &service) const;
    Q_INVOKABLE void react(qint64 id, const QString &emoji);
    // My typing indicator in a chat; the composer repeats "typing" every few seconds while keys are pressed.
    Q_INVOKABLE void sendTyping(const QString &tid, int conversationId, bool typing, bool audio = false);
    // Unsent text per chat, kept on disk with the session. The chat list shows it as "Draft: ...".
    Q_INVOKABLE QString draft(const QString &tid) const { return m_drafts.value(tid); }
    Q_INVOKABLE void setDraft(const QString &tid, const QString &text);
    // Archive or unarchive a whole chat (the hub applies it to every chat of the person, and to WhatsApp).
    Q_INVOKABLE void archiveThread(const QString &tid, bool archive);
    // Switch the sidebar between the inbox and the archived chats.
    Q_INVOKABLE void setShowArchived(bool show);
    // Bring a message into view (loading older pages if it isn't loaded yet); revealRequested() reports its row.
    Q_INVOKABLE void revealMessage(qint64 id);
    Q_INVOKABLE void copyText(const QString &text);
    Q_INVOKABLE void refresh();
    Q_INVOKABLE void openLink(const QString &url);
    // Link cards (linkpreviews.cpp): the hub's preview for a message's link; empty until linkPreviewReady(messageId).
    Q_INVOKABLE QVariant linkPreview(qint64 messageId);
    Q_INVOKABLE QString linkHtml(const QString &text) const;
    Q_INVOKABLE void clearError() { setError({}); }

    // ---- new conversations (compose.cpp) ----
    // Contact suggestions for a name, number or email; which services reach one address; and the first message of a new
    // conversation (on success the new chat is opened and the inbox refreshed). Answers come back as the signals below.
    Q_INVOKABLE void searchContacts(const QString &q);
    Q_INVOKABLE void checkAddress(const QString &address);
    Q_INVOKABLE void compose(const QStringList &addresses, const QString &service, const QString &text);

    // ---- for MacShell's Dynamic Island (see App::addIslandClient) ----
    // Send to any chat, open or not; the outcome comes back through sendResult().
    void sendTo(const QString &tid, const QString &text);
    void markReadNow(const QString &tid) { markRead(tid); }
    // The inbox for the island: sign-in state, connection, unread total and the most recent chats.
    QJsonObject islandState(int threads) const;
    // While the island is listening it shows new messages itself, so the app stops sending desktop notifications.
    void setIslandClients(int n) { m_islandClients = n; }

    // For the image provider: calls back on the main thread with a local file path (or an error).
    // width 0 = the original; otherwise the hub's resized copy (320, 640 or 1280 px wide).
    // A thread's profile photo (version = the hub's photo version, so a changed photo is a new cache entry).
    void fetchAvatar(const QString &tid, const QString &version, std::function<void(QString path, QString error)> done);
    void fetchAttachment(qint64 id, int width, bool retry, std::function<void(QString path, QString error)> done);
    // A link card's picture or icon (kind "image" or "icon") for a message whose preview has been loaded.
    void fetchLinkImage(qint64 messageId, const QString &kind, std::function<void(QString path, QString error)> done);

    // Called when the window goes away: drop the per-thread state so the process idles small.
    void releaseView();
    bool idle() const { return m_writes == 0; }

    // ---- send approvals, status, filters (approvals.cpp) ----
    // Messages Claude asked to send (nothing goes out until approved here), the hub's connection status line and the
    // inbox filter (all / unread / apple / whatsapp). approvals rows: id, title, service, when, requestedBy, text,
    // replyText, error, busy, failed.
    Q_PROPERTY(QVariantList approvals READ approvals NOTIFY approvalsChanged)
    Q_PROPERTY(int approvalCount READ approvalCount NOTIFY approvalsChanged)
    Q_PROPERTY(bool approvalsOpen READ approvalsOpen WRITE setApprovalsOpen NOTIFY approvalsOpenChanged)
    Q_PROPERTY(QString statusText READ statusText NOTIFY statusChanged)
    Q_PROPERTY(bool statusWarn READ statusWarn NOTIFY statusChanged)
    Q_PROPERTY(QString inboxFilter READ inboxFilter WRITE setInboxFilter NOTIFY inboxFilterChanged)
public:
    QVariantList approvals() const { return m_approvalRows; }
    int approvalCount() const;
    bool approvalsOpen() const { return m_approvalsOpen; }
    void setApprovalsOpen(bool open);
    QString statusText() const { return m_statusText; }
    bool statusWarn() const { return m_statusWarn; }
    QString inboxFilter() const { return m_inboxFilter; }
    void setInboxFilter(const QString &f);
    Q_INVOKABLE void approveSend(int id);
    Q_INVOKABLE void rejectSend(int id);   // also dismisses a failed one
    Q_INVOKABLE void openHubSettings();    // the hub's web settings, in the browser
    Q_INVOKABLE void refreshAiUsage();     // also every 30 s with the connection status
private:
    void initApprovals();                  // called once from the constructor
    void refreshApprovals();               // also on the live "send-request" event
    void refreshStatus();
    void decideSend(int id, bool approve);
    void rebuildApprovalRows();
    QList<QVariantMap> applyInboxFilter(const QList<QVariantMap> &rows) const;
    QList<QVariantMap> m_approvals;        // pending ones, as the hub returned them
    QList<QVariantMap> m_approvalsFailed;  // approved but the hub could not send them: kept until dismissed
    QHash<int, QString> m_approvalErrors;  // per request: why approve/reject did not work
    QSet<int> m_approvalsBusy;
    QHash<int, QVariantMap> m_approvalsInflight;  // being approved or rejected: stay listed even after the hub stops calling them pending
    QVariantList m_approvalRows;
    bool m_approvalsOpen = false;
    QString m_statusText;
    bool m_statusWarn = false;
    QString m_inboxFilter = QStringLiteral("all");
    QTimer m_approvalsTimer;
    QTimer m_statusTimer;
    QNetworkReply *m_statusReply = nullptr;

    // ---- AI features (ai.cpp): search by meaning, Ask AI, reply suggestions ----
    // The desktop versions of the web app's AiSearch (under the word search) and the composer's Suggest button.
    // aiEnabled: the hub has AI features on (GET /api/ai/status, checked with the connection status).
    Q_PROPERTY(bool aiEnabled READ aiEnabled NOTIFY aiEnabledChanged)
    // Messages close in meaning to the search text (3 characters or more, 600 ms after typing stops). meaningState is
    // "" (not shown), "searching", "error" (meaningError says why) or "done"; meaningHits rows: key, tid, messageId,
    // title, time, snippet.
    Q_PROPERTY(QString meaningState READ meaningState NOTIFY meaningChanged)
    Q_PROPERTY(QString meaningError READ meaningError NOTIFY meaningChanged)
    Q_PROPERTY(QVariantList meaningHits READ meaningHits NOTIFY meaningChanged)
    // Ask AI about the search text. aiAnswer (empty unless the search text is still the question that was asked):
    // html (the answer, its [n] citations as links "cite:<tid>:<messageId>"), sources (hit rows as above, plus n),
    // sourcesLabel ("From 3 conversations") and note ("AI answer (model). Check the messages ...").
    Q_PROPERTY(QVariantMap aiAnswer READ aiAnswer NOTIFY aiAnswerChanged)
    Q_PROPERTY(QString aiAnswerError READ aiAnswerError NOTIFY aiAnswerChanged)
    Q_PROPERTY(bool aiAsking READ aiAsking NOTIFY aiAnswerChanged)
    // Reply suggestions for the open chat; they only fill the message box. Opening another chat drops them.
    Q_PROPERTY(QStringList suggestions READ suggestions NOTIFY suggestionsChanged)
    Q_PROPERTY(bool suggesting READ suggesting NOTIFY suggestionsChanged)
    Q_PROPERTY(QString suggestError READ suggestError NOTIFY suggestionsChanged)
public:
    bool aiEnabled() const { return m_aiEnabled; }
    QString meaningState() const { return m_meaningState; }
    QString meaningError() const { return m_meaningError; }
    QVariantList meaningHits() const { return m_meaningHits; }
    QVariantMap aiAnswer() const;
    QString aiAnswerError() const;
    bool aiAsking() const { return m_asking; }
    QStringList suggestions() const { return m_suggestions; }
    bool suggesting() const { return m_suggesting; }
    QString suggestError() const { return m_suggestError; }
    Q_INVOKABLE void askAi();             // about the current search text
    Q_INVOKABLE void suggestReplies();    // for the open chat
    Q_INVOKABLE void clearSuggestions();
private:
    void initAi();                        // called once from the constructor
    void setAiEnabled(bool on);
    void updateMeaning();                 // the search text (or aiEnabled) changed
    void searchMeaning();
    void setMeaning(const QString &state, const QVariantList &hits = {}, const QString &error = {});
    QVariantMap hitRow(const QVariantMap &hit) const;
    bool m_aiEnabled = false;
    QTimer m_meaningTimer;
    QString m_meaningQuery;               // the search text meaningState / meaningHits belong to
    QString m_meaningState;
    QString m_meaningError;
    QVariantList m_meaningHits;
    struct MeaningCached { qint64 at; QVariantList hits; };
    QHash<QString, MeaningCached> m_meaningCache;  // kept 5 minutes, as the web app does
    QString m_askQuery;                   // the question the answer (or error) below is for
    QVariantMap m_askAnswer;
    QString m_askError;
    bool m_asking = false;
    QString m_suggestTid;                 // the chat the suggestions were asked for
    int m_suggestGen = 0;                 // bumps when they are dropped, so a late answer is ignored
    QStringList m_suggestions;
    bool m_suggesting = false;
    QString m_suggestError;

signals:
    void originalReady(qint64 id, const QUrl &url);
    void serverChanged();
    void signedInChanged();
    void onlineChanged();
    void busyChanged();
    void errorChanged();
    void filterChanged();
    void currentChanged();
    void olderChanged();
    void unreadTotalChanged();
    void archivedChanged();
    void aiUsageChanged();
    void windowActiveChanged();
    void showRequested(const QString &tid);
    void inboxChanged();
    void incoming(const QVariantMap &message);  // a new message from someone else
    void revealRequested(int row, qint64 id);
    void sendResult(const QString &tid, bool ok, const QString &error);
    void linkPreviewReady(qint64 messageId);
    void hubTimeZoneChanged();
    void scheduleResult(bool ok, const QString &error);
    void typingChanged();
    void recordingChanged();
    void filesChosen(const QList<QUrl> &files, int conversationId);
    // ---- new conversations (compose.cpp) ----
    void contactsReady(const QString &query, const QVariantList &matches);
    void addressChecked(const QString &address, const QVariantMap &services);  // empty map: couldn't be checked
    void composeResult(bool ok, const QString &tid, const QString &error);
    // ---- send approvals, status, filters (approvals.cpp) ----
    void approvalsChanged();
    void approvalsOpenChanged();
    void statusChanged();
    void inboxFilterChanged();
    // ---- AI features (ai.cpp) ----
    void aiEnabledChanged();
    void meaningChanged();
    void aiAnswerChanged();
    void suggestionsChanged();

private:
    Hub();
    using JsonCb = std::function<void(const QJsonDocument &)>;
    using FailCb = std::function<void(int status, const QString &error)>;
    QNetworkRequest request(const QString &path) const;
    QNetworkReply *call(const QByteArray &verb, const QString &path, const QByteArray &body = {});
    void handle(QNetworkReply *reply, JsonCb ok, FailCb fail = {});
    void setError(const QString &e);
    void setBusy(bool b);
    void setToken(const QString &t);
    void signedOut();
    static QString listTimeOf(const QVariant &iso);  // the inbox's time label for a hub timestamp

    void loadThreads();
    void applyThreads(const QList<QVariantMap> &rows, bool save);
    void rebuildThreadModel();
    QVariantMap decorateThread(QVariantMap t) const;
    void refreshCurrent();
    void refreshDetail();
    void refreshScheduled();
    void loadArchived();
    void tryReveal();
    void applyMessages();
    void markRead(const QString &tid);
    qint64 newestId() const;
    void moveToTop(const QString &tid, const QString &text);
    void search(const QString &q);
    void scheduleThreads(int ms);
    void sortThreads();
    void redecorateThreads();
    void uploadFile(const QString &path, int conversationId, const QString &caption, bool voice);
    void reportActivity();
    void loadDrafts();
    void loadReactions();
    void dropTyping(const QString &tid, const QString &who = {});

    void connectLive();
    void onLive(const QString &text);
    void notify(const QVariantMap &preview);

    void readConfig();
    void writeConfig();
    QString cacheFile(const QString &name) const;
    void saveThreadCache(const QString &tid);

    QString m_server;
    QString m_token;
    QString m_error;
    bool m_busy = false;
    bool m_online = false;
    bool m_windowActive = false;
    int m_unreadTotal = 0;
    bool m_showArchived = false;
    int m_archivedCount = 0;
    int m_archivedUnread = 0;
    QVariantMap m_aiUsage;
    QNetworkReply *m_aiUsageReply = nullptr;
    QList<QVariantMap> m_archivedThreads;  // only loaded while the archived list is showing
    QNetworkReply *m_archivedReply = nullptr;
    int m_writes = 0;  // sends still going out
    int m_islandClients = 0;

    QNetworkAccessManager m_nam;
    QWebSocket m_ws;
    QTimer m_reconnect;
    int m_backoff = 1000;
    QTimer m_threadsTimer;   // coalesces inbox refreshes
    QTimer m_messagesTimer;  // coalesces open-thread refreshes
    QTimer m_searchTimer;
    QTimer m_detailTimer;    // coalesces open-thread detail refreshes (pins)
    qint64 m_revealId = 0;
    QTimer m_clock;          // keeps "Yesterday" / weekday labels right
    QNetworkReply *m_threadsReply = nullptr;

    QList<QVariantMap> m_allThreads;
    JsonListModel m_threadModel;
    QString m_filter;
    JsonListModel m_resultModel;

    QString m_tid;
    QVariantMap m_detail;
    QList<QVariantMap> m_msgs;     // newest first, as the hub returned them
    QList<QVariantMap> m_pending;  // messages being sent, newest first
    JsonListModel m_messageModel;
    JsonListModel m_scheduledModel;
    QString m_hubZone;
    bool m_hasOlder = false;
    bool m_loadingOlder = false;
    int m_generation = 0;  // bumps when the open thread changes, so late replies are dropped

    QHash<QString, QList<std::function<void(QString, QString)>>> m_fetching;
    QHash<qint64, QSize> m_imageSizes;
    QHash<qint64, QVariantMap> m_links;
    QSet<qint64> m_linksAsked;

    QVariantMap m_reactionSets;  // network -> emoji the hub can send
    struct Typist { QString who; QString name; bool audio; qint64 until; };
    QHash<QString, QList<Typist>> m_typing;  // tid -> who is typing there
    QTimer m_typingSweep;
    QTimer m_activityTimer;     // repeats "this app is in use" for WhatsApp's online status
    QHash<QString, QString> m_drafts;
    QTimer m_draftsTimer;       // coalesces writes of drafts.json
    bool m_recording = false;
    int m_recordConv = 0;
    qint64 m_recordStart = 0;
    QString m_recordPath;
    QString linkImagePath(qint64 messageId, const QString &kind) const;
};
