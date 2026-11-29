---
artifact: implementation-log
run_id: "<run-id>"
version: 1
depends_on:
  - artifact: impl-plan
    version: 1
    content_sha256: "<impl-plan-content-sha256>"
generated_by: "implementation-agent"
content_sha256: ""   # written after the canonical hash is computed
status: "DRAFT"
---

# Implementation Log

Append one entry per task. Do not edit entries from earlier tasks.

## TASK-001: <title>

| Field | Value |
|---|---|
| Task status | DONE / BLOCKED |
| Snapshot base | <git SHA the task started from> |
| Files changed | <path> (added / modified / deleted) |
| Planned tests run | TC-001 (PASS / FAIL / NOT RUN) |
| Commands run | <command, sanitized> |
| Sanitized result | <summary, no secrets, no raw logs> |

### Notes

- <decision or deviation from the plan, or "None">

### Blocked Record (only if BLOCKED)

| Field | Value |
|---|---|
| Reason | <reason> |
| Error class | <class> |
| Requires | <human decision or input> |

A task is not DONE while any planned test for it fails. A change needed outside the plan stops the task and requires a question to the human.

## Gate

| Gate | Requirement | Status |
|---|---|---|
| G4 | Per-task log acceptance | PENDING |

Agents must not record approval here. Approval is recorded only in approvals.json by the recorder script.
