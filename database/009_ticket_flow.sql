-- Apply once after 008. Local single-reviewer demo. No historical backfill.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE TABLE service_desk.flow_start(started_at timestamptz NOT NULL DEFAULT clock_timestamp(),singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton));
INSERT INTO service_desk.flow_start DEFAULT VALUES;
CREATE TABLE service_desk.ticket_actions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),ticket_id uuid NOT NULL REFERENCES service_desk.support_tickets(id),
 action text NOT NULL CHECK(action IN ('APPROVE','REJECT','RESOLVE','CLOSE')),
 actor text NOT NULL DEFAULT 'demo-reviewer', note text NOT NULL CHECK(note ~ '[^[:space:]]'),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(), UNIQUE(ticket_id,action)
);
CREATE VIEW service_desk.live_demo_queue WITH (security_barrier=true) AS
SELECT t.id ticket_id,r.request_id,r.subject,r.description,t.priority,t.assigned_team,t.status,
 t.created_at,h.id review_id, h.review_status,
 CASE t.status WHEN 'PENDING_HUMAN_REVIEW' THEN 'REVIEW'
 WHEN 'IN_PROGRESS' THEN 'RESOLUTION' WHEN 'OPEN' THEN 'INVESTIGATION'
 WHEN 'RESOLVED' THEN 'CLOSURE' END AS stage,
 CASE WHEN t.status='PENDING_HUMAN_REVIEW' THEN array_to_string(h.review_reasons,', ')
 WHEN t.status='RESOLVED' THEN a.note
 WHEN h.reviewed_at IS NOT NULL THEN h.reviewer_comments ELSE o.answer END AS context
FROM service_desk.support_tickets t
JOIN service_desk.support_requests r ON r.id=t.support_request_id
JOIN service_desk.flow_start s ON t.created_at>=s.started_at
LEFT JOIN LATERAL (SELECT * FROM service_desk.human_reviews hr WHERE hr.support_request_id=r.id
 ORDER BY (hr.review_status='PENDING') DESC, hr.requested_at DESC,hr.id LIMIT 1) h ON true
LEFT JOIN service_desk.ticket_actions a ON a.ticket_id=t.id AND a.action='RESOLVE'
LEFT JOIN LATERAL (SELECT answer FROM service_desk.rag_outcomes ro WHERE ro.ticket_id=t.id
 AND ro.status='DRAFT_READY' ORDER BY ro.created_at DESC LIMIT 1) o ON true
WHERE lower(r.employee_email) LIKE '%@example.com' AND t.status IN ('PENDING_HUMAN_REVIEW','IN_PROGRESS','RESOLVED','OPEN')
AND ((t.status='PENDING_HUMAN_REVIEW' AND h.review_status='PENDING') OR
 (t.status<>'PENDING_HUMAN_REVIEW' AND h.review_status IS DISTINCT FROM 'PENDING'));
GRANT SELECT ON service_desk.live_demo_queue TO n8n_service_desk;

CREATE FUNCTION service_desk.act_demo_ticket(tid uuid,expected text,review_ref text,choice text,msg text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE q record; next_state text;
BEGIN
 PERFORM 1 FROM service_desk.support_tickets WHERE id=tid FOR UPDATE;
 SELECT * INTO q FROM service_desk.live_demo_queue WHERE ticket_id=tid;
 IF NOT FOUND OR expected IS DISTINCT FROM q.status OR review_ref IS DISTINCT FROM coalesce(q.review_id::text,'none')
 THEN RETURN jsonb_build_object('result','STALE_NO_CHANGE','ticket_status','Refresh the queue'); END IF;
 IF choice='PREVIEW' THEN RETURN jsonb_build_object('result','PREVIEW_ONLY','request_id',q.request_id,'ticket_status',q.status); END IF;
 IF msg IS NULL OR length(regexp_replace(msg,'[[:space:]]','','g'))<10 OR length(msg)>2000 THEN RAISE EXCEPTION 'Enter 10 nonblank characters or more (maximum 2000)'; END IF;
 IF q.stage='REVIEW' AND choice IN ('APPROVE','REJECT') THEN
   IF (SELECT count(*) FROM service_desk.human_reviews WHERE support_request_id=(SELECT support_request_id FROM service_desk.support_tickets WHERE id=tid) AND review_status='PENDING')<>1 THEN RAISE EXCEPTION 'Ambiguous pending reviews'; END IF;
   UPDATE service_desk.human_reviews SET review_status=CASE WHEN choice='APPROVE' THEN 'APPROVED' ELSE 'REJECTED' END,
    reviewed_by='demo-reviewer',reviewed_at=clock_timestamp(),reviewer_comments=msg WHERE id=q.review_id AND review_status='PENDING';
   IF NOT FOUND THEN RAISE EXCEPTION 'Review already changed'; END IF;
   next_state:=CASE WHEN choice='APPROVE' THEN 'IN_PROGRESS' ELSE 'OPEN' END;
 ELSIF q.stage IN ('INVESTIGATION','RESOLUTION') AND choice='RESOLVE' THEN
   next_state:='RESOLVED';
 ELSIF q.stage='CLOSURE' AND choice='CLOSE' THEN next_state:='CLOSED';
 ELSE RAISE EXCEPTION 'Action % not valid for %',choice,q.stage; END IF;
 INSERT INTO service_desk.ticket_actions(ticket_id,action,note) VALUES(tid,choice,msg);
 UPDATE service_desk.support_tickets SET status=next_state,resolved_at=CASE WHEN next_state='RESOLVED' THEN clock_timestamp() ELSE resolved_at END WHERE id=tid;
 RETURN jsonb_build_object('result','ACTION_SAVED','request_id',q.request_id,'ticket_status',next_state);
END $$;

-- One preview per ticket stage, only while that stage is still current.
CREATE FUNCTION service_desk.reserve_stage_mail() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE q record; nid uuid;
BEGIN
 SELECT v.* INTO q FROM service_desk.live_demo_queue v JOIN service_desk.support_tickets t ON t.id=v.ticket_id
 WHERE NOT EXISTS(SELECT 1 FROM service_desk.notification_logs n WHERE n.idempotency_key='local-stage:'||v.ticket_id::text||':'||v.stage)
 ORDER BY v.priority,v.created_at,v.ticket_id LIMIT 1 FOR UPDATE OF t SKIP LOCKED;
 IF NOT FOUND THEN RETURN jsonb_build_object('skip',true); END IF;
 IF NOT EXISTS(SELECT 1 FROM service_desk.live_demo_queue v WHERE v.ticket_id=q.ticket_id AND v.stage=q.stage) THEN RETURN jsonb_build_object('skip',true); END IF;
 INSERT INTO service_desk.notification_logs(ticket_id,channel,idempotency_key)
 VALUES(q.ticket_id,'Email','local-stage:'||q.ticket_id::text||':'||q.stage) ON CONFLICT DO NOTHING RETURNING id INTO nid;
 IF nid IS NULL THEN RETURN jsonb_build_object('skip',true); END IF;
 RETURN jsonb_build_object('log_id',nid,'request_id',q.request_id,'priority',q.priority,'team',q.assigned_team,'stage',q.stage,'body',coalesce(q.context,'Open the review form for details.'));
END $$;
CREATE FUNCTION service_desk.finish_stage_mail(nid uuid) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 UPDATE service_desk.notification_logs SET status='SENT',sent_at=clock_timestamp()
 WHERE id=nid AND status='PENDING' AND channel='Email' AND idempotency_key LIKE 'local-stage:%';
 IF NOT FOUND THEN RAISE EXCEPTION 'No matching pending stage notification'; END IF;
 RETURN 'SENT';
END $$;
REVOKE ALL ON FUNCTION service_desk.act_demo_ticket(uuid,text,text,text,text),service_desk.reserve_stage_mail(),service_desk.finish_stage_mail(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION service_desk.act_demo_ticket(uuid,text,text,text,text),service_desk.reserve_stage_mail(),service_desk.finish_stage_mail(uuid) TO n8n_service_desk;
SET LOCAL ROLE n8n_service_desk;
SELECT count(*) AS new_demo_tickets FROM service_desk.live_demo_queue;
COMMIT;
