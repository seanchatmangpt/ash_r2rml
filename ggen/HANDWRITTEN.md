<!--
SPDX-FileCopyrightText: 2026 ash_r2rml contributors
SPDX-License-Identifier: MIT
-->

# HANDWRITTEN

Inventory of handwritten versus projected files for the graphlaw integration (26.11.25).

## Projected

- `priv/graphlaw.pins` is the only projection target. `ontology/projection-target.ttl` binds it
  and `scripts/ggen_sync.sh` is the sync entry point.
- Current state: `ggen.toml`, `ggen.lock` and `ontology/.staged/` do not exist in the repo.
  `scripts/ggen_sync.sh` stages into `ontology/.staged/` only while it runs, and it refuses
  with `REFUSED(sync:failed)` when `ggen sync run` fails. Until a sync is configured,
  `priv/graphlaw.pins` is hand-pinned, and `mix ash_r2rml.verify_pins` checks it against
  graphlaw_ex's live values.

## Handwritten

Every file under `lib/` is handwritten. The graphlaw-integration files are:

- `lib/ash_r2rml/application.ex`
- `lib/ash_r2rml/graphlaw.ex` (adapter over `GraphlawEx.Pool`)
- `lib/ash_r2rml/law.ex` and the receipt closure
- `lib/ash_r2rml/sparql.ex`
- `lib/ash_r2rml/sparql/graphlaw_result.ex`
- `lib/ash_r2rml/sparql/local.ex`
- `lib/ash_r2rml/obda.ex` and `lib/ash_r2rml/obda/*` (adapter, preflight, result, worker)
- `lib/ash_r2rml/query_builder.ex` and `lib/ash_r2rml/query_builder/*`
  (plan, pushdown, modifiers, lowering, verification)
- `lib/ash_r2rml/delta.ex`
- `lib/mix/tasks/ash_r2rml.verify_pins.ex`
- `scripts/ggen_sync.sh` (dev-only)

`GraphlawEx.Capability` (API/Dispatch/Registry), `Result.*`, `Refusal`/`Error`, `Authority`
(leases, default `:required`), `KillSwitch`, `Host`/`Pool`, `Introspection` and the telemetry
catalog are not duplicated; call `GraphlawEx.*` directly. The graphlaw_ex dependency is a path
dep during lane work (`ASH_R2RML_GRAPHLAW_EX_PATH`, default `../graphlaw/graphlaw_ex`); the
coordinator swaps it to a git or Hex dep at integration. Projected pins are unchanged by that
swap.

## See Also

- `scripts/ggen_sync.sh`
- `ontology/projection-target.ttl`
- `priv/graphlaw.pins`
