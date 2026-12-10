CREATE TABLE devices (
    token TEXT PRIMARY KEY,
    sandbox INTEGER NOT NULL,
    bucket INTEGER NOT NULL
);
CREATE INDEX devices_bucket ON devices (bucket);
