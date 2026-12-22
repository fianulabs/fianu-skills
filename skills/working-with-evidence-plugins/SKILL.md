---
name: working-with-evidence-plugins
description: Use when picking a plugin to source evidence from or discovering its evidence schema. Covers the plugin catalog (SAST, SCA, container scanning, SBOM, signature, DAST, IaC, testing, deployment, pipeline, code review, access control) and GET /controls/:key/schemas.
---

# Working with Evidence Plugins

## Overview

Fianu plugins are evidence sources — they emit notes with structured
payloads that controls evaluate against policy. When designing a new
control or routing an existing control's evidence, an agent needs to (a)
pick the right plugin and (b) understand the shape of that plugin's
evidence so the Rego rule can reference it correctly.

This skill is the canonical home for plugin selection and schema discovery.

## The plugin catalog

The catalog of supported plugins by category lives in
`references/plugin-catalog.md`. Load that file when picking a plugin for a
new control.

## Schema discovery

Once a candidate plugin is chosen, discover its evidence schema:

```
GET /controls/:entity_key/schemas?producer={relationPath}
```

`:entity_key` must be an existing control, and the response covers only the
relations (subscriptions) that control already has. `producer` filters them
by the relation's path (the catalog's "Relation path" column, not the plugin
name), so a relation the control does not subscribe to returns an empty list.
Add the subscription to a draft control first.

To see a producer's evidence shape before any control exists, use the
control-free sample instead:

```
GET /plugins/:relationPath/sample
```

`:relationPath` is the catalog's "Relation path" value. The response is one
generated sample occurrence (`schema`, `sampleOutput`, `fields`), untransformed
by any control mapping. It returns 404 when no plugin publishes that path or
the plugin publishes no schema for it.

The response lists the field paths and types available in the plugin's
evidence output (the `input.detail.*` shape that Rego rules reference). Use
these field paths to write the Rego rule via `writing-rego-rules`.

## Selecting a plugin

Decision procedure:

1. Identify the requirement's evidence type — code quality, dependency
   vulnerabilities, container image scan, SBOM presence, signature, runtime
   vulnerabilities, IaC, test results, deployment records, CI/CD execution,
   pull-request review, branch protection, etc.
2. Map evidence type to a plugin category via `references/plugin-catalog.md`.
3. If multiple plugins satisfy the category, prefer the plugin whose schema
   fields best cover the requirement (fewest gaps). Run schema discovery
   for each candidate (subscribed on a control, see above) and compare.
4. If no plugin in the catalog covers the evidence, recommend an
   **API-sourced control** (custom integration). The control subscribes to
   an `api` event source rather than a `plugin` source. See
   `using-fianu-best-practices` → FIANU.md §Controls > Choosing Sources.

## Edge cases

### Plugin in catalog but not deployed in target environment

The catalog reflects what the platform ships; whether a specific tenant
has the plugin enabled is a deployment question. Schema discovery against
a plugin that is not available returns per-relation errors: HTTP 400 when
every relation failed, 207 when only some did, 200 when all succeeded. In that case,
escalate to a human or recommend enabling the plugin.

### Multiple plugins satisfying the same category

Prefer the plugin already configured for the target organization (visible
via the platform admin UI). Do not silently pick a plugin the tenant has
not opted into.

## See also

- `references/plugin-catalog.md` — full plugin catalog by category.
- `writing-rego-rules` — for mapping discovered schema fields onto Rego.
- `using-fianu-best-practices` → FIANU.md §Choosing Sources — when an
  API-sourced control is more appropriate than a plugin-sourced one.
