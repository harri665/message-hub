-- The time zone someone lives in, as an IANA name (Europe/London), set by the user to see what time it is for them.
-- It belongs to the person, so it covers their iMessage, SMS and WhatsApp chats alike. Private to the hub.
alter table person add column time_zone text;
