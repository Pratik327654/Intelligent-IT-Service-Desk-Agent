-- Run after 006. Test-only claims for three known sample tickets.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE OR REPLACE FUNCTION service_desk.claim_demo_mail(req text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE payload jsonb; nid uuid;
BEGIN
 IF req IS NULL OR req NOT IN ('REQ-2026-0012','REQ-2026-0013','REQ-2026-0008')
 THEN RAISE EXCEPTION 'Use a supported demo request'; END IF;
 SELECT jsonb_build_object('request_id',req,'ticket',t.id,'priority',t.priority,
 'team',t.assigned_team,'state',t.status,'body',CASE WHEN t.status='IN_PROGRESS'
 THEN o.answer ELSE array_to_string(h.review_reasons,', ') END)
 INTO STRICT payload FROM service_desk.support_tickets t
 JOIN service_desk.support_requests r ON r.id=t.support_request_id
 LEFT JOIN service_desk.rag_outcomes o ON o.ticket_id=t.id AND o.status='DRAFT_READY'
 LEFT JOIN service_desk.human_reviews h ON h.support_request_id=r.id AND h.review_status='PENDING'
 WHERE r.request_id=req AND (
 (req='REQ-2026-0012' AND t.status='IN_PROGRESS' AND o.answer IS NOT NULL AND h.id IS NULL)
 OR (req IN ('REQ-2026-0008','REQ-2026-0013') AND t.status='PENDING_HUMAN_REVIEW' AND h.id IS NOT NULL))
 FOR UPDATE OF t;
 INSERT INTO service_desk.notification_logs(ticket_id,idempotency_key,channel)
 VALUES ((payload->>'ticket')::uuid,'gmail-self-v1:'||req,'Email')
 ON CONFLICT (idempotency_key) DO NOTHING RETURNING id INTO nid;
 IF nid IS NULL THEN RETURN jsonb_build_object('skip',true,'request_id',req); END IF;
 RETURN payload || jsonb_build_object('log_id',nid);
END $$;
CREATE OR REPLACE FUNCTION service_desk.confirm_demo_mail(nid uuid)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 UPDATE service_desk.notification_logs SET status='SENT',sent_at=now()
 WHERE id=nid AND channel='Email' AND status='PENDING' AND idempotency_key LIKE 'gmail-self-v1:%';
 IF NOT FOUND THEN RAISE EXCEPTION 'No matching pending demo notification'; END IF;
 RETURN 'SENT';
END $$;
REVOKE ALL ON FUNCTION service_desk.claim_demo_mail(text),service_desk.confirm_demo_mail(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION service_desk.claim_demo_mail(text),service_desk.confirm_demo_mail(uuid) TO n8n_service_desk;
COMMIT;
