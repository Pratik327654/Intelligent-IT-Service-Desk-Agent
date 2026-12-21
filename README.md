# Intelligent IT Service Desk Agent

**Pratik Nichal** · n8n · Ollama · PostgreSQL · pgvector · Docker Compose

An employee asks how to set up corporate email and how much an extra 100 GB costs. The knowledge base explains setup but gives no price. The agent finds the right article, holds the reply and sends the case to a reviewer. The ticket records what was missing.

[90-second walkthrough](docs/demo.md) · [Screenshot gallery](screenshots/README.md) · [Regression report](docs/regression.md) · [Knowledge base](knowledge-base/README.md)

| Local demo evidence | Result |
|---|---|
| Isolated verification | [11 of 11 passed](docs/isolated-verification.md) including two n8n ingestion runs with no duplicate chunks |
| Database regression checks | [25 of 25 passed](screenshots/regression.webp) on the recorded ticket states |
| Knowledge base consistency | 10 articles and 20 of 20 expected chunks matched the approved retrieval view |
| Scheduled notifications | [Five-minute schedule](screenshots/schedule.webp) with a confirmed demo email and no duplicate observed at the next interval |

## How a ticket moves through the system

![Ticket triage, evidence review, human decisions and scheduled mail](docs/architecture.svg)

The evidence check considers whether the source covers the request. A separate business rule can require human review for critical incidents. Approval, resolution and closure are separate recorded actions.

## Four cases from the demo

| Request | Evidence or decision | Recorded outcome |
|---|---|---|
| 0012 · PDF reader | KB-003 identifies the approved application | Cited draft ready |
| 0014 · PDF editing price | Reviewer explained that Procurement must confirm the price | Approved, resolved and closed |
| 0015 · VPN subscription | Reviewer requested investigation of the missing price | Open for investigation |
| 0016 · Mailbox storage | KB-004 covers setup only | [Pending human review](screenshots/review.webp) |

<details>
<summary><strong>Explore the six n8n workflows</strong></summary>

| Workflow | Responsibility |
|---|---|
| [Service desk agent](workflows/01-service-desk-agent.json) | Classify the request, apply business rules, retrieve evidence and persist the outcome |
| [Knowledge ingestion](workflows/02-knowledge-ingestion.json) | Prepare 20 sections, generate embeddings with Ollama and store new revisions as drafts |
| [Human review](workflows/03-human-review.json) | Show the current case and record a decision after checking for stale state |
| [Stage notifications](workflows/04-email-automation.json) | Claim at most one eligible stage per run and record SMTP success |
| [Runtime errors](workflows/05-error-handler.json) | Save selected metadata for automatic workflow failures |
| [Error probe](workflows/06-error-probe.json) | Trigger a controlled failure to test the handler |

</details>

## Run the checks

From the repository root, compare the exported ingestion workflow with the demo articles. This first check needs Python 3 and no running services.

```powershell
python .\tests\check_demo_kb.py
```

With an initialized demo database and approved demo articles, run the read-only content check.

```powershell
Get-Content -Raw .\tests\check_demo_kb.sql |
  docker exec -i it-service-desk-db psql -X -v ON_ERROR_STOP=1 -U service_desk_admin -d it_service_desk
```

Expect 20 matched chunks and zero to review. The [25-check regression suite](docs/regression.md) also needs the recorded case history. A new database will lack those records.

## Setup status and limits

The local demo ran with n8n 3.6.6 and PostgreSQL 17 with pgvector. The two public Compose files passed service discovery. An isolated test imported all six workflows and executed knowledge ingestion twice against a fresh database. A complete deployment with live integrations remains unverified. See [configuration notes](docs/setup.md) before importing.

The policies and employees are fictional. Gmail sends real demo copies to the configured owner inbox. A unique stage key prevents repeat claims, but an interrupted SMTP transaction can leave delivery uncertain. Inspect the mailbox and log before retrying. Database checks cover the recorded cases and do not estimate model accuracy.
