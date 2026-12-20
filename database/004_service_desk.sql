-- Service Desk | migration 004 | apply once after 001-003
-- Run with psql -v ON_ERROR_STOP=1. No passwords or external calls.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL search_path = service_desk, public;
DO $$
BEGIN
 IF current_schema() <> 'service_desk' OR NOT EXISTS
 (SELECT FROM pg_extension WHERE extname='vector') THEN
   RAISE EXCEPTION 'Expected service_desk schema and vector extension';
 END IF;
END $$;

-- 003 checks the array shape and length. Also check every element.
CREATE FUNCTION service_desk.valid_action_list(actions jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE STRICT AS $$
 SELECT CASE WHEN jsonb_typeof(actions)='array' THEN
  NOT EXISTS (SELECT FROM jsonb_array_elements(actions) AS t(value)
              WHERE jsonb_typeof(value) <> 'string'
                 OR (value #>> '{}') !~ '[^[:space:]]')
 ELSE false END
$$;
ALTER TABLE ai_decisions ADD CONSTRAINT chk_ai_action_items
 CHECK (service_desk.valid_action_list(recommended_actions));

CREATE TABLE business_rule_audits (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 ai_decision_id uuid NOT NULL REFERENCES ai_decisions(id) ON DELETE RESTRICT,
 rules_engine_version text NOT NULL CHECK (rules_engine_version ~ '[^[:space:]]'),
 final_priority text NOT NULL CHECK (final_priority IN ('P1','P2','P3','P4')),
 final_reason text NOT NULL CHECK (final_reason ~ '[^[:space:]]'),
 escalation_required boolean NOT NULL,
 requires_human_review boolean NOT NULL,
 rules_applied text[] NOT NULL DEFAULT '{}',
 review_reasons text[] NOT NULL DEFAULT '{}',
 processed_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(ai_decision_id,rules_engine_version),
 CHECK (final_priority NOT IN ('P1','P2') OR escalation_required),
 CHECK (NOT escalation_required OR requires_human_review)
);

CREATE TABLE support_tickets (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 support_request_id uuid NOT NULL UNIQUE REFERENCES support_requests(id) ON DELETE RESTRICT,
 external_ref text UNIQUE,
 assigned_team text NOT NULL CHECK (assigned_team ~ '[^[:space:]]'),
 priority text NOT NULL CHECK (priority IN ('P1','P2','P3','P4')),
 status text NOT NULL DEFAULT 'OPEN' CHECK (status IN
 ('OPEN','PENDING_HUMAN_REVIEW','READY_FOR_KNOWLEDGE_SEARCH','IN_PROGRESS','RESOLVED','CLOSED')),
 created_at timestamptz NOT NULL DEFAULT now(),
 due_at timestamptz,
 resolved_at timestamptz,
 CHECK ((status IN ('RESOLVED','CLOSED')) = (resolved_at IS NOT NULL)),
 CHECK (resolved_at IS NULL OR resolved_at >= created_at)
);
CREATE INDEX ticket_queue ON support_tickets(status,due_at);

CREATE TABLE failure_logs (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 support_request_id uuid NOT NULL REFERENCES support_requests(id) ON DELETE RESTRICT,
 execution_id text NOT NULL,
 failure_type text NOT NULL,
 validation_errors text[] NOT NULL CHECK (cardinality(validation_errors)>0),
 failed_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(support_request_id,execution_id,failure_type)
);

CREATE TABLE human_reviews (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 support_request_id uuid NOT NULL REFERENCES support_requests(id) ON DELETE RESTRICT,
 execution_id text NOT NULL,
 review_reasons text[] NOT NULL CHECK (cardinality(review_reasons)>0),
 assigned_team text NOT NULL,
 review_status text NOT NULL DEFAULT 'PENDING' CHECK (review_status IN ('PENDING','APPROVED','REJECTED')),
 requested_at timestamptz NOT NULL DEFAULT now(),
 reviewed_by text,
 reviewed_at timestamptz,
 reviewer_comments text,
 UNIQUE(support_request_id,execution_id),
 CHECK (CASE WHEN review_status='PENDING' THEN reviewed_by IS NULL AND reviewed_at IS NULL
 ELSE reviewed_by IS NOT NULL AND reviewed_by ~ '[^[:space:]]'
 AND reviewed_at IS NOT NULL AND reviewed_at >= requested_at END)
);
CREATE INDEX pending_reviews ON human_reviews(requested_at) WHERE review_status='PENDING';

CREATE TABLE knowledge_documents (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 source_ref text NOT NULL CHECK (source_ref ~ '[^[:space:]]'),
 revision text NOT NULL,
 title text NOT NULL,
 approved_for_use boolean NOT NULL DEFAULT false,
 created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(source_ref,revision)
);
CREATE TABLE knowledge_chunks (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 document_id uuid NOT NULL REFERENCES knowledge_documents(id) ON DELETE RESTRICT,
 chunk_index integer NOT NULL CHECK (chunk_index>=0),
 content text NOT NULL CHECK (content ~ '[^[:space:]]'),
 embedding vector,
 embedding_model text,
 CHECK ((embedding IS NULL) = (embedding_model IS NULL)),
 UNIQUE(document_id,chunk_index)
);

CREATE TABLE notification_logs (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 ticket_id uuid NOT NULL REFERENCES support_tickets(id) ON DELETE RESTRICT,
 idempotency_key text NOT NULL UNIQUE CHECK (idempotency_key ~ '[^[:space:]]'),
 channel text NOT NULL CHECK (channel IN ('Email','Slack','Teams')),
 status text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING','SENT','FAILED')),
 created_at timestamptz NOT NULL DEFAULT now(),
 sent_at timestamptz,
 CHECK ((status='SENT') = (sent_at IS NOT NULL))
);
CREATE INDEX ticket_notifications ON notification_logs(ticket_id);

-- The original AI result stays immutable from the workflow's perspective.
CREATE VIEW decision_history AS
 SELECT r.request_id,d.execution_id,d.ai_priority,a.final_priority,
 d.ai_priority<>a.final_priority AS priority_overridden,
 d.escalation_required<>a.escalation_required AS escalation_overridden,
 d.ai_priority_reason,a.final_reason,a.rules_engine_version,a.processed_at
 FROM support_requests r JOIN ai_decisions d ON d.support_request_id=r.id
 JOIN business_rule_audits a ON a.ai_decision_id=d.id;

-- Roll back only test fixtures on success. A failed assertion aborts migration.
SAVEPOINT fixtures;
DO $test$
DECLARE
 r uuid; d uuid; t uuid; doc uuid; test record; actual text;
 key_text text := gen_random_uuid()::text;
BEGIN
 INSERT INTO support_requests(request_id,subject,description,request_channel,affected_users)
 VALUES(key_text,'ERP','Finance cannot access ERP','Email',50) RETURNING id INTO r;
 INSERT INTO ai_decisions(support_request_id,execution_id,model_name,prompt_version,category,
 ai_priority,ai_priority_label,issue_summary,business_impact,root_cause,recommended_actions,
 escalation_required,assigned_team,ai_priority_reason)
 VALUES(r,'A','qwen3:4b','1','Application','P3','Medium','ERP unavailable','50 affected',
 'Unknown','["Check service"]',false,'Application Support','Initial estimate') RETURNING id INTO d;
 FOR test IN SELECT * FROM (VALUES
 ('008','UPDATE ai_decisions SET support_request_id=gen_random_uuid() WHERE id=$1','23503','fk_ai_decision_request'),
 ('009','INSERT INTO ai_decisions SELECT (jsonb_populate_record(NULL::ai_decisions,to_jsonb(x) - ''id'' || jsonb_build_object(''id'',gen_random_uuid()))).* FROM ai_decisions x WHERE id=$1','23505','uq_ai_request_execution'),
 ('010','UPDATE ai_decisions SET ai_priority_label=''Low'' WHERE id=$1','23514','chk_ai_priority_label'),
 ('011a','UPDATE ai_decisions SET recommended_actions=''{}'' WHERE id=$1','23514',NULL),
 ('011b','UPDATE ai_decisions SET recommended_actions=''["a","b","c","d"]'' WHERE id=$1','23514','chk_ai_recommended_actions'),
 ('011c','UPDATE ai_decisions SET recommended_actions=''[42]'' WHERE id=$1','23514','chk_ai_action_items'),
 ('011d','UPDATE ai_decisions SET recommended_actions=''[" "]'' WHERE id=$1','23514','chk_ai_action_items'),
 ('012a','UPDATE ai_decisions SET inference_duration_ms=-1 WHERE id=$1','23514','chk_ai_inference_duration'),
 ('012b','UPDATE ai_decisions SET input_tokens=-1 WHERE id=$1','23514','chk_ai_input_tokens'),
 ('012c','UPDATE ai_decisions SET output_tokens=-1 WHERE id=$1','23514','chk_ai_output_tokens'),
 ('013','DELETE FROM support_requests WHERE id=$2','23503','fk_ai_decision_request')
 ) AS v(label,statement_text,expected,rule_name)
 LOOP
   BEGIN
    EXECUTE test.statement_text USING d,r;
    RAISE EXCEPTION 'DB-TC-% failed: invalid operation accepted',test.label;
   EXCEPTION WHEN integrity_constraint_violation THEN
    GET STACKED DIAGNOSTICS actual = CONSTRAINT_NAME;
    IF SQLSTATE <> test.expected OR (test.rule_name IS NOT NULL AND actual IS DISTINCT FROM test.rule_name)
    THEN RAISE; END IF;
    RAISE NOTICE 'PASS DB-TC-% (%)',test.label,actual;
   END;
 END LOOP;
 INSERT INTO business_rule_audits(ai_decision_id,rules_engine_version,final_priority,final_reason,
 escalation_required,requires_human_review,rules_applied)
 VALUES(d,'1','P2','Multiple users blocked',true,true,ARRAY['BR-001']);
 IF NOT EXISTS(SELECT FROM decision_history WHERE request_id=key_text AND priority_overridden AND escalation_overridden)
 THEN RAISE EXCEPTION 'Audit mismatch'; END IF;
 INSERT INTO support_tickets(support_request_id,assigned_team,priority,status)
 VALUES(r,'Application Support','P2','PENDING_HUMAN_REVIEW') RETURNING id INTO t;
 INSERT INTO human_reviews(support_request_id,execution_id,review_reasons,assigned_team)
 VALUES(r,'A',ARRAY['P2 escalation'],'Application Support');
 INSERT INTO failure_logs(support_request_id,execution_id,failure_type,validation_errors)
 VALUES(r,'B','AI_RESPONSE_VALIDATION_FAILED',ARRAY['Invalid JSON']);
 INSERT INTO notification_logs(ticket_id,idempotency_key,channel) VALUES(t,key_text,'Email');
 INSERT INTO knowledge_documents(source_ref,revision,title) VALUES(key_text,'1','Synthetic guide')
 RETURNING id INTO doc;
 INSERT INTO knowledge_chunks(document_id,chunk_index,content,embedding,embedding_model)
 VALUES(doc,0,'Test only','[1,2,3]','synthetic');
 RAISE NOTICE 'PASS: seven table inserts and decision history';
END $test$;
ROLLBACK TO SAVEPOINT fixtures;
RELEASE SAVEPOINT fixtures;
COMMIT;
SELECT count(*) AS expected_nine_tables FROM information_schema.tables
 WHERE table_schema='service_desk' AND table_type='BASE TABLE';
