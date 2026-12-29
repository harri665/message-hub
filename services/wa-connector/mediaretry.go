package main

// Media that WhatsApp's servers no longer have. WhatsApp deletes a file from its servers after a few weeks, so the
// download link in an older message is dead. The phone usually still has the file: like WhatsApp's own apps, we ask it
// to upload the file again, and it answers with a new link.

import (
	"context"
	"errors"
	"sync"
	"time"

	"go.mau.fi/whatsmeow"
	"go.mau.fi/whatsmeow/proto/waE2E"
	"go.mau.fi/whatsmeow/proto/waMmsRetry"
	"go.mau.fi/whatsmeow/types"
	"go.mau.fi/whatsmeow/types/events"
	"google.golang.org/protobuf/proto"
)

const (
	// How long to wait for the phone to upload a file again. It answers in a few seconds when it is online.
	phoneTimeout = 25 * time.Second
	// How many files the phone is asked for at once, so opening an old chat doesn't flood it.
	phoneConcurrency = 3
	// How many files a day background work (photo descriptions) may ask for: each one uses the phone's data and battery.
	backgroundPerDay = 200
)

var (
	errNotOnPhone    = errors.New("This file is no longer on WhatsApp's servers or on your phone.")
	errPhoneNoAnswer = errors.New("This file is no longer on WhatsApp's servers, and your phone didn't answer. Check that it is online, then try again.")
	errDailyLimit    = errors.New("the day's limit for asking the phone for old files is reached")
)

// phoneMedia keeps track of the files the phone has been asked for.
type phoneMedia struct {
	slots chan struct{}

	mu      sync.Mutex
	waiting map[types.MessageID]chan *events.MediaRetry
	day     string
	used    int
}

func newPhoneMedia() *phoneMedia {
	return &phoneMedia{slots: make(chan struct{}, phoneConcurrency), waiting: map[types.MessageID]chan *events.MediaRetry{}}
}

// allowBackground counts one background request against the day's limit, and says whether it may go ahead.
func (p *phoneMedia) allowBackground(now time.Time) bool {
	p.mu.Lock()
	defer p.mu.Unlock()
	if day := now.UTC().Format(time.DateOnly); day != p.day {
		p.day, p.used = day, 0
	}
	if p.used >= backgroundPerDay {
		return false
	}
	p.used++
	return true
}

// expect registers interest in the phone's answer about a message. ok is false when someone is already waiting for it.
func (p *phoneMedia) expect(id types.MessageID) (answer chan *events.MediaRetry, ok bool) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if _, busy := p.waiting[id]; busy {
		return nil, false
	}
	answer = make(chan *events.MediaRetry, 1)
	p.waiting[id] = answer
	return answer, true
}

func (p *phoneMedia) forget(id types.MessageID) {
	p.mu.Lock()
	defer p.mu.Unlock()
	delete(p.waiting, id)
}

// deliver hands the phone's answer to whoever is waiting for it. It never blocks the event handler.
func (p *phoneMedia) deliver(evt *events.MediaRetry) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if answer, ok := p.waiting[evt.MessageID]; ok {
		select {
		case answer <- evt:
		default:
		}
	}
}

// linkExpired reports whether a download failed because WhatsApp's servers no longer have the file.
func linkExpired(err error) bool {
	return errors.Is(err, whatsmeow.ErrMediaDownloadFailedWith403) ||
		errors.Is(err, whatsmeow.ErrMediaDownloadFailedWith404) ||
		errors.Is(err, whatsmeow.ErrMediaDownloadFailedWith410)
}

// downloadable returns the part of a message that can be downloaded, with its type, or nil.
func downloadable(m *waE2E.Message) (whatsmeow.DownloadableMessage, string) {
	switch {
	case m.GetImageMessage() != nil:
		return m.GetImageMessage(), m.GetImageMessage().GetMimetype()
	case m.GetVideoMessage() != nil:
		return m.GetVideoMessage(), m.GetVideoMessage().GetMimetype()
	case m.GetAudioMessage() != nil:
		return m.GetAudioMessage(), m.GetAudioMessage().GetMimetype()
	case m.GetDocumentMessage() != nil:
		return m.GetDocumentMessage(), m.GetDocumentMessage().GetMimetype()
	case m.GetStickerMessage() != nil:
		return m.GetStickerMessage(), m.GetStickerMessage().GetMimetype()
	}
	return nil, ""
}

// setDirectPath points a message's media at a new link.
func setDirectPath(m *waE2E.Message, path string) {
	switch {
	case m.GetImageMessage() != nil:
		m.GetImageMessage().DirectPath = proto.String(path)
	case m.GetVideoMessage() != nil:
		m.GetVideoMessage().DirectPath = proto.String(path)
	case m.GetAudioMessage() != nil:
		m.GetAudioMessage().DirectPath = proto.String(path)
	case m.GetDocumentMessage() != nil:
		m.GetDocumentMessage().DirectPath = proto.String(path)
	case m.GetStickerMessage() != nil:
		m.GetStickerMessage().DirectPath = proto.String(path)
	}
}

// downloadFromPhone asks the phone to upload a message's file again, downloads it and remembers the new link.
func (a *App) downloadFromPhone(ctx context.Context, m *waE2E.Message, chat, id, sender string, fromMe, background bool) ([]byte, error) {
	dl, _ := downloadable(m)
	if dl == nil || len(dl.GetMediaKey()) == 0 {
		return nil, errNotOnPhone
	}
	infos, err := a.phoneKeys(ctx, chat, id, sender, fromMe)
	if err != nil {
		return nil, err
	}
	select {
	case a.phone.slots <- struct{}{}:
		defer func() { <-a.phone.slots }()
	case <-ctx.Done():
		return nil, ctx.Err()
	}
	if background && !a.phone.allowBackground(time.Now()) {
		return nil, errDailyLimit
	}
	for _, info := range infos {
		path, err := a.askPhone(ctx, info, dl.GetMediaKey())
		if errors.Is(err, errNotOnPhone) {
			continue // the phone may know the message under the other kind of address
		}
		if err != nil {
			return nil, err
		}
		setDirectPath(m, path)
		data, err := a.cli.Download(ctx, dl)
		if err != nil {
			return nil, err
		}
		if raw, err := proto.Marshal(m); err == nil {
			if _, err := a.db.ExecContext(ctx, `update wa_media set message = $3 where chat = $1 and id = $2`, chat, id, raw); err != nil {
				a.log.Warnf("store new media link: %v", err)
			}
		}
		return data, nil
	}
	return nil, errNotOnPhone
}

// askPhone asks for one file and waits for its new link.
func (a *App) askPhone(ctx context.Context, info types.MessageInfo, mediaKey []byte) (string, error) {
	answer, ok := a.phone.expect(info.ID)
	if !ok {
		return "", errors.New("already asking the phone for this file")
	}
	defer a.phone.forget(info.ID)
	if err := a.cli.SendMediaRetryReceipt(ctx, &info, mediaKey); err != nil {
		return "", err
	}
	timeout := time.NewTimer(phoneTimeout)
	defer timeout.Stop()
	select {
	case evt := <-answer:
		return newLink(evt, mediaKey)
	case <-timeout.C:
		return "", errPhoneNoAnswer
	case <-ctx.Done():
		return "", ctx.Err()
	}
}

// newLink reads the phone's answer.
func newLink(evt *events.MediaRetry, mediaKey []byte) (string, error) {
	res, err := whatsmeow.DecryptMediaRetryNotification(evt, mediaKey)
	if errors.Is(err, whatsmeow.ErrMediaNotAvailableOnPhone) {
		return "", errNotOnPhone
	}
	if err != nil {
		return "", err
	}
	switch {
	case res.GetResult() == waMmsRetry.MediaRetryNotification_NOT_FOUND:
		return "", errNotOnPhone
	case res.GetResult() != waMmsRetry.MediaRetryNotification_SUCCESS || res.GetDirectPath() == "":
		return "", errors.New("the phone could not upload the file again: " + res.GetResult().String())
	}
	return res.GetDirectPath(), nil
}

// phoneKeys lists the ways the phone may have filed a message, likeliest first. WhatsApp is moving from phone numbers
// to hidden ids (LIDs): groups mostly use LIDs by now, one-to-one chats may use either.
func (a *App) phoneKeys(ctx context.Context, chat, id, sender string, fromMe bool) ([]types.MessageInfo, error) {
	chatJID, err := types.ParseJID(chat)
	if err != nil {
		return nil, err
	}
	make1 := func(c, s types.JID) types.MessageInfo {
		isGroup := c.Server == types.GroupServer
		return types.MessageInfo{ID: id, MessageSource: types.MessageSource{Chat: c, Sender: s, IsFromMe: fromMe, IsGroup: isGroup}}
	}
	if chatJID.Server != types.GroupServer {
		pn, lid := a.bothAddresses(ctx, chatJID)
		return keysFor([]types.JID{pn, lid}, func(j types.JID) types.MessageInfo { return make1(j, types.EmptyJID) }), nil
	}
	var pn, lid types.JID
	if fromMe {
		if a.cli.Store.ID != nil {
			pn = a.cli.Store.ID.ToNonAD()
		}
		lid = a.cli.Store.LID.ToNonAD()
	} else {
		from, err := jidFromAddress(sender)
		if err != nil {
			return nil, err
		}
		pn, lid = a.bothAddresses(ctx, from)
	}
	return keysFor([]types.JID{lid, pn}, func(j types.JID) types.MessageInfo { return make1(chatJID, j) }), nil
}

func keysFor(jids []types.JID, key func(types.JID) types.MessageInfo) []types.MessageInfo {
	var out []types.MessageInfo
	for _, j := range jids {
		if !j.IsEmpty() {
			out = append(out, key(j))
		}
	}
	return out
}

// bothAddresses returns a person's phone-number JID and hidden id; one of them is empty when it isn't known.
func (a *App) bothAddresses(ctx context.Context, j types.JID) (pn, lid types.JID) {
	j = j.ToNonAD()
	if j.Server == types.HiddenUserServer {
		pn, _ = a.cli.Store.LIDs.GetPNForLID(ctx, j)
		return pn.ToNonAD(), j
	}
	lid, _ = a.cli.Store.LIDs.GetLIDForPN(ctx, j)
	return j, lid.ToNonAD()
}
