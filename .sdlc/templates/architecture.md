---
artifact: architecture
run_id: "<run-id>"
version: 1
depends_on:
  - artifact: requirements
    version: 1
    content_sha256: "<requirements-content-sha256>"
generated_by: "architecture-agent"
content_sha256: ""   # written after the canonical hash is computed
status: "DRAFT"
---

# Architecture

## 1. Summary

<one-paragraph description of the proposed architecture>

## 2. Stack Decision

Status: <UNDECIDED / DECIDED>

If UNDECIDED, list options with a recommendation. Do not select a stack without human approval.

| Option | Pros | Cons | Recommendation |
|---|---|---|---|
| <option> | <pros> | <cons> | <yes / no> |

## 3. Components

| ID | Component | Responsibility | Interfaces |
|---|---|---|---|
| ARCH-001 | <name> | <responsibility> | <interfaces> |

## 4. Data Flow

<description or diagram reference>

## 5. Security

- <control and the requirement it addresses>

## 6. Operations

- <logging, monitoring, configuration, failure handling>

## 7. Requirement Traceability

| Requirement ID | Component(s) | Status |
|---|---|---|
| FR-001 | ARCH-001 | MAPPED |
| NFR-001 | ARCH-001 | OUT OF SCOPE (reason required) |

Every FR and NFR maps to a component, or is marked OUT OF SCOPE with a reason.

## 8. Review History

| Version | Design review verdict | Review content hash | Notes |
|---|---|---|---|
| 1 | NOT RUN | | |

## 9. Approval

| Gate | Requirement | Status |
|---|---|---|
| G2 | Architecture approval after design review PASS | PENDING |

Agents must not record approval here. Approval is recorded only in approvals.json by the recorder script.
