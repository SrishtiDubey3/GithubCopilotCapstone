# Lightweight SDLC Execution Workflow

Status: ACTIVE for run `20261127-docsync-sync` (authorized by the human for the DocSync capstone).

## 1. Purpose

The strict framework in [agent-framework-design.md](./agent-framework-design.md) remains in the repository and its run evidence is preserved. For the DocSync capstone, delivery work follows this lightweight workflow instead. It keeps the eight SDLC stages and the human decision points, and removes the machinery that repeatedly blocked development:

- content stamping and hash confirmation (`validate.ps1 -Apply`)
- revision-cap escalation as a gate
- state-transition enforcement in `run-state.json` for drafting and review
- the trusted recorder steps (`record-review.ps1`, `record-code-review.ps1`, `record-verification.ps1`) as preconditions for the next drafting step

Nothing in this document authorizes editing `run-state.json`, `approvals.json`, hashes, or verdicts by hand. Those files keep their current contents.

## 2. Stages (unchanged)

| # | Stage | Output | Human decision |
|---|---|---|---|
| 1 | Requirements | `requirements.md` (APPROVED v1, preserved) | Done |
| 2 | Architecture | `architecture.md` (v7 DRAFT; v6 FAIL review preserved in `history/`) | Approve the design |
| 3 | Design Review | `design-review.md` | Accept or reject the findings |
| 4 | Implementation Planning | `impl-plan.md` | Approve the plan |
| 5 | Implementation | source, tests, `implementation-log.md` | Approve each task |
| 6 | Code Review | `code-review.md` | Accept or request changes |
| 7 | Verification | `verification-report.md`, test evidence | Accept the results |
| 8 | Pull Request | `pr-description.md`, reviewer checklist | Authorize commit and push |

## 3. Rules

1. **Drafts are files.** Each agent writes only its DRAFT artifact in `.sdlc/runs/<run-id>/`. It never writes approvals, verdicts, or run state.
2. **Human decisions are explicit.** The human approves or rejects each stage in the conversation. The approval wording is recorded in the artifact's own approval or review section. Agents do not record decisions on the human's behalf.
3. **No failed review is shown as PASS.** A review with open `HIGH` findings is recorded as FAIL, with each finding's status. A FAIL review is resolved by revising the artifact (new version, with the old version kept in `history/`) and by a new review. Revisions are bounded by the configured cap (rule 5). Each revision is justified in the artifact's history table.
4. **Hashes are informational.** Agents may record the SHA-256 of the inputs they used, marked informational. No validator stamping is needed to continue.
5. **Caps are not raised.** The revision cap in `.sdlc/config.json` (`designRevisions` = 2) is not changed. If a revision would exceed it, the agent stops and asks the human, rather than editing the cap.
6. **Evidence is preserved.** Previous drafts move to `.sdlc/runs/<run-id>/history/` with write-once names (`<artifact>.v<N>.md`). Nothing is deleted.
7. **Strict scripts stay available.** `validate.ps1`, `sanitize.ps1`, `approve.ps1`, and the recorders remain usable by the human for an audited run. They are optional in this workflow and are reported as "not run" when skipped.
8. **Secrets and external systems.** Credentials come only from environment variables. Live Jira, Confluence, and GitHub checks need the human to run them. Agents never print tokens or account identifiers.
9. **No push or merge without authorization.** Commits are created only when the human asks. Nothing is pushed or merged by an agent.

## 4. Execution sequence

1. Human confirms the stage to run.
2. Agent reads the approved inputs, writes its DRAFT, and reports the file, open questions, and the next human decision.
3. Human reviews the DRAFT and replies with a decision (approve, reject with findings, or request revision).
4. On approval, the next stage starts. On rejection, the agent revises (rule 3) and returns to step 2.
5. Implementation, code review, and verification run one after another in the foreground. No background or nested agents are used.

## 5. Evidence for the final report

The final pull-request description must state:

- which stages used this workflow and which used the strict scripts
- every human decision with its date and wording
- the test commands and their actual output
- any design review that was FAIL and how each finding was resolved
- the revision-cap value and the mismatch noted in `run-state.json` (see the architecture checkpoint report)

## 6. Relationship to the strict framework

| Strict rule | Lightweight treatment |
|---|---|
| Stamped content hash before review | Informational hash; no stamping required |
| Review PASS recorded in run state before G2 | Human decision recorded in the review file; run state not changed |
| Revision cap as a hard stop | Kept. Cap value unchanged; beyond it the agent stops and the human decides (approve the design with documented risks, or rescope) |
| Trusted recorder for each verdict | Optional; the human may use it for an audited record |

Documented deviations appear in the pull-request description so reviewers can see them.

## 7. Authorized alternative execution workflow (run `20261127-docsync-sync`)

- The strict run for `20261127-docsync-sync` is **not completed**. Its design review FAIL and the revision-count mismatch are recorded as they are. Nothing here marks a strict gate as passed.
- The human explicitly authorized this alternative workflow in the capstone instructions. It replaces the stamping, hash confirmation, `approve.ps1`, `record-review.ps1` and revision-cap gating for this run only.
- Human approvals and independent reviews are kept as documented evidence: the decision wording in the artifact, and the review file with its verdict and findings. A review verdict is never changed to PASS to satisfy a gate.
- `run-state.json`, `approvals.json`, hashes and verdict fields are not edited by hand. Their current contents are the historical record.
- The design-revision cap in `.sdlc/config.json` stays at 2. Architecture v7 is a single targeted revision and does not raise it. If the independent review counts the revision total against the cap, that is reported to the human as a decision, not resolved by changing the cap.

