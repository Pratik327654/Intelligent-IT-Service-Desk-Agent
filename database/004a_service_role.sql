-- Dedicated NEW demo cluster only, once after 004 and before 005.
-- The unconditional CREATE ROLE deliberately fails if the cluster already has this role.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE ROLE n8n_service_desk LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE
 NOREPLICATION NOBYPASSRLS PASSWORD NULL;
DO $grant$
BEGIN
 IF NOT has_database_privilege('n8n_service_desk',current_database(),'CONNECT') THEN
 EXECUTE format('GRANT CONNECT ON DATABASE %I TO n8n_service_desk',current_database());
 END IF;
END $grant$;
GRANT USAGE ON SCHEMA service_desk TO n8n_service_desk;
GRANT SELECT, INSERT ON service_desk.support_requests TO n8n_service_desk;
GRANT INSERT, SELECT (id) ON service_desk.ai_decisions, service_desk.business_rule_audits,
 service_desk.support_tickets, service_desk.failure_logs, service_desk.human_reviews TO n8n_service_desk;
GRANT INSERT (source_ref,revision,title), SELECT (id,source_ref,revision)
 ON service_desk.knowledge_documents TO n8n_service_desk;
GRANT INSERT (document_id,chunk_index,content,embedding,embedding_model)
 ON service_desk.knowledge_chunks TO n8n_service_desk;
-- Migrations 005-010 provide the remaining view, function and error-log privileges.
COMMIT;
