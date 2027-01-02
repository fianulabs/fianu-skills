---
name: working-with-indexes
description: "Use when reading, creating, previewing, or archiving Fianu indexes via /entities/indexes — the materialized CEL asset scopes that gates and policy criteria reference. Covers list / get / members / examine, draft preview vs saved preview, the recompute lifecycle, and the typed F_72xxx errors."
---

# Working with Indexes

## Overview

An **index** is a named, reusable asset scope defined by CEL expressions over
an asset type — "all production repositories", "every module owned by an
engineering team". Policies and gates reference an index by `path` or `id`
instead of repeating CEL, and the platform **materializes** the member set
asynchronously via a worker. Inline policy/gate criteria also auto-spawn a
private index behind the scenes.

This skill is the canonical home for the index entity's **live HTTP surface
and compute lifecycle**. It does NOT own how you *author* an index from
source: the YAML file shape lives in `deploying-entities-yaml`, the
`fianu_index` Terraform resource in `deploying-entities-terraform`, and the
CEL expression language in `writing-cel-expressions`.

Response shapes are **client-observed**.

## Read endpoints

```
GET /entities/indexes?entityStatus=&recomputeStatus=&assetTypePath=&indexType=&page=&limit=&includeArchived=
GET /entities/indexes/:key?includeArchived=
GET /entities/indexes/:key/members?page=&limit=
GET /entities/indexes/:key/examine
POST /entities/indexes/:key/refresh
```

| Endpoint | Use |
|---|---|
| `GET /entities/indexes` | List/filter indexes. Filters: `entityStatus` (`active` \| `archived`), `recomputeStatus` (`current` \| `stale` \| `computing` \| `error`), `assetTypePath`, `indexType`, `includeArchived`. The list shows only public indexes by default; pass `visibility=` to narrow to one value or `includeHidden=true` to include the private ones. |
| `GET /entities/indexes/:key` | Fetch one (with its compute state). `:key` is a UUID **or** a path — the backend routes on `IsValidUUID`, so forward the segment unchanged. |
| `GET /entities/indexes/:key/members` | The assets the worker has matched to this index (paged). |
| `GET /entities/indexes/:key/examine` | Ops-triage detail. **Not** part of the user-facing surface — use only for debugging. |
| `POST /entities/indexes/:key/refresh` | Force an inline recompute of the index; use to clear a stuck `error` state and surface the underlying error. |

## Write endpoints

```
POST   /entities/indexes
PATCH  /entities/indexes/:key
DELETE /entities/indexes/:key
POST   /entities/indexes/:key/refresh
```

- `POST` body is the StandardEntity envelope (the same shape the entity
  mappers produce). `POST` and `PATCH` return the bare index with its compute
  state, the same shape as `GET /entities/indexes/:key`.
- `PATCH` and `DELETE` are admin-only; `POST` needs create permission on indexes.
- `DELETE` is a **soft-delete / archive**, not a hard delete. It returns
  `{"status":"archived"}`, or 404 when no index matches the key.
- `POST .../refresh` recomputes an index inline and is admin-only. Use it to
  clear a `stale` or `error` state instead of waiting for the worker. It
  returns `{"status":"refreshed"}`. It returns `{"status":"raced"}` when the
  index changed during the refresh and the result was discarded. After
  `raced`, call it again.

`POST` and `PATCH` write the index directly as the active, published version —
they open no approval ticket. `POST` always sets `kind` to `write`, whatever the
body says.

## Preview — drafts vs. saved

Two distinct preview paths; pick by whether the index is saved yet:

```
POST /entities/indexes/preview                     ← UNSAVED drafts (compile-only)
GET  /entities/indexes/:key/preview/assets?page=&limit=&search=   ← SAVED index
```

| Path | When | Notes |
|---|---|---|
| `POST /entities/indexes/preview` | Previewing an unsaved expression set. | Compiles the CEL and matches assets live. **Pagination goes in the request body** (`page`, `limit`). The route ignores a query string. The body fields are `expressions`, `assetTypePath`, and `combineWith`, plus the optional `page`, `limit` (default 100, max 1000), and `search`. Do not send an empty `search`. The match drops criteria fields that exist only at evaluation, such as `$series.*`, so the preview lists every asset that the rest of the criteria matches. |
| `GET /entities/indexes/:key/preview/assets` | Previewing a **saved** index. | Reads the worker-materialized members — no CEL re-translation. Same `{ items, pagination }` envelope as the draft preview. |

## Compute lifecycle

An index is materialized asynchronously, so it carries a recompute state:

| `recomputeStatus` | Meaning |
|---|---|
| `current` | Members are up to date. |
| `stale` | Source changed; recompute pending. |
| `computing` | Worker is matching now. |
| `error` | Recompute failed (see `examine`). |

`visibility` is `private` for the auto-created indexes that back inline
policy/gate criteria, vs. named indexes authored from source. `kind` is
server-controlled — `POST /entities/indexes` forces user indexes to `write`;
`default` (the per-asset-type catch-all) and `write-ahead` are reserved (see
`deploying-entities-yaml`).

## Typed errors (preview)

| Code | HTTP | Meaning |
|---|---|---|
| `F_72006` IndexReferenceNotFound | 404 | No index at that key. |
| `F_72007` IndexReferenceArchived | 422 | Index exists but is archived. |
| `F_72008` IndexRecomputeError | 422 | Members couldn't be computed. |
| `F_40008` InvalidPreviewPagination | 400 | Bad `page`/`limit`. |

## Edge cases

### Draft preview pagination ignored
If draft preview returns the wrong page, you sent pagination in the query
string — it must be in the **body**.

### `:key` as UUID or path
Both resolve. A path key does not need encoding beyond normal URL rules.

## See also

- `writing-cel-expressions` — the CEL dialect an index's expressions are written in.
- `deploying-entities-yaml` — the on-disk index file shape (`expressions[].source`, `combineWith`).
- `deploying-entities-terraform` — the `fianu_index` resource.
- `working-with-release-gating` and `working-with-entities` — gates and policy criteria that reference indexes.
- `using-fianu-best-practices` → FIANU.md §Policy Layering — how indexed scopes compose.
