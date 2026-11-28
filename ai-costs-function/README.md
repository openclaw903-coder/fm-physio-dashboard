# FM Physio AI call costs — Retell + Vapi, direct from their APIs

The Retell API key and the Vapi **private** key live in Supabase Vault
(saved via the SQL Editor — the dashboard Settings key sections were
removed 28 Nov 2026); the keys are never exposed and the costs come live
from Retell/Vapi — never invented, never hardcoded.

## Pieces

- `setup.sql` — run ONCE in Supabase Dashboard → SQL Editor (project
  `qyvkseltcebgkojmmuno`). Creates Vault extension, `ai_cost_settings`
  table (RLS on, no policies = client can never read it), and the
  `fm_save_cost_secret` / `fm_get_cost_secret` / `fm_delete_cost_secret`
  helpers (service_role only).
- `index.ts` — the Edge Function `ai-costs`. Actions: `status`,
  `save_retell_key`, `save_vapi_key`, `delete_retell_key`,
  `delete_vapi_key`, `costs`. Reads both keys from Vault server-side only,
  calls the Retell + Vapi list-calls APIs, aggregates minutes + cost per
  agent and in total. URL once deployed:
  `https://qyvkseltcebgkojmmuno.supabase.co/functions/v1/ai-costs`

## Deploy (Supabase Dashboard UI — no access token needed)

1. Run `setup.sql` in SQL Editor.
2. Dashboard → Edge Functions → Create a new function → name `ai-costs`
   → paste `index.ts` → Deploy.
3. **Verify JWT verification is OFF** on the function's Settings page
   (the dashboard calls it from the browser with no Auth token — with JWT
   ON every call 401s, same as `ai-assistant`).
4. Test: `curl -X POST <url> -H 'Content-Type: application/json' -d '{"action":"status"}'`
   → `{"retell_configured":false,"vapi_configured":false}` before any key
   is saved.

## Owner flow (keys go in via the SQL Editor — no dashboard key fields)

The Retell API key and the Vapi **private** key are saved with the
prepared statements in the SQL Editor (project
`qyvkseltcebgkojmmuno`): `fm_save_cost_secret('fm_retell_api_key',
'<key>')` + the `ai_cost_settings` upsert per provider — **both steps
are required**, because the function's `status` reads
`ai_cost_settings.configured`; a Vault secret alone does not flip it.
The key is never shown back, never stored in the browser, never baked
into the page. Deleting a key is SQL-only too
(`fm_delete_cost_secret`, see Reset below).

Keys are trimmed before use, so a trailing space or newline picked up
while pasting does not 401. `status` also returns `key_info` per
configured provider — the stored key's length and its first 4 + last 4
characters only, never the full key — so the owner can compare against
their own dashboard copy and spot a truncated or mistyped key without
pasting it anywhere.

## What the dashboard shows

- AI Agents page, per agent card: minutes + cost + call count for the
  current date filter (e.g. "42 min · $3.18", label "Cost · 12 calls").
  An agent whose provider key is missing shows "Add keys in Supabase",
  never a fake zero. The page's "Total cost" / "Minutes used" KPIs show
  the combined totals.
- Overview AI panel: the combined total only ("AI call costs · 42 min ·
  $3.18 · 12 calls · All dates") — never the per-agent breakdown.
- All costs are USD ($), never £. Minutes are whole minutes on display;
  the JSON keeps 1 decimal.

## Verified API facts (checked 28 Nov 2026 — do not invent replacements)

| | Retell | Vapi |
|---|---|---|
| List calls | `POST https://api.retellai.com/v3/list-calls` — v3 is the ONLY list endpoint (v2 was removed per the 2026-06-15 deprecation notice — see Live 400, below). Response envelope `{items, pagination_key, has_more, total}` — **confirmed from the official docs List Calls page, 28 Nov 2026** (a bare array and a `calls` array are still accepted as fallbacks) | `GET https://api.vapi.ai/call` |
| Auth | `Authorization: Bearer <key>` (single API key, no public/private split) | `Authorization: Bearer <private key>` (public key = client SDK only, 401 on the REST API) |
| Filters | body `{ filter_criteria: { agent: [{agent_id}, ...], start_timestamp: { op: 'bt', type: 'range', value: [<from ms>, <to ms>] } }, limit (max 1000), sort_order, pagination_key }` — from-only `{ op: 'ge', type: 'number', value: <ms> }`, to-only `{ op: 'le', type: 'number', value: <ms> }`, no dates → no `start_timestamp` key (retell-sdk 6.2.24, `CallListParams.FilterCriteria`) | query `assistantId`, `limit` (default 100), `createdAtGe` / `createdAtLe` (ISO 8601, inclusive), `createdAtGt` / `createdAtLt` |
| Pagination | `pagination_key` cursor in the response | limit-based only, no cursor — walk back with `createdAtLt` = oldest `createdAt` seen |
| Cost field | `call_cost.combined_cost` in **cents** → USD = /100 (fallback: sum of `call_cost.product_costs[].cost`, also cents) | `cost` in **USD** (fallback: sum of the `costs` component object) |
| Duration field | `duration_ms` in ms (fallback: `end_timestamp - start_timestamp`, both ms since epoch) | `endedAt - startedAt` (ISO 8601 strings) |
| Doc URLs | https://docs.retellai.com/api-references/overview (auth + base URL); v3 `agent` array shape from the Retell docs via dev.to, 10 Nov 2026, quoting the v3 spec; v2 removal: https://docs.retellai.com/deprecation-notice/2026/06-15_legacy_list_endpoints | https://docs.vapi.ai/api-reference/calls/list |

## Live 400 — 28 Nov 2026 (Retell v3 request shape)

The first live `costs` call (`from` 2026-01-01, `to` 2026-11-28)
returned `ok:true` with Retell "Retell error (HTTP 400) — try again."
and 0 calls. Cause: the function posted the flat
`filter_criteria.agent_id` string array to v3 — v3 wants
`filter_criteria.agent` as an array of `{agent_id}` objects. Fix: v3 is
called with the `agent` array shape (no `version` field).

**Second live call, 28 Nov ~18:10 (after the v3 fix deployed): the 400
is STILL there — and the "both shapes 400'd" reading of it was WRONG.**
What actually happened: the diagnostic version retried v3's 400 against
v2, and the function surfaced only the LAST error — which was v2's.
**Third live call, 28 Nov ~18:24 (diagnostic version, error body
surfaced): Retell "Retell error (HTTP 400) —
`{\"status\":\"error\",\"message\":\"Deprecated API usage is no longer
supported: Legacy list endpoints. Migration details:
https://docs.retellai.com/deprecation-notice/2026/06-15_legacy_list_endpoints\"}`".**
That is the v2 fallback's error, not v3's. The official deprecation
notice confirms it: `POST /v2/list-calls` → `POST /v3/list-calls`, and
after 06/15/2026 the legacy endpoints are no longer supported. **v2 is
dead by design, and it was masking the real v3 error — the v3
attempt's own 400 message was never seen.** Fix (same day): the v2
fallback is REMOVED entirely — the function calls only v3, and a v3
400 now surfaces the v3 error with its body (via the readErrorDetail
mechanism). The NEXT live `costs` call will show the true v3 error
message before any further shape change — read it first.

**Fourth live call, 28 Nov ~18:39 (v3-only version, error body
surfaced): Retell "Retell error (HTTP 400) —
`{\"error_message\":\"request/body/filter_criteria/start_timestamp must
have required property 'type', request/body/filter_criteria/start_timestamp
must have required property 'type', request/body/filter_…\"`"
(truncated at the old 200-char cap — the full message was longer).
ROOT CAUSE, verified from the official SDK, no more guessing: the
parent downloaded retell-sdk 6.2.24 (latest) from npm and read
`package/resources/call.d.ts`, `CallListParams.FilterCriteria`:
`start_timestamp` is a `NumberFilter | RangeFilter`, where
`NumberFilter = {op: 'eq'|'ne'|'gt'|'ge'|'lt'|'le', type: 'number',
value: number}` and `RangeFilter = {op: 'bt', type: 'range', value:
Array<number>}` (`[lower_bound, upper_bound]`). The function had sent
`{lower_threshold, upper_threshold}` with no `op`/`type` — that is
exactly what the live error complains about. The `agent` array shape
was already correct and is unchanged. Fix (same day): both dates →
`{op: 'bt', type: 'range', value: [fromMs, toMs]}`; from-only →
`{op: 'ge', type: 'number', value: fromMs}`; to-only → `{op: 'le',
type: 'number', value: toMs}`; no dates → no `start_timestamp` key.
The error-detail cap was raised 200 → 600 chars the same day so a
multi-clause validation message survives whole on the next live call.

Diagnostic fix (same day, kept): on any non-OK provider response the
function reads the response body as text (guarded — an empty/unreadable
body falls back to the old generic text), truncates it to ~600 chars,
and carries it into the per-provider `error` field in the `costs`
response — e.g. `Retell error (HTTP 400) —
{"message":"Invalid filter_criteria"}` when a message is present,
`Retell error (HTTP 400) — try again.` when the body is empty. The
detail never contains the API key (keys are only sent in an
`Authorization` header, never in a body we read back) or the request
body. The Vapi 401 on a well-formed UUID private key is still
unexplained: the key is the right shape and the right type (private,
not public — confirmed by the user 28 Nov ~17:55), so the next step
there is the provider's own message too (same detail mechanism).

## Known uncertainties (flagged honestly — confirm on first live run)

1. **Retell v3 response envelope — RESOLVED 28 Nov 2026.** The official
   docs List Calls page states the envelope outright:
   `{items: [...], pagination_key, has_more, total}`. The function
   accepts that, plus a bare array and a `calls` array as fallbacks, and
   fails LOUDLY — the Retell provider returns an error instead of
   silent zeros — if the shape is neither.
2. **Retell v3 agent filter key — RESOLVED 28 Nov 2026 (shape kept).**
   v3 takes `filter_criteria.agent` = array of `{agent_id}` (no
   `version` field). The flat `agent_id` array was the v2 shape; the v2
   fallback that used it is gone — v2 list endpoints were removed per
   Retell's 2026-06-15 deprecation notice, and a v2 call now 400s with
   "Deprecated API usage is no longer supported: Legacy list
   endpoints." (live evidence 28 Nov ~18:24 — that message was the v2
   fallback's error masking the real v3 error). The agent array was
   never the problem: the v3 400s after the v2 removal were the
   timestamp shape (see below).
   **Retell v3 `start_timestamp` — RESOLVED 28 Nov 2026, from the
   official SDK (retell-sdk 6.2.24, `package/resources/call.d.ts`,
   `CallListParams.FilterCriteria`).** `start_timestamp` is a
   `NumberFilter | RangeFilter`: `NumberFilter = {op: 'eq'|'ne'|'gt'|
   'ge'|'lt'|'le', type: 'number', value: number}`, `RangeFilter =
   {op: 'bt', type: 'range', value: [lower, upper]}`. The old
   `{lower_threshold, upper_threshold}` shape has no `op`/`type` and
   v3 400s with "start_timestamp must have required property 'type'"
   (live evidence 28 Nov ~18:39, truncated at the then-200-char cap).
   Both dates → `{op: 'bt', type: 'range', value: [fromMs, toMs]}`;
   from-only → `{op: 'ge', type: 'number', value: fromMs}`; to-only →
   `{op: 'le', type: 'number', value: toMs}`; no dates → key omitted.
3. **Vapi assistant scope.** No Vapi assistant id is recorded anywhere in
   the dashboard (booked classification keys off provider only), so the
   function lists ALL Vapi calls in the range as Inbound Chat. This org
   runs a single Vapi assistant (A1). The response includes
   `providers.vapi.assistant_ids` (distinct assistant ids seen) so a
   second assistant would be visible immediately.
4. **Retell `duration_ms` on list rows.** Verified as a call-object field
   from Retell's own observability docs; the `end_timestamp -
   start_timestamp` fallback covers rows where it is absent.
5. **401 vs 403.** The provider error now names the HTTP status: **401**
   = the key itself is invalid (wrong key, or a paste-mangled key —
   compare `status` → `key_info` length/prefix/suffix against the
   dashboard copy); **403** = a valid key that is not allowed to call
   this endpoint. Both still degrade per-provider — one provider failing
   never blocks the other.

## Response shape (`costs`)

```json
{
  "ok": true, "from": "2026-11-22", "to": "2026-11-28",
  "agents": {
    "in":   { "calls": 12, "minutes": 84.5, "cost": 9.31 },
    "out":  { "calls": 5,  "minutes": 31.2, "cost": 3.44 },
    "chat": { "calls": 9,  "minutes": 22.0, "cost": 1.87 }
  },
  "totals": { "calls": 26, "minutes": 137.7, "cost": 14.62 },
  "providers": {
    "retell": { "configured": true, "calls": 17, "truncated": false },
    "vapi":   { "configured": true, "calls": 9, "truncated": false,
                "assistant_ids": ["…"] }
  },
  "truncated": false
}
```

- `minutes` is 1 decimal; `cost` is 2 decimals, USD. A provider with no
  key returns `{ "configured": false, "calls": 0, "minutes": 0, "cost": 0 }`
  and the other provider's numbers still come through. A provider that
  fails returns `{ "configured": true, "error": "…", …zeros }` — the call
  itself still succeeds. `truncated: true` means the 1000-call cap was
  hit for that range (narrow the date filter).
- Agent mapping: `in` = Retell after-hours
  (`agent_b254a84319777593f4aef21fb8`); `out` = Retell discharge
  (`agent_e1df7cc31b02cab48208f43969`) + Mona
  (`agent_d1974fda557e3e617c41834eac`); `chat` = all Vapi calls.

`status` returns `{ retell_configured, vapi_configured }` plus, for
each configured provider, `key_info: { <provider>: { length, prefix,
suffix } }` — the stored (trimmed) key's length and its first 4 + last
4 characters, never the full key. Compare it against the provider
dashboard copy when a 401 appears; a length or prefix/suffix mismatch
means the saved key is truncated or mistyped.

## Reset (owner only, SQL Editor)

```sql
delete from public.ai_cost_settings;
delete from vault.secrets where name in ('fm_retell_api_key', 'fm_vapi_api_key');
```

Note: this project's Vault has NO `vault.delete_secret` function (only
`create_secret` / `update_secret` exist) — delete the secret rows directly
as above (same as `ai-assistant`).
