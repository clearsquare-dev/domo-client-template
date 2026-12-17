# Domo Client Template

A starter workspace for Domo client engagements driven with **Claude Code**. Click **Use this template**, set two environment variables, and you have a ready-to-go project with Domo skills, auth conventions, and operating rules already wired up — no separate skill install, no Python virtualenv to provision.

Built for Clearsquare's Domo implementation work; self-contained so any teammate gets the full setup just by cloning.

## What's inside

| Path | Purpose |
| :--- | :--- |
| `CLAUDE.md` | The operating guide Claude Code reads — safety posture, auth, API rules, endpoints. Customize the **Context for this Project** block per client. |
| `SETUP.md` | Step-by-step checklist for standing up a new client workspace. |
| `.env.example` | Template for the two required vars (`DOMO_INSTANCE`, `DOMO_ACCESS_TOKEN`). Copy to `.env`. |
| `.claude/skills/` | The bundled Domo skills, auto-discovered by Claude Code. This is the shared source for every client project. |
| `link-skills.sh` | Links a client project's skills to the copies here. See **Shared skills**. |
| `manual/` | Main workspace for analysis and data engineering, organized by data source. |
| `apps/` | Domo Custom Apps (vanilla JS + HTML + CSS + Tailwind CDN). |
| `qa/` | Quality-assurance scripts and one-offs. |

### Bundled skills

| Skill | What it does |
| :--- | :--- |
| `domo-get-dataset-schema` | Retrieve a dataset's column schema by name or ID. |
| `domo-query-dataset` | Query column values from a dataset, with optional filters. |
| `domo-dataflow` | Read and modify Magic ETL dataflows. |
| `domo-apps` | Build and deploy Domo Custom Apps. |
| `domo-card` | Read and diagnose Domo cards. |
| `domo-app-studio-build` | Create datasets, native KPI cards and App Studio pages through the API. |
| `domo-workflow-rest` | Build and deploy Workflows and Code Engine packages over REST. |
| `domo-prospect-demo` | Build a themed demo dashboard from a prospect's website. |

## Shared skills

Client projects link to the skills in this repo instead of keeping their own copies, so an improvement made in one project reaches all of them.

**Set up once.** Clone this repo next to your client folders, then link each project:

```bash
git clone https://github.com/clearsquare-dev/domo-client-template.git
cd domo-client-template
./link-skills.sh --dry-run "../Acme"   # preview
./link-skills.sh "../Acme"
```

Existing copies are moved to `.claude/skills-backup-<timestamp>/` in the project. A copy that differs from this repo is skipped, so edits that haven't been promoted aren't lost.

**Get updates:** run `git pull` here. If new skills were added, run `link-skills.sh` again.

**Promote an improvement:** editing a skill in a linked project edits the file here. Check it for client names, IDs and data, then branch, commit and open a pull request from this folder. Switch back to `main` afterwards, because linked projects use whichever branch is checked out.

**Project-only skills** stay as normal folders in that project's `.claude/skills/`.

Links only work where this repo is cloned. If a client repo is shared with people who don't have it, keep real copies there.

## For coworkers: how to use this template

**Do not `git clone` this template directly to do client work.** A direct clone keeps this template's history and points `origin` back here — client commits would target the template. Instead, generate a fresh, independent repo per client:

- **Web:** On this repo's page, click **Use this template → Create a new repository**, name it for the client (e.g. `domo-acme`), set it **private**, and create. Then clone *that* new repo.
- **CLI:**
  ```bash
  gh repo create clearsquare-dev/domo-acme --template clearsquare-dev/domo-client-template --private --clone
  cd domo-acme
  ```

This gives a clean repo with the client as `origin` and no link back to the template. (Clone this template directly only to share its skills across projects, as described above, or to improve the template itself.)

## Quick start

1. Use the template to create a client repo (see above).
2. Configure credentials:
   ```bash
   cp .env.example .env
   ```
   Edit `.env` — set `DOMO_INSTANCE` (e.g. `acme.domo.com`) and `DOMO_ACCESS_TOKEN` (generate in Domo: **Admin > Authentication > Access Tokens**).
3. Verify connectivity:
   ```bash
   if [ -f .env ]; then export $(grep -v '^#' .env | xargs); fi
   curl -s -o /dev/null -w "%{http_code}\n" \
     "https://$DOMO_INSTANCE/api/content/v2/users/me" \
     -H "X-DOMO-Developer-Token: $DOMO_ACCESS_TOKEN"
   # Expect: 200
   ```
4. Fill in the **Context for this Project** section at the bottom of `CLAUDE.md`.

Full details in [`SETUP.md`](SETUP.md).

## Authentication model

The default path uses a long-lived **developer access token** (`DOMO_ACCESS_TOKEN`) sent as the `X-DOMO-Developer-Token` header. No session exchange, no JSON parsing, no Python or `jq` required — it works across `/api/data`, `/api/dataprocessing`, and `/api/query`. A SID-based session flow is documented in `CLAUDE.md` as a fallback for instances not yet migrated to a token.

## Safety posture

`CLAUDE.md` instructs Claude to operate **read-only by default**. Write operations (`POST`/`PUT`/`PATCH`/`DELETE`) require an explicit request and a pre-flight summary of the intended change. See the **Safety & Write Permissions** section of `CLAUDE.md`.

## Notes

- `.env`, `.venv/`, `.domo_cli/`, and `.idea/` are gitignored — secrets and machine-specific files never get committed.
- No Python environment ships with the template. If a one-off script needs Python, create your own (gitignored) virtualenv.
- **Use this template** gives a new client repo point-in-time copies of the skills. Run `link-skills.sh` on it to get later updates.
