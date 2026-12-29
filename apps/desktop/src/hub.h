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
    // The view shows messages around an old one (a search result), with newer ones not loaded in between.
    Q_PROPERTY(bool detached READ detached NOTIFY detachedChanged)
    Q_PROPERTY(bool searchBusy READ searchBusy NOTIFY searchChanged)
    Q_PROPERTY(bool moreResults READ moreResults NOTIFY searchChanged)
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
    bool detached() const { return m_detached; }
    bool searchBusy() const { return m_searchBusy; }
    bool moreResults() const { return m_moreResults; }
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
    Q_INVOKABLE void loadNewer();   // while detached: the next page towards the newest message
    Q_INVOKABLE void showLatest();  // back from an old message to the newest page
    Q_INVOKABLE void loadMoreResults();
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
    Q_INVOKABLE QString linkHtml(const QString &text, bool whatsapp = false) const;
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

    // ---- ai.cpp ----
    Q_PROPERTY(bool aiOn READ aiOn NOTIFY aiUsageChanged)  // the hub's AI features are set up
    // Messages that match the search by meaning: [{ tid, title, time, text, messageId }], and how the search is going.
    Q_PROPERTY(QVariantList aiHits READ aiHits NOTIFY aiSearchChanged)
    Q_PROPERTY(bool aiSearching READ aiSearching NOTIFY aiSearchChanged)
    Q_PROPERTY(QString aiSearchError READ aiSearchError NOTIFY aiSearchChanged)
    // The answer to the search as a question: { text, model, error, sources: [{ n, ...as aiHits }] }, empty for none.
    Q_PROPERTY(QVariantMap aiAnswer READ aiAnswer NOTIFY aiAnswerChanged)
    Q_PROPERTY(bool aiAsking READ aiAsking NOTIFY aiAnswerChanged)
public:
    bool aiOn() const { return !m_aiUsage.isEmpty(); }
    QVariantList aiHits() const { return m_aiHits; }
    bool aiSearching() const { return m_aiSearching; }
    QString aiSearchError() const { return m_aiSearchError; }
    QVariantMap aiAnswer() const { return m_aiAnswer; }
    bool aiAsking() const { return m_aiAsking; }
    Q_INVOKABLE void askAi();  // answers what is in the search box
    // Three replies in my style for the open chat: suggestionsReady(). Nothing is sent.
    Q_INVOKABLE void suggestReplies();
private:
    void aiFilterChanged();    // the search box changed: old results go, new ones come after a pause in typing
    void aiSearch();
    QVariantMap aiHit(const QJsonObject &o) const;
    static QString shortTime(const QVariant &iso);
    QNetworkReply *callAi(const QByteArray &verb, const QString &path, const QByteArray &body = {});
    QVariantList m_aiHits;
    bool m_aiSearching = false;
    QString m_aiSearchError;
    QVariantMap m_aiAnswer;
    bool m_aiAsking = false;
    QTimer m_aiTimer;

    // ---- extras.cpp ----
    // Every message waiting to be sent, in all chats: [{ id, tid, title, text, service, status, error, sendMs }].
    Q_PROPERTY(QVariantList allScheduled READ allScheduled NOTIFY allScheduledChanged)
    // Messages that were unread when the open chat was opened: how many, and whether the first of them is loaded.
    Q_PROPERTY(int newCount READ newCount NOTIFY newChanged)
    Q_PROPERTY(int newRow READ newRow NOTIFY newChanged)  // row of the first new message, -1 while it isn't loaded
    // The window's size last time (and whether it was maximized), kept in the config.
    Q_PROPERTY(QSize windowSize READ windowSize CONSTANT)
    Q_PROPERTY(bool windowMaximized READ windowMaximized CONSTANT)
    // Enter sends the message (Shift+Enter for a new line); off: Enter makes a new line and Ctrl+Enter sends.
    Q_PROPERTY(bool enterSends READ enterSends WRITE setEnterSends NOTIFY enterSendsChanged)
public:
    QVariantList allScheduled() const { return m_allScheduled; }
    int newCount() const { return m_newCount; }
    int newRow() const { return m_newRow; }
    bool enterSends() const { return m_enterSends; }
    void setEnterSends(bool on);
    QSize windowSize() const { return m_windowSize; }
    bool windowMaximized() const { return m_windowMaximized; }
    Q_INVOKABLE void rememberWindow(int width, int height, bool maximized);
    Q_INVOKABLE void refreshAllScheduled();
    // Scroll to the first message that was new, loading older pages until it is there.
    Q_INVOKABLE void jumpToNew();
    // Mark a chat unread (in the hub only: the phone and WhatsApp aren't told) or read. The open chat closes first,
    // or it would be read again at once.
    Q_INVOKABLE void markUnread(const QString &tid);
    Q_INVOKABLE void markThreadRead(const QString &tid) { markRead(tid); }
    // Puts the last archived (or unarchived) chat back, with its pin.
    Q_INVOKABLE void undoArchive();
    // Photos, videos, links and files of a chat (kind: image, video, link, file), a page at a time: sharedReady().
    Q_INVOKABLE void loadShared(const QString &tid, const QString &kind, int offset);
    // Emoji picked lately, newest first, kept with the session's cache.
    Q_INVOKABLE QStringList recentEmoji();
    Q_INVOKABLE void noteEmoji(const QString &emoji);
    // The time zone of the person in a 1:1 chat (IANA name, "" clears it), kept in the hub for all their chats.
    // timeZoneSaved() reports the outcome.
    Q_INVOKABLE void setTimeZone(const QString &tid, const QString &zone);
    // The zones to choose from, from the hub: timeZonesReady() with [{ id, name, offset, search }].
    Q_INVOKABLE void loadTimeZones();
    // What time it is in a zone: { time: "3:41 AM", day: "" | "tomorrow" | "yesterday" | a weekday, full }. Empty for no zone.
    Q_INVOKABLE QVariantMap theirTime(const QString &zone) const;
    Q_INVOKABLE void copyWithNotice(const QString &text, const QString &notice) { copyText(text); emit this->notice(notice, false); }
private:
    void queueSend(const QString &tid, std::function<void()> job);  // one send at a time per chat, in order
    void sendDone(const QString &tid);
    void startUpload(const QString &tid, const QVariantMap &p);
    void setPendingState(const QString &tid, const QString &key, const QString &state);
    void stashPending();     // the open chat's unsent and unconfirmed messages, kept while another chat is open
    void loadOutbox();
    void saveOutbox() const;  // failed messages survive quitting
    void findNew();
    void resetNew(int count);
    QHash<QString, QList<QVariantMap>> m_stash;
    QHash<QString, QList<std::function<void()>>> m_sendQueue;
    QSet<QString> m_sendingIn;
    QVariantList m_allScheduled;
    int m_newCount = 0;
    int m_newRow = -1;
    qint64 m_newId = 0;
    bool m_newFresh = false;  // the newest page has come from the hub, so counting back from the end is right
    bool m_wantNew = false;
    bool m_enterSends = true;
    QSize m_windowSize{1000, 700};
    bool m_windowMaximized = false;
    void replyFromNotification(const QString &tid, const QString &text);
    QHash<QString, QString> m_notifyReplies;  // tid -> text on its way out, to keep it if it fails
    QHash<QString, qint64> m_notifiedAt;      // tid -> when its notification went up
    qint64 m_threadsAskedAt = 0;
    struct { QString tid; bool archived = false; bool pinned = false; } m_undo;
    QStringList m_recentEmoji;
    bool m_recentLoaded = false;

signals:
    void aiSearchChanged();
    void aiAnswerChanged();
    void suggestionsReady(const QString &tid, const QStringList &replies);  // empty when it did not work (see notice)
    void allScheduledChanged();
    void newChanged();
    void enterSendsChanged();
    void notice(const QString &text, bool canUndo);  // a short confirmation; canUndo: undoArchive() takes it back
    void sharedReady(const QString &tid, const QString &kind, int offset, const QVariantList &items, bool more, const QString &error);
    void timeZoneSaved(const QString &tid, bool ok);
    void timeZonesReady(const QVariantList &zones, const QString &error);
    void originalReady(qint64 id, const QUrl &url);
    void serverChanged();
    void signedInChanged();
    void onlineChanged();
    void busyChanged();
    void errorChanged();
    void filterChanged();
    void currentChanged();
    void olderChanged();
    void detachedChanged();
    void searchChanged();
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

    void loadThreads();
    void applyThreads(const QList<QVariantMap> &rows, bool save);
    void rebuildThreadModel();
    QVariantMap decorateThread(QVariantMap t) const;
    void refreshCurrent();
    void refreshDetail();
    void refreshScheduled();
    void loadArchived();
    void tryReveal();
    void loadAround(qint64 id);
    void refreshWindow();
    void setDetached(bool on);
    void applyMessages();
    void markRead(const QString &tid);
    qint64 newestId() const;
    void moveToTop(const QString &tid, const QString &text);
    void search(const QString &q, int offset = 0);
    void setSearchState(bool busy, bool more);
    void scheduleThreads(int ms);
    void sortThreads();
    void redecorateThreads();
    void uploadFile(const QString &path, int conversationId, const QString &caption, bool voice);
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
    QString m_threadView;  // the search and filters the thread list was last built for
    qint64 m_revealId = 0;
    qint64 m_anchorId = 0;            // while detached: the message the window was opened at, or the last one reacted to
    QList<QVariantMap> m_latest;      // while detached: the newest page, for going back at once
    bool m_detached = false;
    bool m_loadingAround = false;
    bool m_loadingNewer = false;
    bool m_searchBusy = false;
    bool m_moreResults = false;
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
    QHash<QString, QString> m_drafts;
    QTimer m_draftsTimer;       // coalesces writes of drafts.json
    bool m_recording = false;
    int m_recordConv = 0;
    qint64 m_recordStart = 0;
    QString m_recordPath;
    QString linkImagePath(qint64 messageId, const QString &kind) const;
};
