BEGIN;

CREATE EXTENSION IF NOT EXISTS vector;

CREATE SCHEMA IF NOT EXISTS service_desk
AUTHORIZATION service_desk_admin;

CREATE TABLE service_desk.support_requests (

    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    request_id VARCHAR(50) NOT NULL UNIQUE,

    employee_id VARCHAR(50),
    employee_name VARCHAR(150),
    employee_email VARCHAR(254),

    department VARCHAR(100),
    location VARCHAR(100),

    subject TEXT NOT NULL,
    description TEXT NOT NULL,

    request_channel VARCHAR(30) NOT NULL,

    affected_users INTEGER,

    received_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT chk_request_id
        CHECK (btrim(request_id) <> ''),

    CONSTRAINT chk_request_subject
        CHECK (btrim(subject) <> ''),

    CONSTRAINT chk_request_description
        CHECK (btrim(description) <> ''),

    CONSTRAINT chk_affected_users
        CHECK (affected_users >= 0),

    CONSTRAINT chk_request_channel
        CHECK (
            request_channel IN (
                'Email',
                'Portal',
                'API',
                'Manual'
            )
        )
);

CREATE INDEX idx_support_requests_received_at
ON service_desk.support_requests (received_at DESC);

COMMIT;
