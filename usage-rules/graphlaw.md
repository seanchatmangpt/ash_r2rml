# graphlaw_ex wiring

AshR2RML runs its RDF/SPARQL law through `graphlaw_ex` v26.11.25. Boundaries below are read
from `lib/`; a capability not listed here is not wired.

## Dependency

`mix.exs` resolves `graphlaw_ex` through `graphlaw_ex_dep/0`: by default the relative path dep
`../graphlaw/graphlaw_ex` (override with `ASH_R2RML_GRAPHLAW_EX_PATH`; CI checks graphlaw out
into `_graphlaw/` and sets it); with
`ASH_R2RML_HEX_DEPS=1` the Hex requirement `{:graphlaw_ex, "~> 26.11.25"}`. Publish order is
graphlaw_ex, then ash_r2rml, then ash_a2a. Do not hand-edit `priv/graphlaw.pins` from docs.

## Wired surfaces

| Concern | Module | graphlaw_ex surface |
|---|---|---|
| Supervision | `AshR2RML.Application` | `GraphlawEx.Pool` under `AshR2RML.Supervisor`; `GraphlawEx.KillSwitch.Server` only when `:kill_switch_path` is set |
| Typed ops | `AshR2RML.Graphlaw` | `GraphlawEx.Capability.Dispatch.run`, `Capability.Graph.*` (canonicalize, digest, equivalent?, union, diff, intersection) |
| SPARQL | `AshR2RML.SPARQL.Local`, `SPARQL.GraphlawResult` | `Capability.Sparql`, `Result.Sparql` |
| N-Quads / render | `AshR2RML.NQuads`, `AshR2RML.R2RML` | `Result.Parse`, `Result.Convert`, `Result.Canonical` |
| Admission | `AshR2RML.Law` | `Result.Admitted` |
| Publication authority | `AshR2RML.Security.authorize_publication/3` | `Authority.authorize/2`, `KillSwitch.check/1` |
| Errors | `AshR2RML.Error`, `AshR2RML.Graphlaw.translate/1` | `GraphlawEx.Refusal`, `Capability.Refusal`, `Error.wrap`, `Error.Class` |
| Limits | `AshR2RML.Graphlaw.limits/1`, `QueryBuilder` | `WasmConfig.limits`, `Capability.Limits` (default `max_rows` from `:duckdb_max_chunk_rows`) |
| Registry / pins | `mix ash_r2rml.verify_pins`, `mix ash_r2rml.generate_docs` | `Capability.Registry`, `WasmConfig.pinned/manifest` |

## Configuration

Application env keys read by `AshR2RML.Application.graphlaw_env/1`:

- `:graphlaw_lease_policy` - `:required` or `:none_allowed`. Absent means the graphlaw_ex
  default, `:required`.
- `:kill_switch_path` - non-empty path enables the kill-switch server; revocation always
  wins over a valid lease.

## Rules

- Call `AshR2RML.Graphlaw.run/3` or the typed helpers, never the pool or wasm directly.
- Publication requires a lease at or above the ceiling (default `:select`). A missing or
  under-ceiling lease is `:REFUSED_LEASE_REQUIRED`.
- Engine failures surface as `%AshR2RML.Error{}`; use `AshR2RML.Error.graphlaw_class/1` and
  `retryable?/1`, do not pattern-match raw engine terms.
- Concurrency of OBDA workers is bounded by `GraphlawEx.Pool`; do not add a second gate.
