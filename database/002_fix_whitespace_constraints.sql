BEGIN;

ALTER TABLE service_desk.support_requests
    DROP CONSTRAINT chk_request_id,
    DROP CONSTRAINT chk_request_subject,
    DROP CONSTRAINT chk_request_description;

ALTER TABLE service_desk.support_requests

    ADD CONSTRAINT chk_request_id
        CHECK (request_id ~ '[^[:space:]]'),

    ADD CONSTRAINT chk_request_subject
        CHECK (subject ~ '[^[:space:]]'),

    ADD CONSTRAINT chk_request_description
        CHECK (description ~ '[^[:space:]]');

COMMIT;
