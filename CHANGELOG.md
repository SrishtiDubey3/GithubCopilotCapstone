# Changelog

## Unreleased — 0.1.0 (development)

- Added the DocSync PowerShell 5.1 application: configuration, credentials, GitHub, Jira and Confluence retrieval, deterministic Markdown, partial sync, safe writes with backup, sanitized JSON summary and CLI.
- Added Pester unit and integration tests with mocked API responses (51 tests).
- Added the README, the credential-free example configuration and a sample generated document.
- Fixed: Bearer and Basic redaction no longer rewrites ordinary prose such as "Basic usage".
- Fixed: the output directory is created when missing.
- Fixed: Confluence and GitHub response bodies are decoded as UTF-8 on Windows PowerShell 5.1, so non-ASCII text such as em dashes is preserved.
- Standardized configuration on `jira.issueKey`.
- Added a Copilot `preToolUse` guard hook (`.github/hooks/`) that denies write-capable tool calls targeting the protected SDLC state files.
- Development exception: the strict SDLC architecture design review remains FAIL. This release was built under the documented lightweight workflow (`docs/lightweight-sdlc-workflow.md`).
