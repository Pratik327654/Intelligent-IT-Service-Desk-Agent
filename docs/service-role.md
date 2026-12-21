# Fresh installation of the demo database role

The existing local demo already has a working role. Do not run these migrations there.

## Disposable verification

From the original project root with Git history, Python 3.8+ and Docker Desktop in Linux mode, run:

```powershell
python .\tests\verify_fresh_role.py
```

See [the verification guide](isolated-verification.md) for the n8n image, local Ollama model and scope. The database phase uses the local pgvector/pgvector:1.0.0-pg17 image, migrations 001–010 from commit 4356a90 and the adjacent 004a and test SQL files. The container uses network isolation, local loopback and no host mounts or published ports. The script generates temporary passwords, verifies login and rejects an incorrect password. It removes its own container and anonymous volume on normal exit or a handled test failure. The wrong-password test intentionally produces one authentication failure in that temporary database.

## New dedicated cluster only

1. Set up the project database with an administrative role and pgvector. Run 001 through 004 in order with psql ON_ERROR_STOP enabled.
2. Apply database/004a_service_role.sql once before 005. It creates a cluster-wide role with no initial password and stops if that role already exists.
3. Apply 005 through 010. These grant access to views, selected functions and error logging. The snapshot regression suite 011 requires historical demo data.
4. In an interactive administrator psql session on the new cluster, run `\password n8n_service_desk` to set a unique password. Save it in n8n credentials. Keep credentials out of source control.
5. Use n8n_service_desk for the service desk PostgreSQL nodes. Use the existing administrator only for setup and maintenance.

The access profile follows the observed local grants. It allows reading all support requests, including requester information, so use only synthetic demo data. It does not establish a minimum permission set for production. The fixture exercises selected table operations and blocks explicit knowledge approval and direct ticket updates. The separate n8n phase exercises ingestion. SMTP is excluded.
