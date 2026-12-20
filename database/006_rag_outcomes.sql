-- Apply once after 005 as service_desk_admin. No message delivery.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE TABLE service_desk.rag_outcomes (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 ticket_id uuid NOT NULL REFERENCES service_desk.support_tickets(id),
 ai_decision_id uuid NOT NULL UNIQUE REFERENCES service_desk.ai_decisions(id),
 review_id uuid UNIQUE REFERENCES service_desk.human_reviews(id),
 status text NOT NULL CHECK(status IN ('DRAFT_READY','REVIEW_REQUIRED')),
 answer text, reason text, citations jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(jsonb_typeof(citations)='array'),
 CHECK(CASE WHEN status='DRAFT_READY' THEN
   answer IS NOT NULL AND answer ~ '[^[:space:]]' AND reason IS NULL AND review_id IS NULL AND jsonb_array_length(citations)>0
 ELSE answer IS NULL AND reason IS NOT NULL AND reason ~ '[^[:space:]]' AND review_id IS NOT NULL AND citations='[]'::jsonb END)
);
CREATE FUNCTION service_desk.save_rag_outcome(req text,run_id text,result jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 t service_desk.support_tickets%ROWTYPE;
 d uuid; rev uuid; saved service_desk.rag_outcomes%ROWTYPE;
 state_name text:=result->>'status'; refs jsonb:=result->'citations';
 msg text:=result->>'answer'; why text:=result->>'reason';
 duplicate_run boolean; ref jsonb;
BEGIN
 SELECT st.* INTO STRICT t FROM service_desk.support_tickets st
 JOIN service_desk.support_requests r ON r.id=st.support_request_id
 WHERE r.request_id=req FOR UPDATE OF st;
 SELECT a.id INTO STRICT d FROM service_desk.ai_decisions a
 WHERE a.support_request_id=t.support_request_id AND a.execution_id=run_id
 AND EXISTS (SELECT 1 FROM service_desk.business_rule_audits b WHERE b.ai_decision_id=a.id)
 AND NOT EXISTS (SELECT 1 FROM service_desk.business_rule_audits b WHERE b.ai_decision_id=a.id AND (b.requires_human_review OR b.escalation_required));
 SELECT * INTO saved FROM service_desk.rag_outcomes WHERE ai_decision_id=d;
 duplicate_run:=FOUND;
 IF duplicate_run THEN
   IF (saved.status,saved.answer,saved.reason,saved.citations) IS DISTINCT FROM (state_name,msg,why,refs)
   THEN RAISE EXCEPTION 'Different result already stored for this decision'; END IF;
 ELSE
   IF t.status<>'READY_FOR_KNOWLEDGE_SEARCH' THEN RAISE EXCEPTION 'Ticket is not awaiting retrieval'; END IF;
   IF state_name='DRAFT_READY' THEN
     FOR ref IN SELECT jsonb_array_elements(refs) LOOP
       IF NOT EXISTS (SELECT FROM service_desk.approved_demo_chunks c WHERE
        c.source_ref=ref->>'source_ref' AND c.revision=ref->>'revision' AND c.chunk_index=(ref->>'chunk_index')::int AND c.title=ref->>'title')
       THEN RAISE EXCEPTION 'Unknown or unapproved citation'; END IF;
     END LOOP;
     t.status:='IN_PROGRESS';
   ELSIF state_name='REVIEW_REQUIRED' THEN
     INSERT INTO service_desk.human_reviews(support_request_id,execution_id,review_reasons,assigned_team)
     VALUES(t.support_request_id,run_id,ARRAY[why],t.assigned_team) RETURNING id INTO rev;
     t.status:='PENDING_HUMAN_REVIEW';
   ELSE RAISE EXCEPTION 'Unknown RAG status'; END IF;
   INSERT INTO service_desk.rag_outcomes(ticket_id,ai_decision_id,review_id,status,answer,reason,citations)
   VALUES(t.id,d,rev,state_name,msg,why,refs) RETURNING * INTO saved;
   UPDATE service_desk.support_tickets SET status=t.status WHERE id=t.id;
 END IF;
 RETURN jsonb_build_object('outcome_id',saved.id,'ticket_id',t.id,'ticket_status',t.status,'human_review_id',saved.review_id,'status',saved.status,'already_saved',duplicate_run);
END $$;
REVOKE ALL ON FUNCTION service_desk.save_rag_outcome(text,text,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION service_desk.save_rag_outcome(text,text,jsonb) TO n8n_service_desk;
COMMIT;
