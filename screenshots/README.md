# Demo gallery

[Project overview](../README.md) · [Walkthrough](../docs/demo.md)

## 1. A missing price triggers review

Ticket 0016 reached Identity and Access Management. The owner received this review notice while the employee response remained on hold.

![Review message for 0016 showing insufficient evidence](review.webp)

## 2. The schedule sends the notice

The selected 01:33 run followed the schedule path through SMTP and database logging. The execution history also shows runs at 01:23 and 01:28 IST.

![Scheduled n8n workflow with successful SMTP and database nodes](schedule.webp)

## 3. A controlled failure reaches the handler

The error probe failed intentionally. This separate handler completed its metadata and logging steps.

![Error trigger, metadata filter and PostgreSQL log node](error-handler.webp)

## 4. The snapshot passes all 25 checks

The final rollback ends the read-only transaction. Each row repeats the same count of outstanding checks.

![PostgreSQL report with 25 PASS results and zero checks outstanding](regression.webp)
