---
artifact: impl-plan
run_id: "<run-id>"
version: 1
depends_on:
  - artifact: requirements
    version: 1
    content_sha256: "<requirements-content-sha256>"
  - artifact: architecture
    version: 1
    content_sha256: "<architecture-content-sha256>"
  - artifact: design-review
    version: 1
    content_sha256: "<design-review-content-sha256>"
generated_by: "implementation-planning-agent"
content_sha256: ""   # written after the canonical hash is computed
status: "DRAFT"
---

# Implementation Plan

## 1. Preconditions

| Condition | Status |
|---|---|
| Architecture APPROVED for the same content hash | <YES / NO> |
| Design review verdict PASS for the same content hash | <YES / NO> |

If either condition is NO, this plan must not be submitted for G3.

## 2. Tasks

| Task ID | Title | Component(s) | Requirement IDs | Depends on | Status |
|---|---|---|---|---|---|
| TASK-001 | <title> | ARCH-001 | FR-001 | none | PLANNED |

Task IDs are never reused. Dependencies must form an acyclic graph.

## 3. Planned Tests

| Test ID | Covers | Type | Description | Task |
|---|---|---|---|---|
| TC-001 | AC-001 | UNIT | <description> | TASK-001 |

Every AC maps to at least one planned test.

## 4. Coverage Matrix

| Acceptance criterion | Planned tests | Tasks |
|---|---|---|
| AC-001 | TC-001 | TASK-001 |

## 5. Ordering

1. TASK-001

## 6. Open Items

- <item, or "None">

## 7. Approval

| Gate | Requirement | Status |
|---|---|---|
| G3 | Implementation plan approval | PENDING |

Agents must not record approval here. Approval is recorded only in approvals.json by the recorder script.
