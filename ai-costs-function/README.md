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
  the combined totals. **Inbound Chat minutes are always 0** — Vapi Chat
  objects carry no duration field (see "Verified API facts"), so the
  chat card shows "0 min · $X.XX" with the count and cost real.
- Overview AI panel: the combined total only ("AI call costs · 42 min ·
  $3.18 · 12 calls · All dates") — never the per-agent breakdown. When
  the Vapi range was clamped (see below) the footer should say so — the
  response carries `providers.vapi.range_clamped` + `range_start` for
  that label.
- All costs are USD ($), never £. Minutes are whole minutes on display;
  the JSON keeps 1 decimal.

## Verified API facts (checked 28 Nov 2026 — do not invent replacements)

| | Retell | Vapi |
|---|---|---|
| List calls | `POST https://api.retellai.com/v3/list-calls` — v3 is the ONLY list endpoint (v2 was removed per the 2026-06-15 deprecation notice — see Live 400, below). Response envelope `{items, pagination_key, has_more, total}` — **confirmed from the official docs List Calls page, 28 Nov 2026** (a bare array and a `calls` array are still accepted as fallbacks) | **Voice:** `GET https://api.vapi.ai/call` (bare array). **Chat:** `GET https://api.vapi.ai/chat` — response `ChatPaginatedResponse { results: Chat[], metadata: { itemsPerPage, totalItems, currentPage, totalPages, hasNextPage, nextCursor } }` |
| Auth | `Authorization: Bearer <key>` (single API key, no public/private split) | `Authorization: Bearer <private key>` (public key = client SDK only, 401 on the REST API) |
| Filters | body `{ filter_criteria: { agent: [{agent_id}, ...], start_timestamp: { op: 'bt', type: 'range', value: [<from ms>, <to ms>] } }, limit (max 1000), sort_order, pagination_key }` — from-only `{ op: 'ge', type: 'number', value: <ms> }`, to-only `{ op: 'le', type: 'number', value: <ms> }`, no dates → no `start_timestamp` key (retell-sdk 6.2.24, `CallListParams.FilterCriteria`) | query `assistantId`, `limit` (default 100), `createdAtGe` / `createdAtLe` (ISO 8601, inclusive), `createdAtGt` / `createdAtLt`. `/chat` adds `page` (default 1), `sortOrder` (default DESC), `sortBy` (default createdAt), `assistantIdAny`, `squadId`, `sessionId`, `previousChatId`, `idAny` |
| Retention | no retention limit seen | **14 days only** — a from-date older than 14 days before now 400s (live 400, 28 Nov 2026 — see below). The function CLAMPS Vapi's `createdAtGe` to now − 14 days (UTC midnight) and reports `providers.vapi.range_clamped` + `range_start`. Retell is never clamped. |
| Pagination | `pagination_key` cursor in the response | `/call`: limit-based only, no cursor — walk back with `createdAtLt` = oldest `createdAt` seen. `/chat`: page-based — walk `page` 1, 2, … while `metadata.hasNextPage` (`nextCursor` also exists, passed back as `cursor`) |
| Cost field | `call_cost.combined_cost` in **cents** → USD = /100 (fallback: sum of `call_cost.product_costs[].cost`, also cents) | `/call`: `cost` in **USD** (fallback: sum of the `costs` component object). `/chat`: `cost` in **USD** (fallback: sum of `costs[]` items' `cost` — `ModelCost` / `ChatCost` objects) |
| Duration field | `duration_ms` in ms (fallback: `end_timestamp - start_timestamp`, both ms since epoch) | `/call`: `endedAt - startedAt` (ISO 8601 strings). **`/chat`: NONE — the OpenAPI Chat schema has no duration field (no `startedAt`/`endedAt`/`duration`), so chat minutes are always 0** (the response carries `providers.vapi.chat_minutes_note` saying so) |
| Doc URLs | https://docs.retellai.com/api-references/overview (auth + base URL); v3 `agent` array shape from the Retell docs via dev.to, 10 Nov 2026, quoting the v3 spec; v2 removal: https://docs.retellai.com/deprecation-notice/2026/06-15_legacy_list_endpoints | https://docs.vapi.ai/api-reference/calls/list; https://docs.vapi.ai/api-reference/chats/list (params) + https://docs.vapi.ai/api-reference/chats/get (Chat object fields); OpenAPI spec https://api.vapi.ai/api-json (fetched 28 Nov 2026 — `GET /chat` params, `ChatPaginatedResponse`, `Chat` schema, `PaginationMeta`, `ModelCost`/`ChatCost`) |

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
body. **The Vapi 401 is RESOLVED (28 Nov 2026, ~19:08): the agency
owner's key labels were SWAPPED — the key labeled "public" is the real
private key (it lists the FM org's assistants), the key labeled
"private" 401s. The working key is now saved in Supabase.**

## Live 400 — 28 Nov 2026 (Vapi retention + wrong endpoint)

After the correct private key was saved, a `costs` call (`from`
2026-01-01, `to` 2026-11-28) returned `ok:true` with Vapi "Vapi error
(HTTP 400) —
`{\"message\":\"Your subscription plan only covers the last 14 days of
call history. The requested start date Thu Jan 01 2026 exceeds your
retention window. Please adjust your date filter to Sat Nov 14 2026 or
later.\",\"error\":\"Bad Request\",\"statusCode\":400}`". **Vapi keeps
14 days of history only.** Fix (same day): the function clamps ONLY
Vapi's `createdAtGe` to now − 14 days (UTC midnight) when the
requested from-date is older; Retell keeps the full requested range.
A missing from (the dashboard's "All dates" sends from:null) clamps
the same way — "everything" is older than the window (live 28 Nov
19:47: All-dates returned chat 100 calls / $6.47 with
range_clamped=false before this fix).
The clamp is exposed as `providers.vapi.range_clamped` (boolean) +
`providers.vapi.range_start` (the ISO date actually queried) so the
dashboard can label it honestly ("last 14 days" instead of the
requested range).

The same call also showed the second Vapi limit: it queried only `GET
https://api.vapi.ai/call` and returned Vapi calls 0, `assistant_ids`
`[]` — while the dashboard shows 11 Inbound Chat patients booked via
AI. The website-chat assistant's sessions are **Chat API objects**
(`GET /chat`), not voice calls, so they never appear in `/call`. Fix
(same day): the function now queries BOTH endpoints — `agents.chat`
is fed ONLY by `GET /chat` sessions (count + cost from the Chat
object's own fields), and `GET /call` voice calls are reported
separately as `providers.vapi.voice_calls` / `voice_minutes` /
`voice_cost` and are NOT merged into chat or the totals. Verified
from Vapi's published OpenAPI spec (https://api.vapi.ai/api-json,
fetched 28 Nov 2026): `GET /chat` params `id, assistantId,
assistantIdAny, squadId, sessionId, previousChatId, idAny, page,
sortOrder, sortBy, limit, createdAtGt/Lt/Ge/Le, updatedAtGt/Lt/Ge/Le`;
response `ChatPaginatedResponse { results: Chat[], metadata:
{ itemsPerPage, totalItems, currentPage, totalPages, hasNextPage,
nextCursor } }`; Chat fields `id, orgId, createdAt, updatedAt,
assistantId, assistant, assistantOverrides, squadId, squad, name,
sessionId, input, stream, previousChatId, messages, output, costs,
cost` — `cost` is "the cost of the chat in USD", `costs` is "the costs
of individual components of the chat in USD" (items are `ModelCost` /
`ChatCost`, each with a numeric `cost`). **No duration field exists
on a Chat** — so chat minutes are always 0, and the response carries
`providers.vapi.chat_minutes_note` saying exactly that. No cost is
ever invented: a chat with no `cost` field and no `costs[]` counts as
$0.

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
3. **Vapi assistant scope — RESOLVED 28 Nov 2026 (two sources).** No
   Vapi assistant id is recorded anywhere in the dashboard (booked
   classification keys off provider only), so the function lists ALL
   Vapi chat sessions in the (clamped) range as Inbound Chat. This org
   runs a single Vapi assistant (A1). The response includes
   `providers.vapi.assistant_ids` (distinct assistant ids seen across
   both endpoints) so a second assistant would be visible immediately.
   Voice calls (`GET /call`) are NOT merged into chat: they are
   reported as `providers.vapi.voice_calls` / `voice_minutes` /
   `voice_cost`. Chats carry no duration, so chat minutes are always 0
   (see `chat_minutes_note`).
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
  "ok": true, "from": "2026-01-01", "to": "2026-11-28",
  "agents": {
    "in":   { "calls": 201, "minutes": 268.4, "cost": 114.94 },
    "out":  { "calls": 108, "minutes": 104.0, "cost": 32.64 },
    "chat": { "calls": 9,  "minutes": 0,     "cost": 1.87 }
  },
  "totals": { "calls": 318, "minutes": 372.4, "cost": 149.45 },
  "providers": {
    "retell": { "configured": true, "calls": 309, "truncated": false },
    "vapi":   { "configured": true, "calls": 0, "truncated": false,
                "assistant_ids": ["…"], "chat_calls": 9,
                "voice_calls": 0, "voice_minutes": 0, "voice_cost": 0,
                "range_clamped": true, "range_start": "2026-11-14T00:00:00.000Z",
                "chat_minutes_note": "Vapi chats carry no duration field, so chat minutes are 0; count and cost come from GET /chat." }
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
- `providers.vapi.calls` is the **voice**-call count from `GET /call`
  (unchanged meaning); `chat_calls` is the chat-session count from
  `GET /chat`. `voice_minutes` / `voice_cost` are the voice-call
  aggregates — they are NOT in `agents.chat` or `totals`.
- `range_clamped: true` means the requested from-date was older than
  Vapi's 14-day retention and Vapi was queried from `range_start`
  instead; Retell always uses the full requested range.
- `agents.chat.minutes` is always 0 (Vapi Chat objects carry no
  duration field); count and cost are real, from `GET /chat`.
- Agent mapping: `in` = Retell after-hours
  (`agent_b254a84319777593f4aef21fb8`); `out` = Retell discharge
  (`agent_e1df7cc31b02cab48208f43969`) + Mona
  (`agent_d1974fda557e3e617c41834eac`); `chat` = Vapi chat sessions
  from `GET /chat` only (NOT voice calls).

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
