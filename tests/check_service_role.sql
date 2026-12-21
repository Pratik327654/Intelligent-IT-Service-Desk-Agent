-- Run as the application role only in the disposable test database after 010.
BEGIN;
SET LOCAL search_path=service_desk,public;
DO $check$
DECLARE tab text; req uuid; doc uuid; rec uuid;
BEGIN
 IF current_user <> 'n8n_service_desk' OR session_user <> current_user OR
 NOT EXISTS(SELECT FROM pg_roles WHERE rolname=current_user AND rolcanlogin AND NOT
 (rolsuper OR rolcreaterole OR rolcreatedb OR rolreplication OR rolbypassrls)) THEN
 RAISE EXCEPTION 'Unexpected application identity'; END IF;
 FOREACH tab IN ARRAY ARRAY['ai_decisions','business_rule_audits','support_tickets','failure_logs','human_reviews'] LOOP
 IF NOT has_table_privilege('service_desk.'||tab,'INSERT')
 OR NOT has_column_privilege('service_desk.'||tab,'id','SELECT')
 OR has_table_privilege('service_desk.'||tab,'SELECT') THEN
 RAISE EXCEPTION 'Unexpected ticket access on %',tab; END IF;
 END LOOP;
 FOREACH tab IN ARRAY ARRAY['support_requests','ai_decisions','business_rule_audits','support_tickets','failure_logs','human_reviews','knowledge_documents','knowledge_chunks','runtime_errors','ticket_actions','notification_logs','flow_start','rag_outcomes'] LOOP
 IF has_any_column_privilege('service_desk.'||tab,'UPDATE') OR has_table_privilege('service_desk.'||tab,'DELETE,TRUNCATE') THEN
 RAISE EXCEPTION 'Unexpected change access on %',tab; END IF;
 END LOOP;
 FOREACH tab IN ARRAY ARRAY['ticket_actions','notification_logs','flow_start','rag_outcomes'] LOOP
 IF has_any_column_privilege('service_desk.'||tab,'INSERT,SELECT') THEN RAISE EXCEPTION 'Direct internal access on %',tab; END IF;
 END LOOP;
 INSERT INTO support_requests(request_id,subject,description,request_channel,affected_users)
 VALUES(gen_random_uuid()::text,'ERP','Sample request for isolated verification','Email',1) RETURNING id INTO req;
 PERFORM id FROM support_requests WHERE id=req;
 IF NOT FOUND THEN RAISE EXCEPTION 'Request missing'; END IF;
 INSERT INTO knowledge_documents(source_ref,revision,title)
 VALUES('KB-TEST','demo-v1','Test article') ON CONFLICT(source_ref,revision) DO NOTHING RETURNING id INTO doc;
 INSERT INTO knowledge_chunks(document_id,chunk_index,content,embedding,embedding_model)
 VALUES(doc,0,'Synthetic test only',array_fill(0.01::real,ARRAY[768])::vector(768),'nomic-embed-text:v1.5');
 INSERT INTO runtime_errors(event_key,workflow_name,error_type)
 VALUES('isolated-test','Synthetic','SmokeTest') ON CONFLICT DO NOTHING RETURNING id INTO rec;
 IF req IS NULL OR doc IS NULL OR rec IS NULL THEN RAISE EXCEPTION 'Missing synthetic record'; END IF;
 BEGIN
 INSERT INTO knowledge_documents(source_ref,revision,title,approved_for_use) VALUES('DENY','test','Test',true);
 RAISE EXCEPTION 'Unexpected approval permission';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
 UPDATE support_tickets SET status='OPEN' WHERE false;
 RAISE EXCEPTION 'Unexpected direct ticket update';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM 1 FROM approved_demo_chunks;
 PERFORM 1 FROM demo_review_queue;
 PERFORM 1 FROM live_demo_queue;
END $check$;
ROLLBACK;
SELECT 'ACCESS_OK';
