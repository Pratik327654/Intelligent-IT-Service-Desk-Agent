BEGIN;
CREATE OR REPLACE VIEW service_desk.approved_demo_chunks
WITH (security_barrier=true) AS
SELECT d.source_ref,d.title,d.revision,c.chunk_index,c.content,c.embedding
FROM service_desk.knowledge_documents d
JOIN service_desk.knowledge_chunks c ON c.document_id=d.id
WHERE d.approved_for_use IS TRUE AND d.revision='demo-v1'
AND c.embedding_model='nomic-embed-text:v1.5'
AND vector_dims(c.embedding)=768 AND vector_norm(c.embedding)>0;
GRANT SELECT ON service_desk.approved_demo_chunks TO n8n_service_desk;
SET LOCAL ROLE n8n_service_desk;
SELECT count(DISTINCT source_ref) AS documents,count(*) AS chunks FROM service_desk.approved_demo_chunks;
COMMIT;