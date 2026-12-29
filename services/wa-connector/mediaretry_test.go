package main

import (
	"errors"
	"fmt"
	"testing"
	"time"

	"go.mau.fi/whatsmeow"
	"go.mau.fi/whatsmeow/proto/waE2E"
	"go.mau.fi/whatsmeow/proto/waMmsRetry"
	"go.mau.fi/whatsmeow/types/events"
	"go.mau.fi/whatsmeow/util/gcmutil"
	"go.mau.fi/whatsmeow/util/hkdfutil"
	"google.golang.org/protobuf/proto"
)

// phoneAnswer builds the encrypted answer a phone sends.
func phoneAnswer(t *testing.T, id string, key []byte, n *waMmsRetry.MediaRetryNotification) *events.MediaRetry {
	t.Helper()
	plain, err := proto.Marshal(n)
	if err != nil {
		t.Fatal(err)
	}
	iv := make([]byte, 12)
	enc, err := gcmutil.Encrypt(hkdfutil.SHA256(key, nil, []byte("WhatsApp Media Retry Notification"), 32), iv, plain, []byte(id))
	if err != nil {
		t.Fatal(err)
	}
	return &events.MediaRetry{MessageID: id, Ciphertext: enc, IV: iv}
}

func TestNewLink(t *testing.T) {
	key := make([]byte, 32)
	path, err := newLink(phoneAnswer(t, "A1", key, &waMmsRetry.MediaRetryNotification{
		Result: waMmsRetry.MediaRetryNotification_SUCCESS.Enum(), DirectPath: proto.String("/v/new"),
	}), key)
	if err != nil || path != "/v/new" {
		t.Fatalf("got %q, %v", path, err)
	}
	_, err = newLink(phoneAnswer(t, "A1", key, &waMmsRetry.MediaRetryNotification{Result: waMmsRetry.MediaRetryNotification_NOT_FOUND.Enum()}), key)
	if !errors.Is(err, errNotOnPhone) {
		t.Fatalf("not found: got %v", err)
	}
	_, err = newLink(&events.MediaRetry{MessageID: "A1", Error: &events.MediaRetryError{Code: 2}}, key)
	if !errors.Is(err, errNotOnPhone) {
		t.Fatalf("error code 2: got %v", err)
	}
	_, err = newLink(phoneAnswer(t, "A1", key, &waMmsRetry.MediaRetryNotification{Result: waMmsRetry.MediaRetryNotification_GENERAL_ERROR.Enum()}), key)
	if err == nil || errors.Is(err, errNotOnPhone) {
		t.Fatalf("general error: got %v", err)
	}
}

func TestLinkExpired(t *testing.T) {
	if !linkExpired(whatsmeow.ErrMediaDownloadFailedWith410) || !linkExpired(fmt.Errorf("host: %w", whatsmeow.ErrMediaDownloadFailedWith404)) {
		t.Fatal("404 and 410 mean the link is dead")
	}
	if linkExpired(errors.New("connection reset")) || linkExpired(nil) {
		t.Fatal("other errors must not bother the phone")
	}
}

func TestPhoneAnswersReachTheRightWaiter(t *testing.T) {
	p := newPhoneMedia()
	a, ok := p.expect("A")
	if !ok {
		t.Fatal("first request refused")
	}
	if _, ok := p.expect("A"); ok {
		t.Fatal("the same file was asked for twice at once")
	}
	p.deliver(&events.MediaRetry{MessageID: "B"})
	if len(a) != 0 {
		t.Fatal("got another message's answer")
	}
	p.deliver(&events.MediaRetry{MessageID: "A"})
	p.deliver(&events.MediaRetry{MessageID: "A"}) // a repeated answer must not block
	if evt := <-a; evt.MessageID != "A" {
		t.Fatalf("got %s", evt.MessageID)
	}
	p.forget("A")
	if _, ok := p.expect("A"); !ok {
		t.Fatal("can't ask again after the first request ended")
	}
}

func TestBackgroundLimit(t *testing.T) {
	p := newPhoneMedia()
	now := time.Date(2026, 12, 28, 12, 0, 0, 0, time.UTC)
	for i := 0; i < backgroundPerDay; i++ {
		if !p.allowBackground(now) {
			t.Fatalf("refused request %d", i+1)
		}
	}
	if p.allowBackground(now) {
		t.Fatal("went past the day's limit")
	}
	if !p.allowBackground(now.Add(24 * time.Hour)) {
		t.Fatal("the limit didn't reset the next day")
	}
}

func TestSetDirectPath(t *testing.T) {
	m := &waE2E.Message{ImageMessage: &waE2E.ImageMessage{DirectPath: proto.String("/v/old"), Mimetype: proto.String("image/jpeg")}}
	dl, mime := downloadable(m)
	setDirectPath(m, "/v/new")
	if dl.GetDirectPath() != "/v/new" || mime != "image/jpeg" {
		t.Fatalf("got %s, %s", dl.GetDirectPath(), mime)
	}
}
