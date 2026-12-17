---
name: domo-dataflow
description: Read, understand, and update Domo Magic ETL dataflows. Use this skill whenever the user mentions a dataflow by name or ID, wants to inspect what a dataflow does, needs to modify transformation logic (add/remove columns, change join keys, update ReplaceString mappings, add filter conditions), or wants to understand the data lineage of a Domo ETL pipeline. Trigger even if the user just says something like "look at the customer dataflow" or "update the region mappings in the dataflow" — any reference to a Domo dataflow warrants this skill. Also use it to read or change a connector dataset's refresh schedule ("schedule this connector", "run this dataset daily at 6 am", "why isn't this dataset updating").
---

# domo-dataflow

Fetch, interpret, and modify Domo Magic ETL dataflows using the internal API. Also covers the refresh
schedule of the connector datasets that feed them (see *Connector schedules*).

---

## Auth

Always authenticate first using the pattern in CLAUDE.md.

```bash
if [ -f .env ]; then export $(grep -v '^#' .env | xargs); fi

if [ -n "$DOMO_ACCESS_TOKEN" ]; then
  AUTH_HEADER="X-DOMO-Developer-Token: $DOMO_ACCESS_TOKEN"
else
  # Fallback: no DOMO_ACCESS_TOKEN set — use legacy SID session flow (expires ~1hr, re-run if 401)
  LOCAL_CONFIG="./.domo_cli/home/.config/configstore/ryuu/$DOMO_INSTANCE.json"
  REFRESH_TOKEN=$(python3 -c "import json; print(json.load(open('$LOCAL_CONFIG'))['refreshToken'])")
  ACCESS_TOKEN=$(curl -s -X POST "https://$DOMO_INSTANCE/api/oauth2/token" \
    -H "content-type: application/x-www-form-urlencoded" \
    -d "client_id=domo:internal:devstudio&grant_type=refresh_token&refresh_token=$REFRESH_TOKEN" \
    | python3 -c "import json,sys; print(json.load(sys.stdin)['access_token'])")
  SID=$(curl -s "https://$DOMO_INSTANCE/api/oauth2/sid" \
    -H "Authorization: Bearer $ACCESS_TOKEN" \
    | python3 -c "import json,sys; print(json.load(sys.stdin)['sid'])")
  AUTH_HEADER="X-Domo-Authentication: $SID"
fi
```

---

## Step 1 — Resolve the Dataflow

**If you have an ID already**, skip to Step 2.

**If you have a name**, search for it:

```bash
curl -s "https://$DOMO_INSTANCE/api/dataprocessing/v1/dataflows?limit=50&offset=0" \
  -H "$AUTH_HEADER" \
  | python3 -c "
import json, sys
flows = json.load(sys.stdin)
for f in flows:
    if '<search_term>' in f['name'].lower():
        print(f['id'], '|', f['name'])
"
```

Paginate with `offset=50`, `offset=100`, etc. if needed (results are capped at 50 per page). Pick the correct ID.

---

## Step 2 — Fetch the Dataflow Definition

```bash
curl -s "https://$DOMO_INSTANCE/api/dataprocessing/v1/dataflows/<id>" \
  -H "$AUTH_HEADER" \
  | python3 -m json.tool > /tmp/dataflow_<id>.json
cat /tmp/dataflow_<id>.json
```

> Always save the raw JSON to a temp file. You'll need it as the base for any update.

---

## Step 3 — Understand the Dataflow

Parse and summarize the flow for the user. The key sections are:

| Section | What it contains |
|---|---|
| `inputs[]` | Source datasets by `dataSourceId` and `dataSourceName` |
| `outputs[]` | Output dataset name and `versionChainType` (`REPLACE` = full overwrite) |
| `actions[]` | The ordered list of transformation tiles |
| `triggerSettings` | What causes the flow to run (dataset update events, schedules) |
| `lastExecution` | Most recent run status and timestamps |

### Action types and what to look for

| Type | Key fields |
|---|---|
| `LoadFromVault` | `dataSourceId`, `name`, `columnSettings` (type overrides), `executeFlowWhenUpdated` |
| `SelectValues` | `fields[]` — each has `name`, `rename`, `remove` |
| `Metadata` | `fields[]` — same as SelectValues; used for renaming/dropping columns |
| `Filter` | `filterList[]` — two modes: (1) structured: `leftField`, `operator`, `rightValue.value`; (2) expression: `expression` contains raw SQL string (when `leftField` is null) |
| `ReplaceString` | `fields[]` — each has `inStreamName`, `replaceString`, `replaceByString`, `useRegex`, `caseSensitive` |
| `MergeJoin` | `joinType` (`LEFT OUTER`, `INNER`, etc.), `step1`/`step2`, `keys1`/`keys2`, `schemaModification2[]` (rename/drop cols from the right side) |
| `PublishToVault` | `dataSource.name` (output dataset name), `versionChainType` |
| `ExpressionEvaluator` | `expressions[]` — each has `fieldName` (output col name) and `expression` (SQL/formula string, e.g. `CONCAT(TRIM(\`fname\`), ' ', TRIM(\`lname\`))`) |
| `GroupBy` | `groups[]` (columns to group by, each has `name`), `fields[]` (aggregated output columns, each has `name` and `expression` like `MIN(\`date\`)`, `COUNT(...)`) |
| `Unique` | `fields[]` — columns to deduplicate on (each has `name`, `caseInsensitive`); keeps first row per unique combination |
| `WindowAction` | `groupRules[]` (PARTITION BY columns), `orderRules[]` (ORDER BY columns with `ascending`), `additions[]` (output cols, each has `name` and `operation.operationType` like `ROW_NUMBER`, `RANK`, `SUM`) |
| `Constant` | `fields[]` — each adds a hardcoded column: `name` (output col), `value` (literal string), `type` (`STRING`, `LONG`, etc.), `expr` (null if literal). Used to tag rows with a static label (e.g. office name) before a UnionAll. |
| `UnionAll` | `inputs[]` (list of tile IDs to stack), `unionType` (`INCLUDE_ALL` = keep all rows including duplicates), `schemaSource` (tile ID whose column list defines the output schema), `strict` (false = tolerate missing cols) |
| `SQL` | Native Magic ETL SQL tile. `inputs[]` (tile IDs it can read), `statements[]` (one SQL string; CTEs and window functions allowed), `settings.sqlDialect` (`MAGIC`). Upstream tiles are referenced **by tile name in backticks** (`FROM \`Stripe Refunds\``). Output schema is inferred from the SELECT. See "Writing SQL tiles" below. |
| `PythonEngineAction` | Python script tile. `script` (the code; reads inputs with `read_dataframe('<tile name>')` and writes with `write_dataframe(df)`), `condaEnv` (e.g. `domo-2`), `inputs[]`, `removeByDefault` |
| `Normalizer` | Unpivot (columns to rows). `typefield` (name of the new category column), `fields[]` — each has `sourceField` (column being unpivoted), `typefieldValue` (label written into `typefield`), `destField` (value column name) |
| `ValueMapper` | Lookup-style value replacement. `fieldToUse` (input column), `targetField` (output column, may differ from input), `mappings[]` (each `from` → `to`, with optional `fromExpr`/`toExpr`), `unmappedBehavior` (`KEEP_ORIGINAL` etc.) |
| `TextFormatting` | Case/number formatting per column. `fields[]` — each has `name`, `letterCaseMod` (`LOWER`, `UPPER`, `NONE`), `numberMod` |
| `Order` | Sort rows. `orderBy[]` — each has `orderType` (`ASCENDING`/`DESCENDING`) and `expression.name` (column) |

When summarizing, describe the flow as a pipeline:
- What datasets flow in (from `inputs`)
- Each transformation in order (follow `dependsOn` chains)
- What comes out and where it goes

### Writing SQL tiles (consolidating GUI tiles)

Use this when replacing chains of GUI tiles with a native `SQL` tile. Verified against real data on this instance (2026-09-03):

- **Engine semantics match SQL.** Magic ETL `MergeJoin` string keys are case-sensitive and `NULL` never matches `NULL`. Do not add `LOWER()` to a join key unless the original flow had a Lower tile on it.
- **Rank-then-filter patterns** (`WindowAction` RANK → `Filter` = 1) should be rewritten with `RANK()` (not `ROW_NUMBER()`) so tie fan-out stays identical. `groupRules[].caseSensitive: false` means `PARTITION BY LOWER(col)`.
- **Several `LEFT JOIN`s on the same key** from the main stream can be collapsed into one lookup table built as `UNION` of keys + `LEFT JOIN`s of each sub-result; it is row-for-row equivalent.
- **Keep the last `Unique` tile** if it dedupes on a subset of columns — it has "first row wins" semantics that SQL `DISTINCT` cannot reproduce.
- **Verify** by running the copy and comparing both outputs to the originals as multisets (pull all rows via the query API). Check that no input dataset updated between runs.

Tile JSON template (add a matching `{"id", "type": "Tile", "x", "y"}` entry to `gui.canvases.default.elements`; tiles inside a `Section` use coordinates relative to that section):

```json
{
  "type": "SQL", "id": "SQL-<uuid>", "name": "Refund Summary",
  "dependsOn": ["<input tile id>", "..."], "inputs": ["<input tile id>", "..."],
  "settings": {"sqlDialect": "MAGIC", "preferredDatabaseEntityType": "TEMP_VIEW"},
  "notes": [], "columnSettings": {},
  "statements": ["WITH x AS (SELECT ... FROM `Stripe Refunds`) SELECT ... FROM x"],
  "tables": [{"name": "Refund Summary", "id": "SQL-<uuid>", "previewRowLimit": null}],
  "gui": {"x": 224, "y": 160, "color": null, "colorSource": null, "sampleJson": null}
}
```

**No subqueries inside expressions** (e.g. `WHERE (SELECT c FROM h) > 0`): Magic ETL fails with
"expressions subqueries are not yet supported". Compute the value in a CTE and `CROSS JOIN` it in
instead (`SELECT x.* FROM t x CROSS JOIN h WHERE h.c > 0`). Verified 2026-12-10.

Dialect notes: MySQL-flavored — `IFNULL`, `DATEDIFF(a,b)`, `CURDATE()`, `DATE_ADD(d, INTERVAL 1 YEAR)`, `STR_TO_DATE`, `CAST(NULL AS STRING)`, `LAG/LEAD/RANK/ROW_NUMBER ... OVER`, `COUNT(DISTINCT)`, `a.*` on CTE aliases. Column names with spaces go in backticks.

**`ORDER BY` resolves against the SELECT's OUTPUT column names, not the input ones.**
`GROUP BY` resolves against the input. So this fails at run time with
`DP-0001 Column referenced but not found` even though it is valid MySQL:

```sql
SELECT `AccountingVersion` AS `Accounting Version`, ... FROM stacked
GROUP BY `AccountingVersion`          -- OK   (input name)
ORDER BY `AccountingVersion`          -- FAILS: after projection it is `Accounting Version`
```

Same trap with a table-qualified alias: `SELECT d.`k` AS `RowKey` ... ORDER BY d.`k``
fails; write `ORDER BY `RowKey``. Before a PUT, check every `ORDER BY` term against
the tile's own output names. Verified 2026-10-20.

### Canvas layout — two grid spaces between tiles

Whenever you add, move or rebuild tiles, lay the canvas out to this standard. It is
the house style, not a suggestion — otherwise the layout gets redone by hand.

| | value |
|---|---|
| Horizontal step (one pipeline stage to the next) | **`x += 128`** |
| Vertical step (parallel branch rows) | **`y += 192`** |
| First tile (a source `LoadFromVault`) | **`(96, 160)`** |
| Grid | every coordinate a multiple of **32** |

The grid cell is 32px and a tile is 64px wide, so `128` = tile + **two** spaces.
Do not use wider steps; `x += 320` sprawls a 13-tile flow past the viewport.

The flow must **read left to right**: a tile sits to the right of everything it
depends on and to the left of its consumers. Compute `x` from parents
(`x = max(parent.x) + 128`) and give siblings distinct `y` 192 apart. **Never copy a
neighbouring tile's `gui` block** — that is how tiles end up left of their own inputs.

Assert all of this before the PUT, and mirror the identical coordinates into
`gui.canvases.default.elements`:

```python
els = {e['id']: e for e in flow['gui']['canvases']['default']['elements']}
byid = {a['id']: a for a in flow['actions']}
for a in flow['actions']:
    g = a['gui']
    assert g['x'] % 32 == 0 and g['y'] % 32 == 0, a['name']
    parents = [byid[p] for p in (a.get('dependsOn') or []) if p in byid]
    if parents:
        assert g['x'] == max(p['gui']['x'] for p in parents) + 128, a['name']
    assert (els[a['id']]['x'], els[a['id']]['y']) == (g['x'], g['y']), a['name']
```

### Handling unknown tile types

The tile registry above is not exhaustive — Domo adds new Magic ETL tile types over time. When you encounter a `type` that is not in the table above:

1. **Inspect the raw action JSON** — look at the fields beyond `type`, `id`, `name`, `dependsOn`, `gui`, `settings`, and `tables` (those are common to all tiles). The unique fields are the ones that matter.
2. **Infer the behavior** from the field names and values. For example: `fields[]` with `expression` suggests a formula tile; `inputs[]` (plural) suggests it fans in from multiple streams.
3. **Display it in the pipeline summary** with your best-effort description, clearly marked as `[UNKNOWN TYPE]` so the user can see it.
4. **After the summary, flag it to the user** — show the raw unique fields and ask: *"I encountered a tile type I haven't seen before: `TypeName`. Here's what its JSON looks like — want me to add it to the skill so I'll recognize it in the future?"*
5. **If the user says yes**, update the `Action types and what to look for` table in this skill file (`.claude/skills/domo-dataflow/SKILL.md` in the project root) with a new row describing the type and its key fields.

This keeps the registry growing organically as we explore more dataflows.

---

## Step 4 — Modify the Dataflow

**Only proceed if the user has explicitly asked for a change.** Before touching anything, give a pre-flight summary:
1. What you're changing (which tile, what field)
2. The dataflow ID
3. The potential impact (e.g., "this will add a new ReplaceString mapping to the Route Region column")

### How to edit safely

1. Load the saved JSON: `cat /tmp/dataflow_<id>.json`
2. Make the targeted change in Python (don't guess at the structure — read the actual action first)
3. **Set the version description (REQUIRED on every PUT).** Every saved version must carry a
   human-readable comment — it is what shows under *Details > Versions* in the UI
   (`/datacenter/dataflows/<id>/details#versions`). Set it in the same payload:
   ```python
   flow['onboardFlowVersion']['description'] = 'Tenure Bucket now derived from Member Tenure (days)'
   ```
   **Keep it SHORT: one plain sentence, aim for under 120 characters** — like a good git commit
   subject line. Say *what* changed; skip the rationale, column lists and tile-by-tile detail (those
   belong in SQL comments or the chat). Good: `"Drop Membership Type v2 column (duplicate of Membership Type)"`,
   `"Tenure buckets now based on Member Tenure (days)"`, `"Move suspended-date lookup into Resolve Memberpress"`.
   Bad: anything with a semicolon, a parenthetical list of columns, or a "so that..." clause.
   Hard limit **253 characters** — longer makes the whole PUT fail with `VALIDATION-SIZE` on
   `dataFlowVersion.description` (a JSON *list* of errors comes back instead of the dataflow; nothing is
   saved). Assert the length in your build script *before* the PUT.
   If you leave it as-is, the new version silently inherits the previous version's comment, which
   is wrong and misleading. This is **not** the dataflow `description` (the subtitle shown on the
   dataflow itself) — never touch that field for a version note.
4. **Version guard.** Re-GET the dataflow and compare `onboardFlowVersion.versionNumber` with the
   version your local copy was built from. If it moved (someone saved in the UI), stop, re-fetch,
   and rebuild from the fresh copy. Use an explicit `if … exit 1`, not a bare `&&` chain.
5. Write the modified JSON to a new temp file: `/tmp/dataflow_<id>_updated.json`
6. PUT it back — the entire definition must be sent (Domo replaces the whole record):

```bash
curl -s -X PUT "https://$DOMO_INSTANCE/api/dataprocessing/v1/dataflows/<id>" \
  -H "$AUTH_HEADER" \
  -H "Content-Type: application/json" \
  -d @/tmp/dataflow_<id>_updated.json \
  | python3 -c "import json,sys; d=json.load(sys.stdin); v=d.get('onboardFlowVersion',{}); print('OK' if 'id' in d else d, '| version', v.get('versionNumber'), '|', v.get('description'))"
```

The response echoes the new `versionNumber` and `description` — confirm the description is the one
you just wrote. `GET /api/dataprocessing/v1/dataflows/<id>/versions` lists every version with its
comment (newest first) if you need to audit.

### Common edit patterns

**Add a ReplaceString entry** (e.g., normalize a new region name):
```python
import json

with open('/tmp/dataflow_<id>.json') as f:
    flow = json.load(f)

# Find the ReplaceString tile by name or type
for action in flow['actions']:
    if action['type'] == 'ReplaceString' and action['name'] == 'Replace Text':
        action['fields'].append({
            "inStreamName": "Route Region",
            "outStreamName": None,
            "useRegex": False,
            "replaceString": "New Name - Person",
            "replaceByString": "New Name",
            "setEmptyString": False,
            "replaceFieldByString": None,
            "wholeWord": False,
            "caseSensitive": False
        })

with open('/tmp/dataflow_<id>_updated.json', 'w') as f:
    json.dump(flow, f, indent=2)
```

**Add a column to SelectValues**:
```python
for action in flow['actions']:
    if action['id'] == '<tile-id>':
        action['fields'].append({
            "name": "newColumnName",
            "rename": "",
            "type": None,
            "dateFormat": None,
            "settings": {},
            "remove": False
        })
```

**Remove a column (set `remove: true`)**:
```python
for action in flow['actions']:
    if action['id'] == '<tile-id>':
        for field in action['fields']:
            if field['name'] == 'columnToRemove':
                field['remove'] = True
```

**Change a filter condition**:
```python
for action in flow['actions']:
    if action['type'] == 'Filter':
        for f in action['filterList']:
            if f['leftField'] == 'active':
                f['rightValue']['value'] = '1'  # change the value being compared
```

---

## Connector schedules

A connector dataset's schedule lives on its **stream**, not on the dataset. Verified on a Google Ads
connector (2026-12-15): Manual changed to daily, query and account preserved, no run started by saving.

### Before changing anything

1. **Find the stream:** `GET /api/data/v3/datasources/{datasetId}` returns `streamId`.
2. **Read it:** `GET /api/data/v1/streams/{streamId}`. Don't print the whole object, because it includes
   account details.
3. **Check the date range.** It is in `configuration[]`, in a connector-specific format (Google Ads: the
   `selection` entry, `dateSelection.dateFrom` / `dateTo`). It should be relative. A fixed range re-pulls the
   same days on every run, so tell the user instead of scheduling it.
4. **Check `updateMethod`.** `APPEND` with overlapping windows creates duplicate rows. `REPLACE` with a short
   window drops older days from the raw dataset, so something downstream must keep the history (a partition
   or upsert dataflow).
5. **Give the pre-write briefing:** current and new schedule, dataset and stream ID, and which dataflows will
   now run as a result. A request to look at a schedule is not a request to change it.

### Fields

| Field | Daily example | Manual |
|---|---|---|
| `scheduleExpression` (Quartz cron) | `0 42 6 * * ? TZ=America/New_York` | `null` |
| `advancedScheduleJson` (a JSON **string**; drives the UI) | `{"type":"DAY","at":"06:42 AM","timezone":"America/New_York"}` | `{"type":"MANUAL","timezone":"UTC"}` |
| `scheduleState` | `ACTIVE` | `MANUAL` |

- Set all three so they agree. `configuration[]` may also hold `schedule.type: MANUAL` and `schedule.timezone`.
  Removing them from the PUT has no effect (the server keeps them). Domo still reported the schedule as active with
  the right next run, so judge by the three fields and `nextUpdate`, and confirm the first scheduled run happened.
- Only the daily type has been written through the API. For weekly, hourly or other types, have one connector set
  up in the UI, read its stream, and copy these fields rather than guessing the JSON.
- The saved minute can differ from what the user remembers (one set "at 6:00" was stored as 6:42). When asked
  to match another connector, copy its stored values and tell the user the actual time.

### Update

`PUT` replaces the whole stream, so send back the full object from a fresh `GET`. Run from the project root.
It is a dry run until `APPLY = True`.

```bash
if [ -f .env ]; then export $(grep -v '^#' .env | xargs); fi
python3 - <<'EOF'
import json, os, time, urllib.request
DATASET, HOUR, MINUTE, TZ, APPLY = "<datasetId>", 6, 0, "America/New_York", False   # HOUR is 0-23

def call(method, path, body=None):
    r = urllib.request.Request(f"https://{os.environ['DOMO_INSTANCE']}{path}", method=method,
        data=json.dumps(body).encode() if body is not None else None,
        headers={"X-DOMO-Developer-Token": os.environ["DOMO_ACCESS_TOKEN"], "Content-Type": "application/json"})
    text = urllib.request.urlopen(r).read().decode()
    return json.loads(text) if text else {}

FIELDS = ("scheduleExpression", "advancedScheduleJson", "scheduleState")
config = lambda s: {c["name"]: c["value"] for c in s["configuration"] if not c["name"].startswith("schedule.")}

sid = call("GET", f"/api/data/v3/datasources/{DATASET}")["streamId"]
before = call("GET", f"/api/data/v1/streams/{sid}")
new = json.loads(json.dumps(before))
new["scheduleExpression"] = f"0 {MINUTE} {HOUR} * * ? TZ={TZ}"
at = f"{HOUR % 12 or 12:02d}:{MINUTE:02d} {'AM' if HOUR < 12 else 'PM'}"
new["advancedScheduleJson"] = json.dumps({"type": "DAY", "at": at, "timezone": TZ}, separators=(",", ":"))
new["scheduleState"] = "ACTIVE"

print(before["dataSource"]["name"], "| stream", sid, "|", before["updateMethod"])
for k in FIELDS:
    print(f"  {k}: {before[k]} -> {new[k]}")

if APPLY:
    call("PUT", f"/api/data/v1/streams/{sid}", new)
    time.sleep(3)
    after = call("GET", f"/api/data/v1/streams/{sid}")
    nxt = after["dataSource"].get("nextUpdate")
    print("schedule saved:", all(after[k] == new[k] for k in FIELDS))
    print("config unchanged:", config(after) == config(before),
          "| account same:", (after.get("account") or {}).get("id") == (before.get("account") or {}).get("id"),
          "| update method same:", after["updateMethod"] == before["updateMethod"])
    print("next run (local time):", time.strftime("%F %T %Z", time.localtime(nxt / 1000)) if nxt else None)
EOF
```

Every check should print `True`, and the next run should be at the expected time.

---

## Important Constraints

- **Never use `?hydrate=full`** on the dataflows endpoint — it causes 400 errors.
- **PUT always replaces the entire definition** — never send a partial payload.
- **Always GET the current state** before constructing a PUT — never edit from memory or a stale file.
- **Every PUT must set `onboardFlowVersion.description`** with a SHORT one-line version comment (aim < 120 chars, hard max 253; see *How to edit safely*, step 3). No exceptions — the user audits the Versions tab.
- **Do not execute the dataflow** (POST to `/executions`) unless the user explicitly asks.
- Follow the read-only default from CLAUDE.md — summarize and confirm before any write.
