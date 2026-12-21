# Configuration notes

For a repeatable test of the fresh database and ingestion workflow, follow [isolated verification](isolated-verification.md).

## Check the public configuration

Use a separate checkout for a clean installation test. Keep the current database volume and private override unchanged. The example uses a fixed database container name and a separate named volume. Starting a second copy on the same Docker host can conflict with the running demo.

Inspect the example environment file first. In the separate checkout, create a private .env with POSTGRES_DB, POSTGRES_USER and a unique POSTGRES_PASSWORD. The recorded tests assume it_service_desk and service_desk_admin. Never commit private values.

```powershell
docker compose -f docker-compose.yml -f docker-compose.postgres.example.yml config --services
```

Expected services are n8n and postgres. This command checks configuration only.

## Dependencies to verify before activation

1. On a new dedicated database cluster follow the [role setup guide](service-role.md). Apply 001–004, then 004a, then 005–010. The approved retrieval view depends on the n8n_service_desk role. The final regression script is a snapshot test, not a migration.
2. Make Ollama reachable from n8n. The ingestion workflow uses host.docker.internal and nomic-embed-text:v1.5 for 768-dimensional vectors. Verify the classification model against the exported main workflow.
3. Import the six JSON files as inactive workflows. Reconnect PostgreSQL credentials, reviewer Basic Auth and Gmail SMTP locally. Configure the owner mailbox in the stage notification workflow. Reassign the runtime error workflow in the source workflow settings.
4. Inspect the demo articles before approving a revision. Ingestion stores drafts. Verify the retrieval view with the content check in the project README.
5. Keep scheduling off until the mailbox and queue have been reviewed. Use fictional example.com requesters. The error probe deliberately fails and should be unpublished after testing.

All six sanitized workflows passed the isolated round trip. The ingestion workflow also ran twice with replayed local embeddings. Check live connectivity and external delivery separately.
