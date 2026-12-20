# Service desk demo knowledge base

Ten fictional company articles support the local retrieval demo. Each row of [demo-v1.json](demo-v1.json) contains the title followed by two sections. The ingestion workflow embeds its own copy of this text. Editing the JSON alone does not change retrieval.

## Verify the demo

From the repository root, run `python tests/check_demo_kb.py` to compare the JSON with the exported workflow. The checker reads the article array without executing workflow code.

The SQL in [check_demo_kb.sql](../tests/check_demo_kb.sql) compares each expected chunk with the approved retrieval view. It checks the source, revision, title, index and exact text. The view filters for approved demo-v1 content and nonzero 768-dimensional vectors from nomic-embed-text:v1.5. Extra sources are outside this check.

The workflow inserts new revisions as drafts. Review them before approval. For content changes, use a new revision and update the retrieval view and tests deliberately. This snapshot does not grant permissions, seed a database or approve content.

## Demo questions

- Which PDF reader is approved? Look for KB-003 and a cited answer.
- How do I configure company email and what does another 100 GB cost? KB-004 supports setup. The price is missing, so expect human review.
- What does a monthly VPN subscription cost? KB-002 covers connectivity. Keep pricing unverified.

## Articles

### KB-001 · Password reset

**Chunk 0** · For a forgotten password, open the company sign-in page from a trusted bookmark and select Forgot password. Complete identity verification using an enrolled method.

**Chunk 1** · If verification fails, contact the helpdesk through the internal directory. Never share a password or one-time code in a ticket.

### KB-002 · VPN connectivity

**Chunk 0** · For remote access problems, check internet access, open the managed VPN client and reconnect using the company profile.

**Chunk 1** · If VPN login still fails, record the time and error code for Network Operations. Do not disable endpoint protection.

### KB-003 · Approved PDF reader

**Chunk 0** · In this fictional company, Adobe Acrobat Reader is the approved application for opening PDF files. Install it from the managed Software Center.

**Chunk 1** · If the reader is missing from Software Center, submit a software request with your device ID. Editing PDFs requires separate license approval.

### KB-004 · Email setup

**Chunk 0** · To configure corporate email, open the managed mail client and add your work account through company sign-in. Allow automatic configuration.

**Chunk 1** · If mail stops syncing, compare with corporate webmail and report the last successful sync time. Do not forward work messages to personal mail.

### KB-005 · MFA recovery

**Chunk 0** · For a lost authenticator, contact Identity Support through the employee directory to verify identity before resetting multifactor authentication.

**Chunk 1** · Report lost devices or unexpected approval prompts immediately. Reject prompts you did not initiate and never disclose verification codes.

### KB-006 · Software installation

**Chunk 0** · For a new application, search the company software catalog and use the managed installer if available.

**Chunk 1** · For unlisted software, submit the product name, business purpose and device ID for review. Wait for approval before installing.

### KB-007 · Printer troubleshooting

**Chunk 0** · If a print job is stuck, confirm the correct office printer, check its display and review your print queue.

**Chunk 1** · Cancel your own stalled job and retry once. If the printer remains offline, send its asset tag, location and error code to IT.

### KB-008 · Office network troubleshooting

**Chunk 0** · If office Wi-Fi disconnects, confirm airplane mode is off and reconnect to the managed corporate wireless profile.

**Chunk 1** · If nearby colleagues are also offline, report the floor, affected area and start time to Network Operations.

### KB-009 · ERP access

**Chunk 0** · For a single ERP sign-in problem, confirm access through the approved corporate network and check the internal application status page.

**Chunk 1** · If multiple users cannot access ERP, escalate to Application Support with affected users, deadline and workaround availability. Do not mark an outage resolved from these instructions.

### KB-010 · Account unlock

**Chunk 0** · If sign-in reports a locked account, stop retrying and use Unlock account on the trusted employee sign-in page.

**Chunk 1** · If the account locks again, report the time and affected device to Identity Support. Report unfamiliar sign-in activity immediately.
