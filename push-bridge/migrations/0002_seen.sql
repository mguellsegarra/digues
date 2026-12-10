-- UTC day number of the device's last /register; the cron forgets devices not seen for 30 days.
ALTER TABLE devices ADD COLUMN seen INTEGER NOT NULL DEFAULT 0;
UPDATE devices SET seen = CAST(strftime('%s', 'now') / 86400 AS INTEGER);
CREATE INDEX devices_seen ON devices (seen);
