# Regression evidence

On December 21, 2026, the local PostgreSQL run returned **25 PASS, 0 CHECK**. The terminal showed 25 rows and a final ROLLBACK. The script deliberately ends its read-only transaction that way.

| Coverage | Checks | Passed |
|---|---:|---:|
| Cited PDF draft for 0012 | 1 | 1 |
| 0014, 0015 and 0016, six checks each | 18 | 18 |
| Approved knowledge and embedding counts | 1 | 1 |
| Notification key uniqueness and completion | 2 | 2 |
| Controlled webhook failure and other automatic errors | 2 | 2 |
| Validation failures for 0014 through 0016 | 1 | 1 |
| **Total** | **25** | **25** |

Each of the three lifecycle cases checks ticket state, AI and rule records, RAG and review linkage, action order, sent stages and queue membership. The knowledge check requires at least ten approved documents and twenty chunks with 768-dimensional embeddings.

## Reproduce the snapshot

Run from the repository root in PowerShell against the existing local demo with runtime logging installed.

```powershell
Get-Content -Raw ".\database\011_regression_checks.sql" -ErrorAction Stop |
  docker exec -i it-service-desk-db psql -X -v ON_ERROR_STOP=1 -U service_desk_admin -d it_service_desk
```

Read total_to_check once. The same total appears on every row. A successful SQL exit can still include CHECK rows. Investigate each one against the current state. If a reviewer has since advanced 0015 or 0016, the expected snapshot has changed. Preserve the actual history.

## Separate observations

- The scheduled workflow ran at 01:23, 01:28 and 01:33 IST. The owner received the 0016 review notification and reported no duplicate after the following interval.
- The controlled failure produced a webhook error record for IT-Error-Probe, execution 120. A manual sample record is excluded from the automatic-error check.

The SQL reads stored records. It does not call the model, resubmit forms, confirm inbox delivery or test concurrent SMTP failures.
