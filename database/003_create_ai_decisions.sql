BEGIN;

CREATE TABLE service_desk.ai_decisions (

    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    support_request_id UUID NOT NULL,

    execution_id VARCHAR(100) NOT NULL,

    model_name VARCHAR(100) NOT NULL,

    prompt_version VARCHAR(30) NOT NULL,

    category VARCHAR(50) NOT NULL,

    ai_priority VARCHAR(2) NOT NULL,

    ai_priority_label VARCHAR(20) NOT NULL,

    issue_summary TEXT NOT NULL,

    business_impact TEXT NOT NULL,

    root_cause TEXT NOT NULL,

    recommended_actions JSONB NOT NULL,

    escalation_required BOOLEAN NOT NULL,

    assigned_team VARCHAR(100) NOT NULL,

    ai_priority_reason TEXT NOT NULL,

    inference_duration_ms BIGINT,

    input_tokens INTEGER,

    output_tokens INTEGER,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT fk_ai_decision_request
        FOREIGN KEY (support_request_id)
        REFERENCES service_desk.support_requests(id)
        ON DELETE RESTRICT,

    CONSTRAINT uq_ai_request_execution
        UNIQUE (support_request_id, execution_id),

    CONSTRAINT chk_ai_priority
        CHECK (ai_priority IN ('P1', 'P2', 'P3', 'P4')),

    CONSTRAINT chk_ai_priority_label
        CHECK (
            (ai_priority = 'P1' AND ai_priority_label = 'Critical')
            OR
            (ai_priority = 'P2' AND ai_priority_label = 'High')
            OR
            (ai_priority = 'P3' AND ai_priority_label = 'Medium')
            OR
            (ai_priority = 'P4' AND ai_priority_label = 'Low')
        ),

    CONSTRAINT chk_ai_category
        CHECK (
            category IN (
                'Hardware',
                'Software',
                'Network',
                'Infrastructure',
                'Application',
                'Account and Access',
                'Security',
                'Other'
            )
        ),

    CONSTRAINT chk_ai_assigned_team
        CHECK (
            assigned_team IN (
                'IT Helpdesk',
                'Network Operations',
                'Infrastructure Operations',
                'Application Support',
                'Information Security',
                'Identity and Access Management',
                'Hardware Support'
            )
        ),

    CONSTRAINT chk_ai_recommended_actions
        CHECK (
            CASE
                WHEN jsonb_typeof(recommended_actions) = 'array'
                THEN jsonb_array_length(recommended_actions) <= 3
                ELSE FALSE
            END
        ),

    CONSTRAINT chk_ai_required_text
        CHECK (
            execution_id ~ '[^[:space:]]'
            AND model_name ~ '[^[:space:]]'
            AND prompt_version ~ '[^[:space:]]'
            AND issue_summary ~ '[^[:space:]]'
            AND business_impact ~ '[^[:space:]]'
            AND root_cause ~ '[^[:space:]]'
            AND ai_priority_reason ~ '[^[:space:]]'
        ),

    CONSTRAINT chk_ai_inference_duration
        CHECK (inference_duration_ms >= 0),

    CONSTRAINT chk_ai_input_tokens
        CHECK (input_tokens >= 0),

    CONSTRAINT chk_ai_output_tokens
        CHECK (output_tokens >= 0)
);

CREATE INDEX idx_ai_decisions_created_at
ON service_desk.ai_decisions (created_at DESC);

COMMIT;
