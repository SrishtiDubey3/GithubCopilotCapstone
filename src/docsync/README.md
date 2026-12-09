# DocSync

DocSync synchronizes a GitHub repository (metadata and README), a Jira issue (summary, status and acceptance criteria) and a Confluence page into one deterministic Markdown document, `output\project-documentation.md`.

Requires Windows PowerShell 5.1. No third-party modules are needed for the application. Pester 5.x or 6.x is needed only to run the tests (the final verified run used 6.2.0).

## Setup

1. Copy the credential-free example configuration and edit the non-secret values:

   ```powershell
   Copy-Item docsync.config.example.json docsync.config.json
   ```

   Set `github.owner`, `github.repo`, `jira.baseUrl`, `jira.issueKey`, `confluence.baseUrl` and `confluence.pageId`. Base URLs must be site roots (for example `https://your-site.atlassian.net`). Do not put credentials, tokens or query strings in this file. DocSync refuses credential-like keys.

2. Set credentials as environment variables in the current session. Never store them in the repository:

   ```powershell
   $env:DOCSYNC_GITHUB_TOKEN = '<github token>'
   $env:DOCSYNC_ATLASSIAN_USER = '<atlassian account email>'
   $env:DOCSYNC_ATLASSIAN_API_TOKEN = '<atlassian api token>'
   ```

   A missing credential fails only its own source with `AUTH_CREDENTIAL_MISSING`. The other sources still run.

## Run

```powershell
Set-ExecutionPolicy -Scope Process RemoteSigned -Force
powershell -NoProfile -File .\src\docsync\DocSync.ps1 -ConfigPath .\docsync.config.json
```

`Set-ExecutionPolicy -Scope Process` applies only to the current PowerShell window and ends when it closes.

`-ConfigPath` defaults to `docsync.config.json` at the repository root. Notices go to stderr. A JSON summary goes to stdout.

Example summary:

```json
{"sources":{"github":{"status":"OK"},"jira":{"status":"FAILED","category":"NOT_FOUND"},"confluence":{"status":"OK"}},"outputWritten":true,"exitCode":3}
```

## Exit codes

| Code | Meaning |
|---|---|
| 0 | All sources succeeded. The document was written or was already up to date. |
| 3 | Some sources succeeded and some failed. Failed sources keep their previous body or show Source unavailable. |
| 4 | Every source failed. The existing document is not created, replaced or modified. |
| 2 | Invalid configuration, unsafe output path, or a preflight collision (`.docsync-tmp`, `.docsync-replaced`). Nothing is written. |
| 1 | Runtime write error. Existing files are not overwritten. |

## Output

- The output path must be exactly `output\project-documentation.md` under the repository root.
- The file is written only when its content changes, so a repeated run with unchanged sources reports `outputWritten: false`.
- An existing document that DocSync does not recognize is backed up before it is replaced, to `project-documentation.md.<yyyyMMdd-HHmmssfff>.docsync-backup`. The backup is verified before replacement and is kept afterwards. If the backup cannot be created or verified, the original document is left unchanged. Delete old backups yourself when you no longer need them.
- A previously generated DocSync document is replaced without a timestamped backup.

## Live integration (manual, requires your credentials)

Live API access has not been verified. Run these steps yourself. Do not paste credential values into chat or save them in files.

1. **GitHub token:** create a fine-grained personal access token at GitHub > Settings > Developer settings > Personal access tokens. Limit it to the target repository with read-only Contents and Metadata permissions.
2. **Atlassian API token:** create one at https://id.atlassian.com/manage-profile/security/api-tokens. It uses your Atlassian account email and gives the same access as your account. Use read-only access where possible.
3. **Set credentials for this session only.** Each value is typed at a masked prompt (nothing is shown while you type):

   ```powershell
   function Read-DocSyncSecret([string]$Prompt) {
       $secure = Read-Host -Prompt $Prompt -AsSecureString
       $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
       try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
       finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
   }
   $env:DOCSYNC_GITHUB_TOKEN = Read-DocSyncSecret 'GitHub token'
   $env:DOCSYNC_ATLASSIAN_USER = Read-Host 'Atlassian account email'
   $env:DOCSYNC_ATLASSIAN_API_TOKEN = Read-DocSyncSecret 'Atlassian API token'
   ```

   The application reads environment variables, so the values exist in plain text in this PowerShell session only. Run step 7 or close the window when finished.
4. **Configure non-secret values:** in `docsync.config.json`, set `github.owner` and `github.repo` to your repository, `jira.baseUrl` to your site root, `jira.issueKey` to `KAN-4`, `confluence.baseUrl` to your site root, and `confluence.pageId` to `655361`.
5. **Run DocSync** (see Run above). Expected: exit code `0`, or `3` if one source fails. Read the JSON summary and each source status.
6. **Verify the document:** open `output\project-documentation.md` and check the GitHub, Jira and Confluence sections against the live data.
7. **Clear credentials from the session:**

   ```powershell
   Remove-Item Env:DOCSYNC_GITHUB_TOKEN, Env:DOCSYNC_ATLASSIAN_USER, Env:DOCSYNC_ATLASSIAN_API_TOKEN -ErrorAction SilentlyContinue
   ```

If a source reports `AUTH_FAILED`, check the token scope and the Atlassian account email. If it reports `NOT_FOUND`, check the repository name, issue key or page ID. A live Confluence failure may also mean the REST path prefix (`/wiki/api/v2`) differs for your site.

## Tests

Run from the repository root. Set the process-scoped policy first if the effective policy is `Restricted`.

```powershell
Set-ExecutionPolicy -Scope Process RemoteSigned -Force
powershell -NoProfile -Command "Import-Module Pester -MinimumVersion 5.0 -Force; Invoke-Pester -Path .\tests\docsync -Output Detailed"
```

All tests use mocked transports and fixtures. They make no network calls and need no credentials.

## Known limits

- Live API authentication has not been verified against real GitHub, Jira or Confluence endpoints. It requires credentials supplied by the user. See the verification report.
- Jira acceptance criteria come from the configured dedicated field when set, otherwise from the description heading rule.
