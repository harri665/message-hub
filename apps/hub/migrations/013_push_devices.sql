-- Phones that get push notifications through Apple's push service (the iPhone app registers its device token after
-- sign-in). environment picks the APNs host: debug builds use the sandbox, TestFlight and App Store builds production.
-- A token Apple reports as gone is deleted; other failures are kept in last_error.
create table push_device (
  token text primary key,
  platform text not null default 'ios',
  environment text not null check (environment in ('sandbox', 'production')),
  bundle_id text,
  created_at timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  last_error text
);
