-- Local, single-reviewer demonstration. Apply as service_desk_admin after 007.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE OR REPLACE VIEW service_desk.demo_review_queue WITH (security_barrier=true) AS
SELECT h.id AS review_id,r.request_id,r.subject,r.description,t.priority,h.assigned_team,
       array_to_string(h.review_reasons, ', ') AS reason, h.requested_at
FROM service_desk.human_reviews h
JOIN service_desk.support_requests r ON r.id=h.support_request_id
JOIN service_desk.support_tickets t ON t.support_request_id=r.id
WHERE r.request_id IN ('REQ-2026-0008','REQ-2026-0013')
AND h.review_status='PENDING' AND t.status='PENDING_HUMAN_REVIEW';
GRANT SELECT ON service_desk.demo_review_queue TO n8n_service_desk;

CREATE OR REPLACE FUNCTION service_desk.demo_review_decision(
 req text, rid uuid, action_name text, reviewer_note text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 target uuid; ticket uuid; ticket_state text; current_decision text;
 comment_text text:=btrim(coalesce(reviewer_note,''));
BEGIN
 IF req IS NULL OR req NOT IN ('REQ-2026-0008','REQ-2026-0013') OR
 action_name IS NULL OR action_name NOT IN ('PREVIEW','APPROVE','REJECT') THEN
 RAISE EXCEPTION 'Unsupported request or decision'; END IF;
 SELECT t.support_request_id,t.id,t.status INTO STRICT target,ticket,ticket_state
 FROM service_desk.support_tickets t JOIN service_desk.support_requests r ON r.id=t.support_request_id
 WHERE r.request_id=req FOR UPDATE OF t;
 SELECT h.review_status INTO STRICT current_decision FROM service_desk.human_reviews h
 WHERE h.support_request_id=target AND h.id=rid FOR UPDATE;
 IF current_decision <> 'PENDING' OR ticket_state <> 'PENDING_HUMAN_REVIEW' THEN
 RETURN jsonb_build_object('result','STALE_NO_CHANGE','request_id',req,'review_status',current_decision,'ticket_status',ticket_state);
 END IF;
 IF action_name='PREVIEW' THEN
 RETURN jsonb_build_object('result','PREVIEW_ONLY','request_id',req,'review_status',current_decision,'ticket_status',ticket_state);
 END IF;
 IF length(comment_text)>2000 OR length(regexp_replace(comment_text,'[[:space:]]','','g'))<10 THEN
 RAISE EXCEPTION 'Provide 10 non-whitespace characters minimum, 2000 characters maximum'; END IF;
 IF (SELECT count(*) FROM service_desk.human_reviews WHERE support_request_id=target AND review_status='PENDING')<>1 THEN
 RAISE EXCEPTION 'Multiple pending reviews require manual reconciliation'; END IF;
 current_decision:=CASE WHEN action_name='APPROVE' THEN 'APPROVED' ELSE 'REJECTED' END;
 ticket_state:=CASE WHEN action_name='APPROVE' THEN 'IN_PROGRESS' ELSE 'OPEN' END;
 UPDATE service_desk.human_reviews SET review_status=current_decision, reviewed_by='demo-reviewer',
 reviewed_at=clock_timestamp(),reviewer_comments=comment_text WHERE id=rid;
 UPDATE service_desk.support_tickets SET status=ticket_state WHERE id=ticket;
 RETURN jsonb_build_object('result','DECISION_SAVED','request_id',req,'review_id',rid,'review_status',current_decision,'ticket_status',ticket_state);
END $$;
REVOKE ALL ON FUNCTION service_desk.demo_review_decision(text,uuid,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION service_desk.demo_review_decision(text,uuid,text,text) TO n8n_service_desk;
SET LOCAL ROLE n8n_service_desk;
SELECT request_id, priority, assigned_team,reason FROM service_desk.demo_review_queue ORDER BY priority;
COMMIT;
