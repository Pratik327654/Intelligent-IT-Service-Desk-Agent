# Isolated verification · 21 December 2026

**11 checks passed, 0 failed, 0 skipped.** The run used workflows and migrations 001–010 from commit `4356a90`, plus the local application-role migration and permission tests included with this update.

## What the run established

| Check | Observed result |
|---|---|
| Local Ollama embeddings | One local batch of 20 sections with 768 dimensions per vector |
| Workflow round trip | Six inactive workflows and 100 nodes retained their names, types, versions and connections |
| Database authentication and grants | SCRAM accepted the correct password and rejected a wrong one. The role could write drafts and could not approve articles or update tickets directly. |
| Database lifecycle and duplicate claim | Preview, approval, rejection, stale form, resolution, closure and repeat notification claim checks passed |
| Direct ingestion SQL | First run inserted 10 documents and 20 chunks. Second run skipped all 10 revisions. Test data rolled back. |
| Temporary n8n startup | The private instance reached readiness, initialized the owner and stopped |
| CLI credential import and export | Both commands succeeded without the fallback |
| Credential availability | The exported temporary PostgreSQL credential matched its expected identity |
| Full n8n ingestion twice | Both runs ended with the same 10 draft articles and 20 chunks, with unchanged IDs and text |
| n8n session cleanup | Temporary n8n containers were removed |
| Database session cleanup | Temporary PostgreSQL container was removed |

The standalone database test and the n8n ingestion test each checked a different path. The 25 [snapshot checks](regression.md) used an existing ticket history and are a separate test suite.

## Reproduce the run

Use a local checkout containing commit `4356a90` in Git history, Python 3.8+, Docker Desktop with Linux containers, and Ollama listening on 127.0.0.1 port 11434. The runner expects these images and model to be available locally.

- `n8nio/n8n:3.6.6`
- `pgvector/pgvector:1.0.0-pg17`
- `nomic-embed-text:v1.5`

From the repository root in PowerShell, run the following command.

```powershell
python .\tests\verify_fresh_role.py
```

The runner starts disposable containers with no published ports or host mounts. It generates temporary credentials and initializes the n8n server before importing the credential. The report appears in your home directory as `Desk-Final-*.txt`. Keep diagnostic reports private. A synthetic fallback or a failed CLI check leaves the overall result marked for review.

## Scope

Only the knowledge ingestion workflow executed end to end in this isolated run. The runner replayed the verified local Ollama batch through a loopback endpoint inside the test environment. The fresh database held drafts. The other workflows underwent import and export checks. Live ticket classification, direct container-to-Ollama networking, Gmail delivery, and the complete Compose installation remain outside this run.
