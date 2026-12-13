-- When each device last got an alert and through which copy of its token, so the copies the relay holds of one
-- device's token alert it once per message. Both are SHA-256 hashes: the APNs token is never stored in clear.
CREATE TABLE sent (device TEXT PRIMARY KEY, copy TEXT NOT NULL, at INTEGER NOT NULL);
