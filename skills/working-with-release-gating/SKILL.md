---
name: working-with-release-gating
description: "Use when evaluating whether a release or asset passes its gates, listing the controls a gate requires at a commit, or driving the release lifecycle (status, evidence scan / resync). Covers GET /assets/:asset/gates/policies/controls, the gate attestation summary, GET /assets/releases/:uuid/status, and POST /releases."
---

# Working with Release Gating

## Overview

A **gate** is an enforcement boundary: it bundles required controls (and
chained gates) into one composite pass/fail that gates a production
transition. `working-with-entities` owns the gate *config* read
(`GET /gates/:key` — its definition). This skill owns the **runtime** surface:
evaluating a gate against a real asset at a commit, the gate's attestation
roll-up, and the **release** lifecycle that drives evidence collection and
records the outcome.

Load this skill to answer "does this release pass its gates / why is it
blocked / what does this gate require at this commit." For the attestation
result vocabulary it rolls up, see `working-with-attestations`.

Decision semantics below are **client-observed** — the authoritative pass/fail
logic lives in the backend.

## Gate evaluation (runtime)

```
GET /assets/:asset/gates/policies/controls?timestamp=
GET /assets/children/:asset/gates/policies/controls?timestamp=
GET /console/gates/:gate_entity_key/policies/controls
```

| Endpoint | Use |
|---|---|
| `GET /assets/:asset/gates/policies/controls?timestamp=` | The gates that apply to an asset and the controls each requires **at a point in time** (RFC3339; defaults to now). The runtime view. Add `release=<release uuid>` for an asset that is a member of a release, to also list the gates in scope for that release, each with only the controls it requires of the asset as a member. |
| `GET /assets/children/:asset/gates/policies/controls?timestamp=` | Same, walking a release's child assets (a release bundles many assets). |
| `GET /console/gates/:gate_entity_key/policies/controls` | The **config** view — the controls a gate requires independent of any asset/commit. Contrast with the runtime views above. |

**Observed pass rule.** A gate passes for an asset when every required
control either has no required evidence or has attestations that all resolve
to `pass`, `warn`, `not required`, or excused by an annotation. One required
control with an unannotated `fail` fails the gate. A gate version can instead
list the results it accepts for each control in `passingResults`. That list can
include `not found` for a control with no attestation, and any result outside
the list blocks the gate. A gate with no controls defined reads as
`not found`, not pass. Read the per-control
attestations via `working-with-attestations`; do not infer from `result`
alone (annotations excuse a non-pass).

## Gate attestation summary

```
GET /gates/:gate_id/attestations/summary?limit=&orderBy=&page=&from=&to=&query=&result=&status=&entityVersion=
```

Returns the gate's attestation roll-up as paged records, each with a `result`
and a `status`. The filters are:

- `result` (repeatable, for example `pass` or `fail`) and `status` (for
  example `error`).
- `from` and `to` (RFC3339), and `query`.
- `entityVersion`, to scope to one gate version.
- `commit`, `series_id`, `asset` (an asset UUID), and `branch`, to scope to one
  asset or series.
- `isAnnotated` and `isException`, to filter on excused rows.

`limit` defaults to 100. A gate owner or manager sees every row. Anyone else
sees only the rows for assets they can read. The response is either a bare
array (legacy) or an `{ items, pagination }` envelope. The `result` / `status` values are the
attestation vocabulary owned by `working-with-attestations`.

## Release lifecycle

```
POST /releases
GET  /assets/releases/:uuid/status
PATCH /assets/releases/:uuid/status
PATCH /assets/releases/:uuid
POST /assets/releases/:uuid/evidence/scan
POST /assets/releases/:uuid/evidence/resync
POST /assets/releases/:uuid/evidence/modifiers
GET  /evidence/assets/release/:uuid/links/snapshot
```

| Endpoint | Use |
|---|---|
| `POST /releases` | Create a release (a versioned bundle of assets to gate). Optional `baseRepository` (UUID of an existing repository asset) names the one repository the release belongs to; a non-repository value is a 400. |
| `GET /assets/releases/:uuid/status` | The release's lifecycle state and approval. Returns `releaseUuid`, `identifier`, `status` (the release's lifecycle status property, capitalized, for example `Pending`, `Approved`, `Released`), `approvalState`, optional `approvalResult`, and the release's approval `tickets`. It does not return per-gate results. Use the gate evaluation endpoints for those. A gate with `updatesReleaseStatus` set also moves the status. When such a gate fails, an open release moves to `Blocked`. A blocked release returns to `Pending` once every such gate passes. Gating never moves a closed release (`Released`, `Canceled`, `Rejected`, `Failed`). |
| `PATCH /assets/releases/:uuid/status` | Move the release to another status. Body `{ "status": "..." }`; returns the updated status response. Release owners can transition freely; application owners who are resolved approvers on the release's ticket are limited by the ticket's state and result; anyone else is refused. Cancel and reject close the approval ticket; moving back to pending reopens it. |
| `PATCH /assets/releases/:uuid` | Batch-update a release in one transaction: optional `status`, `baseRepository` (the uuid of the one repository asset the release belongs to; empty string clears it; any other write of it is refused), `jiraVersions` (fix-version assets to attach) and `jiraIssues` (issue property upserts). All-or-nothing; returns per-item `applied` flags. |
| `POST …/evidence/scan` | Trigger evidence collection for the release (the release uuid or identifier). |
| `POST …/evidence/resync` | Re-pull evidence (e.g. after a late attestation lands). |
| `POST …/evidence/modifiers` | Apply evidence modifiers (overrides / annotations) to the release. |
| `GET /evidence/assets/release/:uuid/links/snapshot` | The release's assets with their controls and attestations — the data behind the per-asset pass/fail cards. |

## Workflow — "is this release blocked?"

1. Resolve the release's assets + commit (`…/links/snapshot` or the release
   record).
2. For each asset, `GET /assets/children/:asset/gates/policies/controls`
   to learn the required controls per gate.
3. Fetch each required control's attestation for that asset/commit (see
   `working-with-attestations`).
4. A gate is blocked if any required control has no passing attestation.
   Passing means `pass`, `warn`, `not required`, or excused. If the gate
   version lists `passingResults` for the control, passing means a result in
   that list instead. A control with no attestation counts as `not found`.
   Report each failing control, not only the gate.

## Edge cases

### Evidence not yet scanned
A release with no evidence yet has no attestations to roll up — `scan` first,
then read status. Don't report "fail" for a release that simply hasn't been
evaluated.

### Runtime gate endpoints are point-in-time, not commit-keyed
The runtime gate endpoints take `timestamp` (default: now) and ignore `commit`.
They list the required controls only; the asset's actual pass/fail comes from
the attestations you fetch for the commit you mean.

### Annotation overrides
A failing control excused by an annotation passes the gate. Reflect the
annotation in any "why did this pass?" explanation.

## See also

- `working-with-attestations` — the per-control results this skill rolls up.
- `working-with-asset-series` — picking the series the attestation reads for a gate check query.
- `working-with-entities` — the gate **config** read (`GET /gates/:key`) and the draft/approval flow for editing gates.
- `working-with-indexes` — gates scope their variations with indexes.
- `using-fianu-best-practices` → FIANU.md §Gates / §Releases — enforcement semantics and the release model.
