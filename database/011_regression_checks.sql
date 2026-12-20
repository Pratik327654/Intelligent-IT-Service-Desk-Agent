-- Step 127. Snapshot of demo tickets immediately after the first scheduled review mail.
BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY;
SET LOCAL search_path = pg_catalog, service_desk, public;
SET LOCAL statement_timeout = '15s';
WITH expected(n,state,decision,actions,stages) AS (VALUES
 (14,'CLOSED','APPROVED','APPROVE,RESOLVE,CLOSE','CLOSURE,RESOLUTION,REVIEW'),
 (15,'OPEN','REJECTED','REJECT','INVESTIGATION,REVIEW'),
 (16,'PENDING_HUMAN_REVIEW','PENDING','','REVIEW')
), actual AS (
 SELECT e.*,r.id rid,t.id tid,t.status,t.priority,t.resolved_at,t.assigned_team,
 (SELECT string_agg(a.action,',' ORDER BY a.recorded_at) FROM ticket_actions a
 WHERE a.ticket_id=t.id AND a.actor='demo-reviewer' AND length(trim(a.note))>0) history,
 (SELECT string_agg(split_part(l.idempotency_key,':',3),',' ORDER BY split_part(l.idempotency_key,':',3) COLLATE "C")
 FROM notification_logs l WHERE l.ticket_id=t.id AND l.idempotency_key LIKE 'local-stage:'||t.id::text||':%'
 AND l.channel='Email' AND l.status='SENT' AND l.sent_at IS NOT NULL) sent
 FROM expected e LEFT JOIN support_requests r ON r.request_id='REQ-2026-00'||e.n
 LEFT JOIN support_tickets t ON t.support_request_id=r.id
), checks AS (
 SELECT '00'||n||' / '||c.label test,c.ok FROM actual x CROSS JOIN LATERAL (VALUES
 ('ticket',tid IS NOT NULL AND status=state AND priority='P4' AND (resolved_at IS NOT NULL)=(n=14)),
 ('AI and rules',EXISTS(SELECT 1 FROM ai_decisions d JOIN business_rule_audits b ON b.ai_decision_id=d.id
 JOIN rag_outcomes o ON o.ai_decision_id=d.id AND o.ticket_id=x.tid
 WHERE d.support_request_id=x.rid AND b.final_priority=x.priority AND length(trim(d.category))>0
 AND (x.n<>16 OR (d.category='Account and Access' AND x.assigned_team='Identity and Access Management')))),
 ('RAG and review',EXISTS(SELECT 1 FROM rag_outcomes o JOIN human_reviews h ON h.id=o.review_id
 WHERE o.ticket_id=x.tid AND h.support_request_id=x.rid AND o.status='REVIEW_REQUIRED'
 AND o.reason='INSUFFICIENT_EVIDENCE' AND o.answer IS NULL AND o.citations='[]'::jsonb
 AND h.review_status=x.decision AND CASE WHEN x.n=16 THEN h.reviewed_at IS NULL AND h.reviewed_by IS NULL
 ELSE h.reviewed_at IS NOT NULL AND h.reviewed_by='demo-reviewer' AND length(trim(h.reviewer_comments))>0 END)),
 ('audit sequence',tid IS NOT NULL AND coalesce(history,'')=actions),
 ('sent stages',sent=stages),
 ('queue',tid IS NOT NULL AND CASE WHEN n=14 THEN NOT EXISTS(SELECT FROM live_demo_queue WHERE ticket_id=x.tid)
 ELSE EXISTS(SELECT FROM live_demo_queue WHERE ticket_id=x.tid AND stage=CASE x.n WHEN 15 THEN 'INVESTIGATION' ELSE 'REVIEW' END) END)
 ) c(label,ok)
 UNION ALL SELECT '0012 / cited draft',EXISTS(SELECT FROM support_requests r JOIN support_tickets t ON t.support_request_id=r.id
 JOIN rag_outcomes o ON o.ticket_id=t.id WHERE r.request_id='REQ-2026-0012' AND o.status='DRAFT_READY'
 AND length(trim(o.answer))>0 AND o.citations @> '[{"source_ref":"KB-003"}]'::jsonb)
 UNION ALL SELECT 'KB / approved embeddings',count(DISTINCT d.id)>=10 AND count(*)>=20
 FROM knowledge_documents d JOIN knowledge_chunks k ON k.document_id=d.id
 WHERE d.approved_for_use AND vector_dims(k.embedding)=768
 UNION ALL SELECT 'Mail / unique keys',count(*)=count(DISTINCT idempotency_key) FROM notification_logs WHERE idempotency_key LIKE 'local-stage:%'
 UNION ALL SELECT 'Mail / no incomplete stages',NOT EXISTS(SELECT FROM notification_logs WHERE idempotency_key LIKE 'local-stage:%' AND (status<>'SENT' OR sent_at IS NULL))
 UNION ALL SELECT 'Runtime / webhook probe',EXISTS(SELECT FROM runtime_errors WHERE workflow_name='IT-Error-Probe' AND run_mode='webhook' AND failed_node='Controlled failure')
 UNION ALL SELECT 'Runtime / other automatic errors',NOT EXISTS(SELECT FROM runtime_errors WHERE run_mode IS DISTINCT FROM 'manual'
 AND NOT (workflow_name='IT-Error-Probe' AND failed_node IS NOT DISTINCT FROM 'Controlled failure'))
 UNION ALL SELECT 'Validation / 0014-0016 failures',NOT EXISTS(SELECT FROM failure_logs WHERE support_request_id IN (SELECT rid FROM actual))
)
SELECT test,CASE WHEN ok THEN 'PASS' ELSE 'CHECK' END AS result,
 count(*) FILTER (WHERE ok IS NOT TRUE) OVER () AS total_to_check FROM checks ORDER BY test;
ROLLBACK;
