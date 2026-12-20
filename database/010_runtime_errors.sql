BEGIN;
CREATE TABLE IF NOT EXISTS service_desk.runtime_errors (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  event_key text NOT NULL UNIQUE,
  workflow_id text,
  workflow_name text NOT NULL,
  execution_id text,
  failed_node text,
  run_mode text,
  error_type text NOT NULL
);
REVOKE ALL ON service_desk.runtime_errors FROM PUBLIC;
GRANT INSERT(event_key,workflow_id,workflow_name,execution_id,failed_node,run_mode,error_type), SELECT(id)
ON service_desk.runtime_errors TO n8n_service_desk;
COMMIT;
