# Setup — New Domo Client Workspace

This repo is a **GitHub template**. To start a new client engagement:

## 1. Create the client repo
Click **Use this template** on the GitHub repo page → create a new repo named for
the client.

## 2. Configure the environment
```bash
cp .env.example .env
```
Then edit `.env`:
- `DOMO_INSTANCE` → the client's instance host (e.g. `acme.domo.com`, no `https://`).
- `DOMO_ACCESS_TOKEN` → generate in Domo: **Admin > Authentication > Access
  Tokens**, then paste here.

## 3. Verify connectivity
```bash
if [ -f .env ]; then export $(grep -v '^#' .env | xargs); fi
curl -s -o /dev/null -w "%{http_code}\n" \
  "https://$DOMO_INSTANCE/api/content/v2/users/me" \
  -H "X-DOMO-Developer-Token: $DOMO_ACCESS_TOKEN"
```
Expect `200`. A `401` means the token or instance is wrong.

## 4. Customize CLAUDE.md
Fill in the **Context for this Project** section at the bottom of `CLAUDE.md`
(client name, industry, engagement goal, data sources).

## 5. Link the shared skills
A new client repo starts with its own copies of the skills, which don't receive
updates. With `domo-client-template` cloned next to it, link them:
```bash
../domo-client-template/link-skills.sh .
```
Skip this if the repo is shared with people who don't have the template cloned.
See **Shared skills** in the template's `README.md`.

## 6. (Optional) Per-source instances
Uncomment and set extra vars in `.env` as needed, e.g.
`FIELDROUTES_INSTANCE=...`.

## 7. (Optional) Domo CLI — publishing Custom Apps
Only needed to publish pro-code apps (`domo publish`) or use the SID fallback.
- **Once per machine:** install the CLI (`npm install -g ryuu@latest`) and add the
  `domo()` shell function from the **Domo CLI jail** section of `CLAUDE.md` to
  `~/.zshrc`. It makes `domo` use each project's own session automatically, so
  one client's login never leaks into another's publish.
- **Once per project**, from the repo root:
  ```bash
  mkdir -p .domo_cli/home
  domo login -i <instance>.domo.com
  ```
  Look for `→ domo: using project session in <repo>` to confirm it's jailed.

---

### What's already wired up
- The Domo skills under `.claude/skills/` — Claude Code auto-discovers them,
  no install needed.
- Token-first auth (no Python / `jq` required). For instances where you can't
  mint an access token, a Domo CLI / SID fallback is documented in `CLAUDE.md` —
  it needs a one-time interactive `domo login` but gives full capability
  (including dataflows).
- `.env`, `.venv/`, `.domo_cli/`, and `.idea/` are gitignored.
