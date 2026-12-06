<!-- 
SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>

SPDX-License-Identifier: MIT
-->

# Change Log

All notable changes to this project will be documented in this file.
See [Conventional Commits](Https://conventionalcommits.org) for commit guidelines.

<!-- changelog -->

## v26.11.25

The version is the `@version` in `mix.exs`; entries are read from the code on disk.
Items marked UNVERIFIED have source present but no test run by the docs lane.

### graphlaw_ex v26.11.25 wiring (docs lane; behaviour read from `lib/`, tests not run by this lane):
* Typed ops via `AshR2RML.Graphlaw` / `GraphlawEx.Capability.Dispatch`; typed `Result.*` structs in
  SPARQL, N-Quads and renderers; `GraphlawEx.Refusal` and `Error.Class` mapped into `AshR2RML.Error`.
* `GraphlawEx.Pool` supervised by the application; optional `GraphlawEx.KillSwitch.Server`
  (`:kill_switch_path`); `:graphlaw_lease_policy` defaults to graphlaw_ex `:required`.
* Publication authority via `Authority.authorize/2` + `KillSwitch.check/1`; default `max_rows`
  from `Capability.Limits`; `Capability.Registry` read by `verify_pins` and `generate_docs`.
* Dependency: see the V2611-250 entry below and `usage-rules/graphlaw.md`.

### V2611-250 / V2611-074 (UNVERIFIED: no mix run by the authoring lane):
* V2611-250: `mix.exs` no longer hard-codes `/Users/sac/graphlaw/graphlaw_ex`; `graphlaw_ex_dep/0`
  uses `../graphlaw/graphlaw_ex` (override `ASH_R2RML_GRAPHLAW_EX_PATH`), or the Hex requirement
  `~> 26.11.25` when `ASH_R2RML_HEX_DEPS=1`. Publish order: graphlaw_ex, ash_r2rml, ash_a2a.
* V2611-074: `AshR2RML.OBDA.InMemory` now checks the join parent column for `sensitive?: true`
  on the parent resource (`REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION`); a non-Ash parent is
  skipped, not a crash.

### V2611-060 (docs; UNVERIFIED: nothing run):
* Path-dep swap procedure: default is a path dep from `ASH_R2RML_GRAPHLAW_EX_PATH`, else
  `../graphlaw/graphlaw_ex`; `ASH_R2RML_HEX_DEPS=1` selects `{:graphlaw_ex, "~> 26.11.25"}`.
  Publish order: graphlaw_ex, ash_r2rml, ash_a2a. Documented in `README.md` and
  `usage-rules/graphlaw.md` (both already state the relative path and the override).

## Unreleased

Everything below predates the v26.11.25 heading and is unreleased.

### GraphLaw executor (Stage 1-3, verified by the local suite, not yet by CI):
* SPARQL runs on the GraphLaw engine (`AshR2RML.SPARQL.Local` -> `Graphlaw.run("sparql")`,
  results via `AshR2RML.SPARQL.GraphlawResult`); the engine's default graph is not the union of
  named graphs, so `InMemory.materialize_quads/2` writes every triple to both.
* Removed: `SPARQL.Protocol` (HTTP endpoint client), `GraphQuery`, `GraphAlgebra`, the
  `:rdf`, `:sparql`, `:sparql_client` deps, and SPARQL.ex-algebra pushdown (`Lowering` always
  falls back; `:pushdown` is accepted and ignored). `InMemory.materialize/3` returns a `MapSet`
  of native triples; `Delta` digests are `blake3:` ids from the engine `canonical` op.
* New: `AshR2RML.Graphlaw` (authority-gated seam via `Dispatch.run/3`), `AshR2RML.Law`
  (receipt-chain closure over `R_proj`), `priv/graphlaw.pins` + `mix ash_r2rml.verify_pins`.
* Elixir floor is now `~> 1.18`; `ash >= 3.38.0` (requires `default_string_length_count`).

### graphlaw_ex dependency (UNVERIFIED until publish):
* `graphlaw_ex` is declared in `mix.exs` via `graphlaw_ex_dep/0` (path dep by default, Hex
  requirement under `ASH_R2RML_HEX_DEPS=1`); WASM fallback is
  `GraphlawEx.WasmConfig.wasm_path/0` (run `mix graphlaw_ex.fetch`); `%GraphlawEx.Error{}`
  from `Pool.request/2` is translated to `%AshR2RML.Error{}`.
* graphlaw_ex default `:lease_policy` is `:required`; lease-less `law` requests
  forwarded via `AshR2RML.Graphlaw.request/2` are refused unless the caller sets
  `config :graphlaw_ex, lease_policy: :none_allowed` or presents a signed lease. No `lib/`
  change; `lib/` sends no `law` request itself. Docs only, nothing run.
* New upstream refusal codes `RECEIPT-IRI-INVALID`, `LeaseRequired`, `hook-refused` are not named
  in `lib/ash_r2rml/graphlaw.ex` `map_code/1`; unmapped codes become `REFUSED_WORKER_CRASHED`.

### Audit closure (red-before-green, 44 + 31 findings):
* `OBDA.query/3` returns `%AshR2RML.Error{}` for every refusal; invalid options are
  `REFUSED_INVALID_OPTION`, `authorize?: false` without `allow_unauthorized` is
  `REFUSED_UNAUTHORIZED`. `Error.new/2` keeps the code and hint when a message is given.
* Worker concurrency slot leak fixed (guardian traps exits); acquire is lock-free.
* Required-pagination reads honour pushed-down OFFSET; reference joins are hash-indexed.
* Unsupported `ORDER BY` expressions are refused instead of silently left unsorted.
* `QueryBuilder.build_ash_query/3` and `pushdown_query/4` return `{:ok, query} | {:error, _}`.
* ETS resources with an explicit `ets do table ... end` infer their logical table.
* `Parity`, `Delta` and `NQuads` refuse oversized input by default (1,000,000 items, 64 MiB;
  `:max`, `:max_bytes`, `:infinity` opt-out). `SPARQL.Local` applies the row
  bound inside the worker (`SPARQL.Protocol` was since removed). `Resource.Persist` runs after every non-AshR2RML transformer.
* Known gaps: Credo not clean; no external OBDA engine verified;
  `max_heap_size` does not bound refc binaries.

### Audit fixes (errors, Spark, packaging):
* `AshR2RML.Refusal` and `AshR2RML.Error` are `Splode.Error` exceptions; refusal codes map to the
  Ash classes `:forbidden`, `:invalid` and `:unknown` (`AshR2RML.Refusal.class_for/1`). Catalog
  hints name the real options `max_rows`, `max_heap_words`, `timeout_ms`.
* The Persist transformer returns `Spark.Error.DslError` with `module`, path `[:r2rml]` and the
  refusal code plus evidence, and runs after every `Ash.Resource.Transformers.*` transformer.
* `Resource.Info` no longer rescues load faults: a module that cannot be loaded refuses with
  `REFUSED_INVALID_OPTION` (`evidence.reason: :module_unavailable`) instead of reading as unmapped;
  the domain verifier reports an uncompiled member instead of skipping it.
* `Compiler.compile/2` refuses options and non-module input with `REFUSED_INVALID_OPTION`; the
  closure worklist is a queue that drops seen resources before enqueuing. The cutover helpers
  moved from `AshR2RML.Compiler` to `AshR2RML.CompilationReceipt`.
* Hex package ships `ash_r2rml.install` and `ash_r2rml.render`; `mix ash_r2rml.render` loads
  compiled-but-unloaded modules in a fresh VM.

### Features:
* Named graphs: `graph "iri"` (resource scope) and `graph "iri", scope: :subject` in the `r2rml`
  section compile to constant `GraphMap`s. `AshR2RML.NQuads.serialize/1` emits canonical N-Quads
  (sorted bytewise, deduplicated, `\n`-terminated, blank nodes refused with
  `REFUSED_INVALID_TERM_MAP`). `AshR2RML.OBDA.Result.quads/1` returns the canonical quad view.
* Money composites: `AshR2RML.Money.project/2` projects a `Decimal` or Money-shaped struct to a
  `monetary_amount_class/0` node with an `xsd:decimal` amount (never a float) and an ISO 4217
  currency IRI. AshMoney/ex_money are optional (recognized by struct shape). Other values refuse
  with `REFUSED_UNMAPPED_DATATYPE`. DSL wiring of money attributes: UNVERIFIED.
* Temporal intervals: `temporal start_attribute: ..., end_attribute: ...` projects to
  `time:hasBeginning` / `time:hasEnd` as `xsd:dateTime`. Date-only types refuse with
  `REFUSED_INVALID_TERM_MAP`; `Ash.Type.Range` attributes refuse with `UNSUPPORTED_ASH_TYPE`
  (declare separate start/end attributes instead).
* AshCloak enclave guard: `AshR2RML.Security` detects `cloak` attributes by Spark introspection
  (no `ash_cloak` dependency) and refuses plaintext projection. A cloaked attribute is admitted
  only as an opaque `urn:sha256:` pointer; subject, graph, object-template and reference-join
  maps touching it refuse.
* Strict domain mode: `use Ash.Domain, extensions: [AshR2RML.Domain]` with
  `r2rml_domain do strict? true end` rejects blank-node subject maps and class, predicate or
  graph IRIs outside `allowed_iri_prefixes` (default `AshR2RML.Domain.default_allowed_prefixes/0`).
  Non-strict domains are unchanged.

### Packaging & docs:
* Hex package excludes all Mix tasks (`lib/mix/` is rejected in `mix.exs`), so `ash_r2rml.install`,
  `ash_r2rml.render` and `ash_r2rml.generate_docs` are repository-only; `test/hex_package_test.exs`
  asserts the file list. Execution of that test: UNVERIFIED.
* `ash_r2rml.install` targets `~> 26.11`, uses non-bang `find_and_update_module/3`, and its
  templates use only public IRIs. `ash_r2rml.render` compiles (not `app.start`), parses args with
  `OptionParser`, and resolves modules without minting atoms. Compile and run: UNVERIFIED.
* The `sobelow --skip` alias is kept in `mix.exs` (a contract test asserts it). Docs use the single `AshR2RML.Resource` extension and
  public namespaces only.

### Wave-2 hardening:
* Rescues narrowed in `AshR2RML.OBDA`, `AshR2RML.OBDA.InMemory` and the SPARQL modules; the
  remaining ones are for programmer errors, not for hiding read failures.
* Failed Ash reads classify to the typed refusal `REFUSED_READ_FAILED` (details carry the class).
* `AshR2RML.OBDA.Worker` is guardian-linked: a guardian process monitors caller and worker and
  kills the worker if the caller dies; the worker is never linked to the caller.
* `max_rows` is enforced per named-graph execution, and the merged `GRAPH ?g` solution set is
  bounded too (`REFUSED_RESULT_LIMIT_EXCEEDED`).

### Known gaps (accepted):
- The in-process engine silently ignored VALUES, sub-SELECTs and property paths; `OBDA.query/3` now refuses them
  (`REFUSED_UNSUPPORTED_SPARQL_FEATURE`). ETS is private-by-default, so actor/tenant equivalence has no ETS reference.
- `AshR2RML.OBDA.InMemory.query*` (the raw engine) does not apply SPARQL `ORDER BY`/`LIMIT`/`OFFSET` row semantics; the OBDA envelope
  (`AshR2RML.OBDA.query/3`) applies them. The cross-layer court compares raw-engine rows order-insensitively.
- The reference-pass `emitted > max_triples` guard in `InMemory` is redundant with the read-time triple budget in the
  current fixtures (mutation M16a was equivalent and retired); no test isolates it.
- Gate extractor holes (split schemes such as a mid-word concat, non-listed foreign schemes) stay accepted.
* Runtime deps are `ash`, `spark`, `rdf`, `sparql`, `sparql_client`, `jason`, `telemetry` (plus
  optional `igniter`) because RDF and SPARQL handling need them.
* Sobelow is not verified clean for Mix tasks: `lib/mix` contains no `load_file` call (grep), only
  `File.write!` in `ash_r2rml.generate_docs`; the reported finding is UNVERIFIED against a run.
* The public-namespace gate allows IRIs in endpoint-URL test files by host pattern
  (`test/public_namespace_gate_test.exs`, `@endpoint_host`).
* `mix credo --strict` is not clean.
* No external OBDA engine is verified; `OBDA.InMemory` and `SPARQL.Local` are the evidence.
* SSRF DNS-rebind window in the SPARQL protocol client: host vetting resolves before the request,
  so a rebind between vetting and connect is not closed (use a pinned-IP URL on hostile networks).
* `.dialyzer_ignore.exs` uses file-wide ignores by file and warning class (Unnecessary Skips: 4).
* `max_heap_size` does not bound reference-counted (refc) binaries.
* A `GRAPH ?g` merged result is bounded by `max_rows` only after per-graph execution completes.
* `sparql_client` `follow_redirects: n` with n > 0 does not re-vet redirect hops through
  `Host.vet_host`; only the initial host is vetted. The default (0) holds.
* DNS-rebind window between `Host.vet_host` and the `SPARQL.Client` connect (see above); the
  connection is not pinned to the vetted IP.
* The public-namespace gate scans only `.ex`/`.exs` files under `lib/` and `test/`, and exempts every
  foreign-scheme and endpoint-host pattern inside the five endpoint test files
  (`@endpoint_test_files`).
* Cross-layer courts (`test/cross_layer_equivalence_test.exs`, `test/cross_layer_equivalence_all_test.exs`)
  compare ETS, a manual-read resource, CSV and SQLite; Postgres is excluded by default
  (`exclude_postgres_by_default!`) and runs only under `:postgres`. The all-layer court covers one
  50-row Person query. Mnesia, embedded and MySQL are not in these courts.

### Frozen handoff contract (downstream `ash_graphlaw` / `ash_affidavit`):
* Deterministic R2RML: the same resources render byte-identical Turtle.
* Canonical N-Quads: `AshR2RML.NQuads` output is invariant under input order.
* Invertible subject codec: `AshR2RML.Subject.to_iri/2` and `from_iri/2` invert exactly or refuse
  (`REFUSED_MISSING_SUBJECT_KEY`, `REFUSED_INVALID_SUBJECT_IRI`, `REFUSED_NON_INVERTIBLE_TEMPLATE`).
* Result envelope digest: SHA-256 over `frame(r2rml_ttl) <> frame(sparql) <> frame(bindings)`,
  `frame(b) = <<byte_size(b)::unsigned-big-64>> <> b`, bindings via
  `:erlang.term_to_binary(rows, [:deterministic])`; see `AshR2RML.OBDA.Result`.

## v26.11.24 (2026-11-24)

Zero-Java, zero-JDBC release with bounded, Ash-mediated OBDA. `AshR2RML.OBDA.InMemory` is the sole
runtime OBDA backend; the Ontop/JDBC adapter is removed. Runtime deps: `ash`, `spark`, `rdf`, `sparql`,
`sparql_client`, `jason`, `telemetry`; `igniter` optional.

### Breaking changes:
* Stripped to the core: `r2rml`/`rdf` DSL, mapping IR, R2RML rendering, typed refusals, and OBDA
  (`AshR2RML.OBDA.InMemory`, `AshR2RML.SPARQL.*`).
* Removed the Ontop/JDBC adapter (`AshR2RML.OBDA.Ontop`, `OntopConfig`, compliance catalog, live
  crowns, docker harness, bench, CI `obda` job): the Hex tarball contains zero Java, JDBC, Ontop,
  jar or Docker files. Recoverable from commit `26f5f49`.
* Removed (recoverable from commit `5defc87`): ontology-first ingestion/admission/semantic types,
  ggen packs and runtime, GraphQL projection, Reactor steps/pipeline, OCEL telemetry, knowledge
  hooks, VKG, DfCM, production admission, JSON-LD.
* `AshR2RML.Compiler.compile/2` accepts Ash resources (or domains) only; profile maps are no
  longer compiled.
* The `AshGraphql` auto-extension is no longer added by `AshR2RML.Resource`.
* Removed deps: `ash_graphql`, `absinthe`, `json_ld`, `ash_state_machine`, `ex_check`.
  `reactor` arrives through `ash`; `simple_sat` and `benchee` are test/dev only.

### Features:
* `AshR2RML.OBDA.query/3` envelope: `%Result{bindings, triples, stats, digest}` with canonical
  ordering, SHA-256 digest, and `:telemetry` (`[:ash_r2rml, :obda, :query, :start | :stop | :exception]`).
* `AshR2RML.OBDA.Worker`: each query runs in a disposable process with `max_heap_size` (kill),
  `timeout_ms`, and typed `REFUSED_MEMORY_LIMIT_EXCEEDED` / `REFUSED_QUERY_TIMEOUT`.
* Bounds in `OBDA.InMemory`: `max_rows` (read limited to `max_rows + 1`), `max_triples`; the triple
  bound clamps the single read from guaranteed triples per row, so oversized graphs refuse early.
* Constant-subject point lookups push down to `Ash.Query` (1 row read); `OBDA.Preflight` prunes
  resources the actor cannot read (`stats.resources_pruned_by_policy`) and refuses missing tenants.
* `AshR2RML.Error` (code, resource, field, SPARQL clause, hint, details), `AshR2RML.Action.Query`,
  `AshR2RML.QueryBuilder`, `AshR2RML.Domain` verifier, `Resource.Info.fetch_mapping/1` and `mapped?/1`.
* `Subject.from_iri/2` casts through `Ash.Type.cast_input/3` and applies constraints; typed
  `REFUSED_MISSING_SUBJECT_KEY`, `REFUSED_INVALID_SUBJECT_IRI`, `REFUSED_NON_INVERTIBLE_TEMPLATE`.
* `property` mappings on calculations and aggregates; `NewType`, enum and atom `one_of` datatypes.
* Declared datatypes now materialize typed literals (numeric/temporal FILTER and ORDER BY were wrong before).
* `OBDA.query` forwards `max_rows`/`max_triples`; `AshR2RML.Capability` probes `Ash.DataLayer.can?/2` so
  layers without pushdown still get bounded reads; SPARQL ORDER BY/LIMIT/OFFSET applied by the envelope.
* IRI object templates over non-attribute fields are refused (no calculation leakage into IRIs).
* Template/constant `:iri` object maps now emit real IRIs; other template/constant object maps
  refuse with `UNSUPPORTED_TERM_TYPE` instead of silently becoming literals.

* **`AshR2RML.Subject`**: `to_iri/2`, `from_iri/2` (strict unreserved percent-encoding),
  `iri_only?/1`, `check_iri_only/1`; typed refusals for non-template and invalid terms.
* **Domain compilation**: `AshR2RML.Compiler.compile/2` accepts an `Ash.Domain` and expands it to
  its AshR2RML-mapped resources; `AshR2RML.Resource.Info.domain_resources/1`.
* **`mix ash_r2rml.render`** task; `mix ash_r2rml.install` emits a valid starter block; DSL
  `describe`/`examples` on entities; generated cheat sheet under `documentation/`.
* **Datatypes**: `Ash.Type.get_type/1` resolution, `Ash.Type.NewType` unwrapping, `UUIDv7` and
  `Module` mappings. `Ash.Type.Range` and unmapped types still refuse.
* **SPARQL protocol client**: scheme/host validation, private-network guard
  (`allow_private_network`), timeout, `:max_rows` bound (`REFUSED_RESOURCE_BOUND`).
* **Safe introspection**: Postgres table info resolved dynamically, so non-Postgres resources and
  consumers without `ash_postgres` compile and map without warnings.

* General root-resource pushdown into `Ash.Query`, with a `pushdown: false` opt-out.
* Attributes gated by field policies are never pushed into data-layer filters.
* `ORDER BY` on an unprojected variable is refused (`REFUSED_UNSUPPORTED_SPARQL_FEATURE`).
* `OBDA.Preflight` forwards `:context`.
* `retryable?` is true only for timeout refusals.
* `OBDA.Worker` guardian: the caller's death kills the worker.
* `OBDA.query/3` refuses private-ETS resources (`REFUSED_PRIVATE_DATA_LAYER`) because the read runs
  in a worker process.
* Test-only deps: `ash_json_api`, `ash_csv`, `ash_cubdb`, `ash_cloak`, `cloak`, `simple_sat`.

### Security:
* Refusal and crash evidence carries the exception class only (no Ash/DB exception text).
* `SPARQL.Protocol` resolves DNS and refuses private, loopback, link-local and metadata addresses
  (fail-closed; unresolvable hosts are refused); redirects are not followed.
* `OBDA.InMemory` reads through `Ash.read/2` with `actor:`, `tenant:` and policies;
  `authorize?: nil` is treated as `true`; `%Ash.ForbiddenField{}` values are omitted.
* `sensitive?: true` attributes are refused/omitted everywhere they could leak, including subject
  templates and join keys (`allow_sensitive` opt-out); options `allow_unauthorized`,
  `require_authorizer`, `require_tenant`.
* Refusal evidence no longer carries result rows.
* SELECT rows are canonically sorted when the query has no `ORDER BY`.

### Verification:
* Contract suite on ETS, file-backed AshSqlite and AshPostgres (CI PostgreSQL 16 job);
  `bin/mutation-court` kills 9/9 in-place mutations (M5 mutates a test file, not `lib/`); `bench/` DFLSS suite (excluded from the
  package) with measured baseline in `bench/BASELINE-26.11.24.md`; the per-layer stress matrix is
  UNVERIFIED (not executed).
* Release workflow waits for the tag's own CI before gating on check runs.

### Packaging & Release:
* Version `26.11.24`. Release workflow runs format + tests, requires the tag on `main` ancestry,
  serialises with a concurrency group, and gates on green CI check runs for the exact SHA.
* `RELEASE_CHECKLIST.md` lists gates, the mutation court and accepted gaps.
* `package[:files]` is file-only: no `lib/mix` (so `mix ash_r2rml.render/install` are repository-only),
  no `bench/`. `ash_sqlite`, `ash_postgres`, `benchee` are test/dev only.

### Known gaps (accepted, not hidden):
* `mix credo --strict` is not clean.
* No OBDA verification against an external SPARQL-to-SQL engine (UNVERIFIED by design).
* `SPARQL.Protocol` resolves DNS and refuses private addresses, but cannot pin the connection to the
  vetted IP: a DNS rebind between check and connect is still possible.
* File-wide dialyzer ignores (`.dialyzer_ignore.exs`) hide an unproven root cause (`Local.query`
  error-only inference).
* Rendered R2RML for non-ETS data layers is sanitized: attributes gated by Ash field policies are
  stripped from the rendered mapping (the Ash-mediated path still applies policies per actor); a
  SQL engine reading the rendered mapping cannot apply per-actor policies.
* `max_heap_size` does not count refc binaries; SPARQL LIMIT/OFFSET apply after evaluation.
* Constant-subject pushdown on templates with unreserved separators between fields
  (e.g. `{a}-{b}`) can invert ambiguously.
* The per-layer stress matrix (Mnesia, embedded, CSV, custom, MySQL, Postgres S8, SQLite S7) was
  written but not executed for this release.


## v26.11.11 (2026-11-11)

### Features:
* **AshCloak Semantic Encryption Projection (`r2ml:encrypted`, `r2ml:cloakVault`)**:
  - Ingest `r2ml:encrypted` from SHACL property shapes into attribute provenance and `r2ml:cloakVault` from node shapes into resource provenance.
  - Enforce encryption invariants in `AshR2RML.Semantic.Extensions.verify_encrypted/1`: refuse encrypted attributes lacking `r2ml:cloakVault` and refuse encrypted identity keys with typed refusal `:REFUSED_UNPROVEN_EQUIVALENCE`.
  - Project `extensions: [AshCloak]` and `cloak do vault <VaultModule>; attributes [:<attr>] end` blocks on generated Ash resources.
  - Set `public?: false` on encrypted attributes and add `default_accept [:<attr>]` to default actions for safe changeset ingestion.
  - Render `encrypted_<attr>` as `bytea` in SQL DDL (`AshR2RML.Semantic.SQL`) and `:binary` in Ecto migrations (`AshR2RML.Semantic.Ecto`).
  - Filter encrypted attributes out of R2RML mappings (`AshR2RML.Compiler` and `AshR2RML.Semantic.R2RML`), preserving the governing invariant `RDF disclosure ⊆ explicitly admitted Ash attribute disclosure`.
* **Fail-Closed Unknown Property Term Refusal (`@known_property_terms`)**:
  - Enforce strict allowlist in `AshR2RML.Ingestion` refusing unconsumed `r2ml:*` predicates on property shapes with `:REFUSED_SHACL_PROFILE_INCOMPLETE`. Prevents silent dropping of typographical errors.
* **Deterministic Action Atom Admission**:
  - Replace dynamic `String.to_existing_atom/1` in `AshR2RML.Ingestion.action_kind/2` with compile-time pattern matching for `"create"`, `"update"`, `"read"`, `"destroy"`.
  - Eliminates VM cold-start `ArgumentError` crashes when compiling on fresh BEAM nodes where action atoms have not yet been interned.
* **Declarative Policy AND-Composition**:
  - Support multiple discrete `r2ml:policy` nodes per resource shape, projecting each to an independent `policy <action_type> do ... end` block.
  - Guarantees logical AND conjunction across policies in `Ash.can?`, ensuring authorization policies cannot bypass tenant isolation constraints.

### Enhancements:
* **Ggen Runtime Pin Ancestry Court Staleness Allowlist**:
  - Updated `@staleness_allowlist` in `test/unit/ggen_runtime_ancestry_test.exs` and excluded allowlisted integration pin sites from strict live-HEAD equality checks, maintaining ancestry validity while allowing asynchronous pin updates.
* **Consolidated Multi-Extension Integration Test Suite**:
  - Added comprehensive integration tests in `test/encrypted_and_policy_and_test.exs` verifying real Cloak AES-GCM vault encryption round trips, SQL DDL generation, Ecto migrations, policy AND-composition, and fail-closed refusals.

### Packaging & Release:
* **Hex Package Release Gate for v26.11.11**:
  - Synchronized version carriers to `26.11.11` across `mix.exs` (`@version "26.11.11"`) and `ggen.toml` (`version = "26.11.11"`).
  - Verified hermetic package construction via `mix hex.build`: 1.36 MB payload across 263 distribution files with checksum `1951e2872d67b39dcc567cef983c4578deb3e40d6319f379fda3ac7a6308adba`.
  - Maintained doctrine-enforced zero unreceipted local publish policy (`mix hex.publish` reserved for automated CI tag push).


## v26.11.10 (2026-11-10)

### Features:
* **Ash 3.0 Domain Module projection (`r2ml:domainModule`)**:
  - Ingest `r2ml:domainModule` from SHACL node shapes into `AshR2RML.SemanticIR.Resource.domain`.
  - Compile-time module syntax validation in `AshR2RML.Admission.verify_domain/1` rejecting malformed module identifiers with typed refusal `:REFUSED_UNPROVEN_EQUIVALENCE`.
  - Project governing `Ash.Domain` modules (`use Ash.Domain, validate_config_inclusion?: false`) grouping all member resources within `resources do resource ... end`.
  - Inject explicit `domain: <DomainModule>` context into rendered `use Ash.Resource` definitions.
* **Inverse relationship projection (`r2ml:inverseName`)**:
  - Ingest `r2ml:inverseName` from property shapes into `AshR2RML.SemanticIR.Relationship.inverse_name`.
  - Comprehensive collision validation in `AshR2RML.Admission.verify_inverse_names/1` guarding against name collisions with existing attributes or relationships, multi-declaration target conflicts, and invalid naming conventions.
  - Project synthesized `has_many` inverses on target resources with inverted `source_attribute` and `destination_attribute` keys.
* **Per-resource code generation layout (`files: :per_resource`)**:
  - Added `:per_resource` layout option to `AshR2RML.Ggen.compile_bundle/2` and variants (default `:single`).
  - Emits discrete, modular `.ex` files for each resource, join table, and domain module under domain-specific folder hierarchies.
  - Seals `receipts/ash-file-set.json` recording multi-file layout, single-source composite sha256, and per-file sha256 digests.
* **Bidirectional castle-bridge trust mirror (`castle_bridge_contract.ttl`)**:
  - Added 4 r2rml-side observations mirroring `xcb:bridge` in `ontology/castle_bridge_contract.ttl` (castle source, pack, self `067954ad` allowlisted, consumer base).
  - Implemented 4 court tests in `test/unit/castle_bridge_contract_test.exs` ensuring contract shape, mirror cross-check, HEAD-match, and fail-closed staleness detection.

### Enhancements:
* **Doc-hdit Diataxis reference generation (100% module coverage)**:
  - Generated per-namespace reference documentation under `documentation/reference/generated/` covering all 245 modules in `lib/` (883 function/macro definitions across 64 namespace groups).
  - Reorganized disparate reference docs into structured 4-quadrant Diataxis layout (Tutorials, How-To Guides, Reference, Topics).
* **Livebook synchronization**:
  - Updated `managing_schema.livemd` and `ash_r2rml.livemd` to use `AshR2RML.Resource.Info.mapping_result/1` and version `~> 26.11`.
  - Cleaned dead relative documentation links across fleet guides.
* **Ggen runtime pin ancestry court refresh**:
  - Refreshed pinned git commit SHAs in `documentation/how_to/ggen_runtime_integration.md` and `test/unit/ggen_runtime_test.exs` to live HEAD `c395b33a358571d4a`.
  - Added ancestry court in `test/unit/ggen_runtime_ancestry_test.exs` enforcing that all runtime pins are 40-hex SHAs and valid historical ancestors of live HEAD.

### Packaging & Verification:
* **Hex package release gate for v26.11.10**:
  - Verified package construction via `mix hex.build` with exit code 0, package size 1.3 MB, and zero live publication.
  - Synchronized version carriers in `mix.exs` (`@version "26.11.10"`) and `ggen.toml` (`version = "26.11.10"`).
  - Retired superseded scheduled release workflow (`.github/workflows/release-v26.9.28.yml`).

## v26.10.8 (2026-10-08)

### Changes:
* Version bump 26.9.28 -> 26.10.8 (`3ed1cd6`).

## v26.10.6 (2026-10-07)

### Features:
* **Differential graph projection (`Delta.diff/2`)** (`0d5320f`): ΔG = G_new \\ G_old as triple-set
  algebra with set semantics on `{s,p,o}`; `root_digest` = sha256 over the sorted canonical
  N-Triples form (RDFC-1.0 roots for bnode-bearing graphs route via graphlaw's wasm canonical op).
  `materialize_many/2` gains `opts[:previous_graph]`; absent = byte-identical historical behavior.
  Budget harness asserts the spec's <=20 ms at the 100-row tier directly (measured 1.5/4.5 ms) with
  a linear-scaled outlier guard.
* **Authority-free SA2A semantic-evidence docs (`AshR2RML.VKG.SA2AEvidence`)** (`98b9263`): the
  `bdd82b2` evidence producer (v26.9.29) gains a `usage-rules/vkg.md` semantic-evidence section plus
  a W685 AIRo ledger-pin court over real fixture bytes and the cross-repo xaas copy.

### Integrity closure:
* AIRo risk description and vocabulary pin (`b86a6a6`): `priv/airo_risk_description.ttl` plus a court
  test (`test/airo_risk_description_test.exs`) and an AIRo vocabulary snapshot fixture
  (`test/fixtures/airo_vocabulary_snapshot.ttl`) pinning the AIRo vocabulary.

## v26.9.29 (2026-09-29)

### Features:
* **Authority-free SA2A semantic-evidence producer (`AshR2RML.VKG.SA2AEvidence`)** (`bdd82b2`): `from_source/2`
  projects an exact VKG `SourceIdentity` into the portable `sa2a.semantic-evidence-envelope.v1` envelope
  (contractVersion `v26.9.29`, RDFC-1.0 canonicalization) carrying subject, source identity, graph/replay/receipt
  digests and a sealed `envelopeDigest`, with `authority: "NONE"` and `consequence: "EVIDENCE_ONLY"` — evidence
  identity, provenance and replay material, never authorization or a DO capability. Malformed digests and
  authority/consequence drift yield typed `AshR2RML.Refusal` errors; the nine identity/canonicalization gates in
  `priv/sa2a/evidence/*_required.rq` pin the same contract.

## [v26.9.28](https://github.com/seanchatmangpt/ash_r2rml/releases/tag/v26.9.28) (2026-09-28)

### Features:
* **Observe-only Virtual Knowledge Graph federation (`AshR2RML.VKG`)** (`d61c0db`): exact-source
  federation of Ontop-backed views: manifest -> admitted catalog -> deterministic plan -> bounded
  execution -> provenance-bearing result -> receipt -> replay verification. Data under `priv/vkg`
  (10 source descriptors, mappings, contracts, queries, SHACL contract shape, ontology); code under
  `lib/ash_r2rml/vkg/**`; tests under `test/vkg/**`. Authority ceiling is `:NONE` (observe-only, no
  DO, no source writes). It is not network federation and is distinct from `AshR2RML.Federation`.
  Consumers: `VKG.Consumer.Graphql`, `VKG.Consumer.Engineering`; `VKG.Batch` bounds request size.

### Integrity closure (post-release-subject work, stream-based):
* Typed refusal vocabulary closed: `AshR2RML.Refusal.code()` and the `AGENTS.md` vocabulary now
  include all 13 `REFUSED_VKG_*` codes plus `REFUSED_OBDA_EXECUTION` and `REFUSED_RESOURCE_BOUND`.
  A closure test (`test/vkg/v26_9_28_docs_test.exs`) greps `lib/ash_r2rml/vkg` so new codes cannot drift.
* Docs: `usage-rules/vkg.md`, README and AGENTS.md sections stating the observe-only authority
  ceiling; `docs/jira/v26.9.28` PRD/ARD; docs group "Virtual Knowledge Graph"; `AGENTS.md`,
  `usage-rules.md` and `usage-rules/` now ship in the Hex package files list.
* Other streams' hardening of the VKG lib is recorded in their own tests
  (`test/vkg/v26_9_28_*_test.exs`).
* Honesty note: the release workflow subject is frozen at `40d181f`; these changes land after that
  subject and need a re-pin or the next release to be part of a published package.

### Residual-risk closure (v26.9.28 post-subject, `test/vkg/v26_9_28_residual_test.exs`):
* TOCTOU: `Executor` reads mapping/query/ontology bytes once, hashes the bytes, compares them with
  the admitted stage digests, writes them to a private temp directory and runs the engine on the
  snapshot paths only; the directory is removed afterwards.
* Hand-built plans: `Executor.execute/2` binds a plan to a catalog (`plan.catalog` set by the
  planner, or the `:catalog` option) and re-resolves every stage; arbitrary paths/digests are refused
  with `REFUSED_VKG_QUERY_PLAN` / `REFUSED_VKG_SOURCE_DRIFT`, and plans with no binding are refused.
  `VKG.query/2` is unchanged. `Planner.stage_for/1` is public.
* The requested capability is forwarded to `Engine.Ontop` as `required_capabilities`
  (`OBDA.Capabilities` now knows the query capabilities select/filter/join/aggregate); every stage
  must carry `ontology_sha256` or none may, and the plan's ontology digest must derive from its stages.
* Plan and executor observation digests use the injective canonical JSON encoding instead of
  `term_to_binary` (plan/observation digests change); the encoding tags atoms, dates, times,
  decimals, tuples and escapes user maps with `"$"`-prefixed keys or colliding keys, and
  `Serializer.decode_value/1` reverses the tags. Docs no longer describe the encoding as lossy.
* `Serializer.decode_receipt/1` and the receipt integrity check derive the accepted standings from
  `Result.standings/0`, the single source of truth.
* Optional receipt signing: `Receipt.sign/2` (HMAC-SHA256 shared-key MAC, not a public-key
  signature) and `key:` / `require_signature:` on `Receipt.verify`, `Replay.verify`,
  `Session.verify`, `VKG.verify`, `Receipt.chain_valid?` and `Serializer.verify_receipt_json`;
  the receipt JSON carries the signature. Unsigned receipts stay valid unless required.
* `Executor.replay/3` is a documented public function that verifies recorded evidence against the
  plan (recomputed observation digests, live standing only for `:ontop` system processes).
* `Inspection.snapshot/1` and `Inspection.catalog/1` surface `ontology_sha256`; `VKG.Batch` refuses
  malformed input with typed refusals; `Consumer.Engineering` tolerates non-map rows.
* Docs closure test reads the `Refusal.code()` type through `Code.Typespec`, not the source text.
* CHANGELOG correction: the "26.9.13 - 26.9.25" summary below now states which versions have
  release commits (verified with `git log`).

* **Breaking receipt format change**: receipts now seal result standing, observation evidence
  (`evidence_sha256_by_contract`), and a strict integer `row_count`; `Receipt.standing` derives
  from the result. Receipts sealed before this change do not verify. Live standing is stamped only
  for the trusted Ontop engine path; other engines yield `:test_double_only`. Receipts are unsigned
  by default; optional shared-key signing is described in the residual-risk closure above. Without
  a key, a party that re-seals receipt, result and observations together can forge a
  self-consistent chain.

### Summary of 26.9.13 - 26.9.27 (no separate entries were written at the time; from git history):
* Release commits ("bump: release ...") exist only for 26.9.12 (`f2dae0c`), 26.9.24 (`616644d`) and
  26.9.28 (`40d181f`). 26.9.13 - 26.9.23 and 26.9.26 - 26.9.27 have no release commits, and 26.9.25
  has fix commits but no release commit. The repository has no git tags in this checkout, so tag
  presence cannot be confirmed from it.
* 26.9.24: GALL-009 runtime-feedback-admission PRD/ARD closed as FINAL_SPEC (`07d3ac1`); missing
  `:neo4j_postgres` `attach_parity_witness` compiler clause added (`241342a`); merges of the
  knowledge-hooks, ws5-learning and release/v26.8.26 lines into main; AGENTS.md line-wrap repair;
  release workflow tag/license fixes.
* 26.9.25: Ontop compliance probes and crown fixes (`bb66c20`, `e794a33`, `2257f2c`), including
  `lang()` over VALUES and refusing millennium-from-dateTime as published-but-refused by Ontop 5.5.0
  (`2e82d00`); OBDA tuple-key JSON fix and format/REUSE fixes (`4e8f14e`).
* 26.9.26 - 26.9.27: no commits of any kind found in git history.

## [Earlier unreleased block — was targeting 26.9.12, superseded by the 26.9.28 entry above]

### Features:
* **Knowledge-hook predicate closure — 8 predicate types (`AshR2RML.KnowledgeHooks`)**: added
  `:shacl` (SHACL shape conformance over one or more focus nodes, `REFUSED_INVALID_SHACL_SHAPES_GRAPH`),
  `:threshold` and `:count` (bound SPARQL `SELECT` variable / row count vs. a numeric bound,
  `REFUSED_INVALID_BOUND_PREDICATE`), `:temporal_window` (every extracted `time_field` value
  compared against a caller-supplied `evaluated_at` over a `{unit, comparator, bound}` window —
  never an internal wall-clock read; missing `evaluated_at` is `REFUSED_MISSING_EVALUATION_TIME`,
  not a silent "now" default), and `:datalog` (`AshR2RML.KnowledgeHook.Datalog`, a deliberately
  scoped hand-written single-rule evaluator — no recursion/negation/aggregation/stratification —
  joined by nested-loop substitution over `RDF.Data.statements/1`; malformed/recursive/unsafe
  rules refuse with `REFUSED_INVALID_DATALOG_RULE`). This closes out the two predicate types
  named as open gaps in the prior release (`:temporal_window`, `:datalog`), bringing the total
  to 8 (`:ask`, `:result_delta`, `:external_trigger`, `:shacl`, `:threshold`, `:count`,
  `:temporal_window`, `:datalog`). Real Chicago-style test coverage, zero mocks, real
  `RDF.Graph`/`RDF.Turtle` fixtures: `test/knowledge_hooks_shacl_threshold_count_test.exs`,
  `test/knowledge_hooks_temporal_window_test.exs` (6 cases), `test/knowledge_hooks_datalog_test.exs`
  (8 cases). `mix compile --warnings-as-errors` clean; full suite `693 tests, 6 failures`, all 6
  pre-existing live-Ontop/Postgres row-count adversarial failures unrelated to this work and in
  files this change never touched.
* **Auto-projected GraphQL over the same admitted subject (`feat/graphql-query-only-projection`)**:
  query-only GraphQL projection derived from the same `AshR2RML.SemanticIR`/mapping admission
  path used for R2RML rendering, so a resource's semantic mapping produces GraphQL, R2RML, and
  SPARQL surfaces from one admitted subject rather than three independently maintained ones. See
  `lib/ash_r2rml/graphql.ex`, `lib/ash_r2rml/semantic_graphql.ex`,
  `test/graphql_query_only_projection_test.exs`, `test/graphql_auto_projection_test.exs`,
  `test/semantic_graphql_dfcm_test.exs`, `test/graphql_short_name_collision_test.exs`.
* **`AshR2RML.SemanticIR` naming clarification**: the intermediate representation module used by
  both the Ash-first and ontology-first compilation paths (`AshR2RML.SemanticIR.{Resource,
  Attribute, Relationship, Identity, Action, Policy}`) is named and documented explicitly as the
  shared IR both paths converge on, distinguishing it from the R2RML rendering stage downstream
  of it (`lib/ash_r2rml/semantic_ir.ex`, `lib/ash_r2rml/admission.ex`).
* **Palantir/Kudzu single-object migration demonstration**: a real, executed cross-repo proof
  (`ash_kudzu` at commit `44ec739`, real path dependency on this repo's `test/support` fixtures,
  real `AshKudzu.Introspector`/admission calls, no mocks) that `AshR2RML`'s SHACL-derived
  admission path composes with `ash_kudzu`'s own introspection/admission pipeline across repo
  boundaries. See `documentation/topics/palantir_kudzu_migration.md`,
  `test/palantir_migration_demonstration_test.exs`.
* **`AshR2RML.Federation` determinism module**: `admit_environment/1` admits a named environment
  identity (`name`, `compiler_version`, `admitted_ontology_sha256`) or refuses a malformed one;
  `compile_for_environments/2` compiles the same admitted semantic profile independently per
  environment and returns a `FederationReceipt` asserting byte-identical generated-artifact
  identity (sha256 over compiled Ash/Ecto/DDL/R2RML/SHACL output) across every environment
  sharing compiler+ontology identity, naming exactly which environment diverges otherwise.
  In-process determinism substrate only — explicitly **not** network federation, multi-tenant
  deployment, or a real customer environment (`README.md` "Federation" section states this
  distinction; do not read it as an enterprise-deployment claim). See
  `lib/ash_r2rml/federation.ex`, `test/federation_test.exs`.

### Documentation:
* `documentation/how_to/knowledge_hooks.md` extended to document all 8 predicate types
  (previously covered only `:ask`/`:result_delta`/`:external_trigger`), with real usage examples
  for `:threshold`/`:count`/`:shacl`/`:temporal_window`/`:datalog`.
* `AGENTS.md` "Knowledge hooks" section updated: predicate table extended from 6 to 8 rows,
  `:temporal_window`/`:datalog` moved out of the "explicitly open, not-yet-designed" list (now
  real and tested) into the main table with their typed refusal codes.
* `README.md`: added a "Knowledge hooks" section and a "Status" section stating this repo's real
  PARTIAL_ALIVE capability and named gaps explicitly (no Fortune-500/enterprise-deployed framing
  anywhere), plus documentation links for the knowledge-hooks how-to and the Palantir/Kudzu
  migration demonstration.

### Security:
* **Sensitive-attribute plaintext leak into `AshR2RML.OBDA.InMemory` closed (R2RML-109)**: an attribute marked `sensitive?: true` on the Ash resource (Ash core's own redaction flag) previously materialized its real plaintext value into the RDF graph exactly like any other attribute — `Ash.read!/2` returns the real value for a `sensitive?: true` field, unlike a field-policy denial, which Ash itself replaces with a `%Ash.ForbiddenField{}` sentinel that materialization already omits. `AshR2RML.OBDA.InMemory.materialize/3`/`materialize_many/2` now check every predicate-object-mapped attribute against `Ash.Resource.Info.attribute/2`'s `sensitive?` flag and refuse (new typed `:REFUSED_SENSITIVE_ATTRIBUTE_MATERIALIZATION` code) rather than materialize by default; pass `allow_sensitive: true` to opt in explicitly.

### Deferred:
* **`Ash.Type.Range` → constraint-aware R2RML mapping (part of this trial's original scope, blocked at execution time)**: `Ash.Type.Range` does not exist in this repo's currently locked Ash version (3.29.3; confirmed absent — `deps/ash/lib/ash/type/range.ex` does not exist in this dependency tree). Upgrading Ash to unlock it was out of scope for this trial (no dependency-version-bump approval sought). Left for a future release alongside an Ash upgrade.

## [v26.8.29](https://github.com/seanchatmangpt/ash_r2rml/releases/tag/v26.8.29) (2026-08-28)

### Dependency Updates:
* `mix deps.update --all`: `ash` 3.29.3 -> 3.32.1, `igniter` 0.8.2 -> 0.8.3, `reactor` 1.0.2 -> 1.0.6, `spark` 2.7.2, `ex_ast` 0.13.1, plus transitive `ecto`/`req`/`mint`/etc bumps. Unlocks `Ash.Type.Range`/`Ash.Type.Duration` (deferred as a candidate in v26.8.28 pending this upgrade).

### Features:
* **`:duration` datatype mapping**: `AshR2RML.Datatype.Registry` now maps `:duration` / `Ash.Type.Duration` (Ash's builtin ISO-8601-style duration type, added upstream in 3.23) to `xsd:duration`, so resources with duration attributes get a real R2RML/RDF mapping instead of `UNSUPPORTED_ASH_TYPE`.

### Deferred:
* `Ash.Type.Range` was evaluated but not mapped this release: unlike every other registry entry, it is a parameterized type (`inner_type`/`inner_constraints`/bound-inclusivity constraints, not a fixed atom shorthand), so a lawful mapping needs a real constraint-aware R2RML rendering path (e.g. `xsd:date`/`xsd:dateTime` interval literals or decomposition into `owl-time`-style bound properties), not just a registry table entry. Left `UNSUPPORTED_ASH_TYPE` rather than a lossy placeholder mapping.

## [v26.8.28](https://github.com/seanchatmangpt/ash_r2rml/releases/tag/v26.8.28) (2026-08-28)

### Features & Architectural Highlights:
* **`AshR2RML.Introspection.Manifest`**: a real, additive wrapper around `Ash.Info.manifest/1` (Ash >= 3.25's built-in codegen-oriented introspection API), producing a whole-application `resource_lookup` map (module -> fields/relationships/identities) for tooling and ggen-pack scaffolding use cases, without touching `AshR2RML.Compiler`'s existing per-resource `Ash.Resource.Info` mapping-IR pipeline. Refuses with a typed `:REFUSED_MANIFEST_GENERATION` `AshR2RML.Refusal` rather than propagating `Ash.Info.Manifest.generate/1`'s raw `{:error, term()}` shape.
* **`mix ash_r2rml.install --target` is now idempotent**: uses Igniter 0.8's `Igniter.Code.Pattern.move_to/2` (ExAST pattern matching) to search the target module for an existing `r2rml do ... end` block before inserting a starter one, so re-running the installer against an already-patched module no longer duplicates the block.

### Research:
* Ran a deep-research pass over the current Ash/Reactor/Igniter ecosystem (Ash 3.29.3, Igniter 0.8.2 as locked in this repo) to identify capabilities worth adopting. Landed the two above; explicitly deferred `Ash.Type.Range`/`Duration` (Ash 3.32, not yet in this repo's locked Ash version) as a candidate for a future release once upgraded, for `xsd:duration`/interval R2RML literal mapping.

## [v26.8.27](https://github.com/seanchatmangpt/ash_r2rml/releases/tag/v26.8.27) (2026-08-27)

### Features & Architectural Highlights:
* **`AshR2RML.Mapping.Changeset` / `AshR2RML.RDF.GraphAlgebra`**: a structured `add`/`update`/`replace`/`remove` diff algebra between two `RDF.Graph` snapshots (e.g. two successive R2RML Turtle renders, or two `AshR2RML.OBDA.InMemory.materialize/3` snapshots), with mutual-exclusion validation and inversion. Ported from the Gno RDF library's `Gno.Changeset` action algebra, stripped of the live-triple-store-diff half AshR2RML has no store to run (Ontop is virtual OBDA, never a materialized graph).
* **`AshR2RML.OBDA.Adapter`**: a behaviour + typed configs (`OntopConfig`, `InMemoryConfig`) unifying dispatch to AshR2RML's two independently-evolved OBDA engines, modeled on Gno's `Gno.Store.Adapter` struct-type dispatch pattern, without the SPARQL-protocol-endpoint machinery AshR2RML has no use for.
* **`mix ash_r2rml.install --target`**: the Igniter installer now optionally patches a named `Ash.Resource` module directly — adding `AshR2RML.Resource` to its `extensions:` list via `Spark.Igniter.add_extension/6` and inserting a starter `r2rml do end` block — instead of only ever printing manual instructions.

### Bug Fixes:
* fixed `mix ash_r2rml.install --target` crashing with a `SyntaxError`/`CaseClauseError` on any target module (the extension patch attempted to splice a bare `extensions: [...]` keyword fragment as standalone source, and the starter-block patch didn't wrap its zipper result in the `{:ok, _}` shape `Igniter.Project.Module.find_and_update_module!/3` requires); caught by a new real `Igniter.Test.test_project/1`-based test suite (`test/mix/tasks/ash_r2rml_install_test.exs`), not by inspection.
* corrected the `ash-r2rml-pack` ggen pack's `[pack] name` (`ash-r2ml-pack` → `ash-r2rml-pack`).

## [v26.8.26](https://github.com/seanchatmangpt/ash_r2rml/releases/tag/v26.8.26) (2026-08-25)

### Features & Architectural Highlights:
* **Confirmed `AshR2RML.OBDA.InMemory` data-layer agnosticism**: `materialize/3` has no data-layer gate at all (`rows_for/3` just calls `Ash.read!/2`) — proven for real against `AshCsv.DataLayer` (a real CSV file on disk) and `AshCubDB.DataLayer` (a real CubDB store), zero code changes needed for either. Corrected the module's moduledoc, which previously undersold this generality by calling itself "ETS-side".
* **`AshR2RML.Ggen.compile_api_bundle/2`**: auto-derives minimal, verified-compilable `graphql do ... end` / `json_api do ... end` blocks from the same mapping IR that already drives `r2rml`'s `class_iri`/`table_name`, confirmed by actually `Code.eval_string/1`-ing the generated source and checking `AshGraphql.Resource.Info.type/1` / `AshJsonApi.Resource.Info.type/1` against it.
* Five sourced research investigations into other Ash extensions, most notably a HIGH-severity gap: `ash_cloak`'s `decrypt_by_default` option can cause `AshR2RML.OBDA.InMemory` to silently materialize decrypted plaintext into the RDF graph via a plain `Ash.read!/2` — ticketed as `R2RML-109`, not yet fixed as of this release.

## [v26.8.25](https://github.com/seanchatmangpt/ash_r2rml/releases/tag/v26.8.25) (2026-08-25)

### Features & Architectural Highlights:
* **`Ash.DataLayer.Ets` as a First-Class Backend**: `AshR2RML.DataLayer.backend/1` and a `storage_backend: :postgres | :ets` compiler option make `Ash.DataLayer.Ets` a fully supported compilation and query-execution target alongside `AshPostgres`.
* **`AshR2RML.OBDA.InMemory`**: the ETS-side OBDA counterpart to Ontop — materializes real `Ash.DataLayer.Ets` rows into a real `RDF.Graph` via the canonical mapping IR and executes full SPARQL (`SELECT`/`ASK`/`CONSTRUCT`/`DESCRIBE`, single- and composite-key cross-resource joins) in-process through `AshR2RML.SPARQL.Local`.
* **Field-Policy Security Hardening**: real Ash field-policy enforcement across both OBDA surfaces — enforced directly by `AshR2RML.OBDA.InMemory`'s use of `Ash.read!/2`, and structurally closed for the Ontop/Postgres surface by the new `AshR2RML.Security.sanitize_mapping/2`, which strips any field-policy-protected R2RML-mapped attribute from an `AshPostgres`-backed mapping before it can be rendered. Confirmed against a live Postgres 15.2 + Ontop 5.5.0 stack.
* **RDF/Turtle Injection Hardening**: subject/object IRIs built from row data in `AshR2RML.OBDA.InMemory` are now validated or percent-encoded before touching the graph, matching Ontop's own confirmed `rr:template` behavior.
* **Real Benchmark Suite**: `bench/compilation_and_rendering.exs` and `bench/obda_query_latency.exs` measure real compilation and OBDA query-latency numbers against AshR2RML's own supported stack only (Ash, `Ash.DataLayer.Ets`, `AshPostgres`, Ontop) — recorded in `bench/RESULTS.md`.

### Bug Fixes:
* fixed a struct-update typing violation in `AshR2RML.Telemetry.OCEL2.reconstruct_from_events/1` that failed a forced `mix compile --warnings-as-errors`.
* made custom `AshR2RML.Type` lexical decoders lawfully overridable.

## [v26.8.22](https://github.com/seanchatmangpt/ash_r2rml/releases/tag/v26.8.22) (2026-08-22)

### Features & Architectural Highlights:
* **W3C R2RML Compilation Engine**: Full standards-valid compilation of Ash resources into W3C R2RML Turtle mappings (`AshR2RML.Compiler`, `AshR2RML.Mapping`).
* **Ontop 5.5 OBDA Integration**: Virtual SPARQL-to-SQL execution against live PostgreSQL with 100% semantic identity preservation.
* **DfCM Semantic Types & Ontology Generator**: Ontology-first semantic type compiler and provider ecosystem (`AshR2RML.SemanticTypes`).
* **Ash.Reactor Saga Integration**: Complete Zach Daniel-style step modules, middleware telemetry, and compensation rollback pipelines (`AshR2RML.Reactor`).
* **IEEE OCEL 2.0 Telemetry Stream**: Signed event envelopes and live fly client transport (`AshR2RML.Telemetry.FlyClient`).
* **Exhaustive Verification**: 320+ automated tests across Fortune 5 profiles, adversarial refusal codes, and clean-room deterministic replay.




### Bug Fixes:

* atomic upsert writes all_labels, not label_pair (#392) by Matt Beanland

## [v0.10.0](https://github.com/diffo-dev/ash_neo4j/compare/v0.9.0...v0.10.0) (2026-06-21)

This release opened on functionality and pivoted to industrialisation and integrity: the write path is now atomic and constraint-backed, the read path gains a graph-native traversal expression, and the whole data layer returns typed errors rather than raising. The headline is **graph traversal as a first-class Ash expression** — a multi-hop path that pushes down to Cypher and composes with the rest of your filter, which a relational data layer structurally cannot offer.

### Breaking Changes

* **`AshNeo4j.Types.*` → `AshNeo4j.Type.*`** (#323) — the type namespace is renamed to singular, matching `Ash.Type`. Update `AshNeo4j.Types.Vector` → `AshNeo4j.Type.Vector` (and any other `AshNeo4j.Types.*` reference) in your attribute declarations. No storage or behaviour change.

### Features

* **Graph traversal as an Ash expression** (#321) — `traverse(^hop_chain, projection)` expresses a multi-hop, direction-and-type-selected path *inside* an `Ash.Expr`, and the data layer pushes it down to a Cypher path pattern instead of an imperative load-time Elixir walk. `hop_chain` is a list of `{:forward | :reverse, edge_selector}` hops; `edge_selector` is an Ash relationship name or an explicit `{:edge, label}` / `{:edge, label, dest}`. The reached node composes as a value in a `filter`:
  - reached-node field comparison — `filter(traverse(^chain, :status) == "active")`
  - spatial composition (#330, #332) — `filter(st_dwithin(traverse(^chain, :location), ^point, 5_000))` ("services whose site is within 5 km of a point") in one query
  - membership / cardinality (#334) — `traverse(^chain, :exists) == true`, `traverse(^chain, :count) > 0`
  - field aggregates (#338) — `traverse(^chain, {:min | :max | :avg | :sum, :field}) <op> value`
  - reverse-terminal node typing (#336)

  This is radical for Ash: relational data layers model relationships as joins and have no notion of a path as an expression value — so this isn't parity work, it's a graph-native differentiator. The filter context ships now; `sort` (#335), `calculate`/policy, and variable-length are tracked on the open epic #321. See `usage-rules/traverse.md`.

* **Read-time polymorphic projection — `AshNeo4j.Calculations.ProjectedTraversal` + `AshNeo4j.Unknown`** (#329) — a calculation that follows a hop chain and returns the reached node, late-binding its concrete type at read time. Introduces `AshNeo4j.Unknown`, a first-class value complementary to `Ash.NotLoaded`: `NotLoaded` means "not fetched yet"; `Unknown` means "reached, but couldn't be determined in the current view of the graph". Never collapse it into `nil`.

* **Atomic & bulk writes** (#361) — atomic updates render `changeset.atomics` straight to a Cypher `SET` (numeric, string `concat`/`trim`, and enum/atom forms); bulk update and destroy run as a single `update_query/4` / `destroy_query/4` via `Ash.bulk_update` / `Ash.bulk_destroy` with `strategy: :atomic`; a single filtered (optimistic-lock) update or destroy whose guard no longer holds returns `Ash.Error.Changes.StaleRecord` rather than a silent no-op.

* **Atomic upsert** (#379) — create-or-update keyed on an identity renders an atomic Cypher `MERGE`, so concurrent upserts converge on one node instead of racing to duplicates.

* **Identities & primary keys as Neo4j uniqueness constraints** (#20, #32) — `AshNeo4j.Constraint.create_constraints/1` builds `CREATE CONSTRAINT … IS UNIQUE` for every enforceable identity and for the primary key (single and composite, Community Edition). A conflict surfaces as Ash's own `Ash.Error.Changes.InvalidAttribute` ("has already been taken"), so `pre_check?` and its race window are no longer needed. Identities Neo4j can't enforce (`nils_distinct?: false`, filtered `where:`) are refused rather than silently unenforced. Like indexes, AshNeo4j runs no migrations on boot — you invoke the helper. See `usage-rules/identities.md`.

* **Typed tensor attribute — `AshNeo4j.Type.NxTensor`** (#309) — a shape-and-element-typed tensor backed by `Nx.Tensor`, rank 1 to 3 (vector / matrix / 3-tensor), stored row-major as a native property `LIST` (`:property`, default) or a base64 binary blob (`:packed`); neither type nor shape is stored — both are declared constraints recovered on read. Foundation slice of the hybrid tensor/compute epic (#308); structural ops are `Nx`'s own (the value is an `Nx.Tensor`).

* **Dynamic node labels** (#339) — a capability + pattern-position render primitive letting a label be supplied at query time (Cypher 5 ≥ 5.26), groundwork for polymorphic-label reads.

* **Cypher fragment filter escape hatch** (#33) — `cypher_fragment(...)` drops a raw, parameterised Cypher predicate into a `filter` for the rare case the expression surface can't reach, without abandoning the data layer. A caveated last resort, not a default. See `usage-rules/cypher-fragments.md`.

* **Query results as Mermaid flowcharts** (#60) — `AshNeo4j.Mermaid` renders a graph-level query result as a Mermaid diagram for docs and Livebooks.

* **APOC availability healthcheck** (#386) — detects whether APOC procedures are installed on the connected server, so APOC-dependent paths can degrade explicitly.

* **Nested arrays** (#317) — `{:array, {:array, _}}` round-trips via an outer native `LIST` with inner JSON.

### Improvements

* **The data layer returns typed errors, never raises** (#342, #350, #358, #372) — every read/write-path failure is a returned `{:error, Splode}` with a class, not a raised string. New errors: `UnresolvableTraversal` (a traverse filter that can't be formed — never a fabricated edge), `GeoDimensionMismatch`, `Unsupported3DGeometry`, `RequiresCypher25`. Neo4j server errors are surfaced and classified rather than flattened. Bare-string errors throughout the data layer are now typed (#372).

* **Many-to-many modelled as back-to-back `has_many` fails fast** (#127) — with a clear error pointing at a joiner resource node, instead of silently mis-relating.

* **Guarded relationship attach/detach honours `changeset.filter`** (#368) — a `StaleRecord` on miss, consistent with the guarded update/destroy path.

* **Type-check gate** (#347) — CI compiles `--warnings-as-errors` and runs Dialyzer on a clean baseline; the test suite compiles warning-free.

* **Logging unified** (#373, #374) — one data-layer log format; "nothing deleted" demoted from error to debug.

* **CYPHER 5 sunset tripwire** (#363) and **`bolty` 0.2.0** (#362); toolchain bumped to Elixir 1.20 / OTP 29 and Neo4j 5 to 5.26.27 (#318, #320).

## [v0.9.0](https://github.com/diffo-dev/ash_neo4j/compare/v0.8.1...v0.9.0) (2026-06-09)

### Breaking Changes

* **Minimum Neo4j / Bolt raised** (#292, #293) — bumps to [`bolty`](https://hex.pm/packages/bolty) 0.1.0, which speaks Bolt 5.6–6.0, so Neo4j 4.x (Bolt 4.x) is no longer supported. Flagged as breaking for completeness, but it should break no one in practice: Neo4j 4.x is end-of-life and not considered secure, so no realistic ash_neo4j deployment targets it.

### Features

* **Vector embeddings & similarity search** (#74) — a new `AshNeo4j.Types.Vector` attribute type, stored as a Neo4j `LIST<FLOAT>`, with `vector_similarity` (cosine) and `vector_cosine_distance` Ash query functions, k-NN ordering pushed down to Cypher, and `AshNeo4j.Vector` index-lifecycle helpers. Vector predicates and ordering route to a Cypher-25-capable pool. Because the values persist as `LIST<FLOAT>` (the native `VECTOR` type can't be a node property), the feature is gated on Cypher 25.

* **WGS-84-3D points** (#270, Phase 1) — `%Geo.PointZ{}` (srid 4979) stores as a native 3D Neo4j `POINT` at `<attr>.point`, with `point.distance` pushdown in 3D and an in-memory haversine (mean-height-scaled arc + Δh) that matches Neo4j to ~0.1 m. A strict dimension policy stops 2D and 3D mixing silently — a mismatch raises `AshNeo4j.Error.GeoDimensionMismatch`, and `AshNeo4j.Geo.force_2d/1` does an explicit downward projection. 3D areal/linear geometry (`PolygonZ`, …) raises `AshNeo4j.Error.Unsupported3DGeometry`, deferred to Phase 2.

* **CYPHER 25 language selector** (#292, #293) — on Neo4j ≥ 2025.06, AshNeo4j auto-prepends `CYPHER 25` to generated queries, opting into the versioned Cypher 25 language; older servers stay on Cypher 5. The selector is derived from the server version and cached per pool, and is distinct from the Bolt protocol version.

### Bug Fixes

* **Spatial POINT index now effective at scale** (#311) — two issues left geospatial queries unindexed despite a POINT index existing. A `:point_z` attribute built indexes on the `.bbSW`/`.bbNE` companions a `%Geo.PointZ{}` never writes (it now indexes the `.point` it stores), and the `within_bbox` / `within_bbox_box` containment form put the indexed properties in the box position, forcing a `NodeByLabelScan`. The containment predicates are reformulated into range scans on the indexed corners (`NodeIndexSeekByRange`). Benchmarked at N=10k: indexed `st_dwithin` ~6–7×; point-in-polygon containment is index-servable but caps near ~1.3× (single-corner seek).

* **`exists` over an empty result is `false`, not `nil`** (#301).

* **CYPHER 25 selector emitted once** (#299) — inside a `CALL {…}` combination block the selector was prepended per branch and again on the outer query; it is now emitted only once, on the outer query.

* **Root-node aggregates** (#291) — an aggregate with no relationship path now aggregates over the root node, not an unbound relationship variable.

* **Domain-fragment label resolution** (#295) — uses `Code.ensure_compiled/1` so a domain-fragment label resolves under any compilation order.

* **Test-suite stability** (#304) — caps ExUnit `max_cases` to the Bolt pool size, removing intermittent `DBConnection` `:queue_timeout` failures under parallel tests (test-only; no runtime effect).

## [v0.8.1](https://github.com/diffo-dev/ash_neo4j/compare/v0.8.0...v0.8.1) (2026-05-31)




### Bug Fixes:

* drop stale geo companions when a geo value changes shape (#287) by Matt Beanland

* scope node-read pagination to nodes, not edge rows (#285) by Matt Beanland

* clear geo companions when a geo attribute is cleared to nil (#283) by Matt Beanland

## [v0.8.0](https://github.com/diffo-dev/ash_neo4j/compare/v0.7.0...v0.8.0) (2026-05-28)

### Breaking Changes

* **Spatial storage rearchitecture** (#274) — the spatial surface introduced in 0.7.0 is replaced. The `AshNeo4j.Type.Point` and `AshNeo4j.Type.Box` modules are **removed**; spatial attributes now use [`ash_geo`](https://hex.pm/packages/ash_geo) types and carry [`%Geo.*{}`](https://hex.pm/packages/geo) structs. `Bolty.Types.Point` no longer appears at the Ash boundary (it was a driver-layer type leaking through). Migration:
  - `attribute :loc, AshNeo4j.Type.Point` → `attribute :loc, AshGeo.GeoJson, constraints: [geo_types: [:point], force_srid: 4326]`
  - `attribute :b, AshNeo4j.Type.Box` → `attribute :b, AshGeo.GeoJson, constraints: [geo_types: [:polygon], force_srid: 4326]` (Box was always proto-Polygon; axis-aligned validation is now an application-layer concern)
  - values: `Bolty.Types.Point.create(:wgs_84, lng, lat)` → `%Geo.Point{coordinates: {lng, lat}, srid: 4326}`; `%AshNeo4j.Type.Box{sw, ne}` → `%Geo.Polygon{coordinates: [ring], srid: 4326}`
  - **on-disk shape changed**: Point's native Point moves from `<attr>` to `<attr>.point` and gains a `<attr>.json` canonical; Box's 4-Point array becomes `<attr>.json` + `<attr>.bbSW`/`<attr>.bbNE`. Existing 0.7.0 spatial nodes need re-creation or a one-shot migration cypher (AshNeo4j ships no migrations by design).

  Adds `ash_geo ~> 0.3` as a runtime dependency (clean — `jason`/`geo`/`ash`; the PostGIS-flavoured deps are test-only in ash_geo).

### Features

* **Full GeoJSON geometry surface** (#274) — `AshGeo.GeoJson` / `AshGeo.GeoAny` attributes support all RFC 7946 geometry types: `Point`, `LineString`, `Polygon`, `MultiPoint`, `MultiLineString`, `MultiPolygon`. The data layer detects geometry values (classification `:geo` in `TypeClassifier`) and stores them as a canonical RFC 7946 GeoJSON `STRING` at `<attr>.json` plus indexable scalar Point companions — native `<attr>.point` for Point (preserving `point.distance`/`point.withinBBox` pushdown), `<attr>.bbSW`/`<attr>.bbNE` bounding-box corners for everything else. On-disk GeoJSON is strict RFC 7946 (no `crs` member, `bbox` member included) so any GIS tool can ingest it directly.

* **Recursive geo-promotion** (#274) — a geometry nested inside another attribute (an `Ash.TypedStruct` field, embedded resource, map) has its indexable companion promoted to a node-level property at the dotted path (`<attr>.<field>.point` etc.), even though the parent value stores as a single JSON blob. A location buried inside a characteristic is indexable via `point.distance(n.`characteristic.location.point`, …)`. The data layer walks the value tree on write (`geo_walk/2`) and round-trips the nested geometry on read.

* **`st_closest_point`** (#274) — new `Ash.Query.Function` returning the nearest vertex (`%Geo.Point{}`) from a `LineString` or `MultiPoint` to a target point. In-memory.

* **`AshNeo4j.Spatial` index helpers** (#275) — `create_index/3` / `drop_index/2` build and run the POINT index Cypher backing spatial pushdown from a resource module + attribute name, resolving the Neo4j label, the attribute→property translation, and the companion suffix convention (`.point` for a Point; both `.bbSW`/`.bbNE` for any other geometry, in one call). Nested geometries take a `[attribute, field…]` path (`create_index(Place, [:pet, :home])`) and resolve the dotted property by walking the `Ash.TypedStruct` fields. `create_index/3` is idempotent (`CREATE … IF NOT EXISTS`), takes `recreate: true` (DROP + CREATE) for storage-shape changes, and `name:` to override the derived index name. `index_statements/3` returns the exact Cypher without touching the database, for review or a dry run. Consistent with the "no migrations, index lifecycle is the operator's concern" stance (#45) — an ergonomic tool you call, not automatic behaviour.

* **`AshNeo4j.worlds/1` — N-world projection** (#273, **exploratory**) — a Neo4j node carries labels for *every* `(Domain, Resource)` world it participates in, but an Ash read returns only the queried world's struct. `worlds/1` projects a read record's labels (already on `__metadata__.labels`) back to the loadable resource modules — `[{domain, resource}, …]` ordered **outermost-first** — so a consumer can recover the outer type(s) of a polymorphic node for cross-domain late binding ([diffo#172](https://github.com/diffo-dev/diffo/issues/172)) without dropping to Cypher. An outer world contains the inner worlds and adds detail, so it carries more labels (more labels = more nuanced = more outer). Resolution is dynamic against loaded modules (no registry): a candidate is a loaded `AshNeo4j.DataLayer` resource whose own labels are a subset of the node's, the outermost (most-nuanced) is kept per domain, and the loaded-resource index is cached in `:persistent_term`. Labels that don't resolve to a loaded module are left unknown — omitted, never coerced. Returns `[]` for a non-AshNeo4j record. Pre-1.0 and may change — shipped to learn its shape from real downstream use.

### Improvements

* **In-memory distance matches Neo4j's `point.distance`** (#274) — `st_distance` / `st_dwithin` push down to Neo4j's native `point.distance` inside comparison filters but evaluate in Elixir elsewhere (`order_by`, `calculate`, LineString/MultiPoint). Both now use the same model — a spherical haversine on the WGS-84 **equatorial** radius (6 378 137 m), the radius Neo4j uses, not the mean Earth radius (6 371 000 m) — so the two paths agree to within ~1 m over 700 km rather than diverging by ~0.11 % (≈800 m). Single source of truth `AshNeo4j.Geo.haversine_meters/2`, shared by `st_distance` and `st_closest_point`; a sandbox test asserts the paths stay in step.

* **`st_*` expression functions extended** (#274) — `st_distance` / `st_dwithin` / `st_intersects` / `st_contains` / `st_within` now operate on `%Geo.*{}` argument shapes across the full geometry surface. Pushdown gating reads the attribute's `geo_types` constraint rather than the (now-removed) type-module identity.

* **Exact, hole-aware polygon predicates** (#267) — `st_contains` and `st_intersects` refine via [`topo`](https://hex.pm/packages/topo) on the actual `%Geo.*{}` rings, replacing the bbox approximation. A point in the bounding box but outside the ring is correctly excluded; a point in an interior ring (hole) is not contained; a LineString that crosses a Polygon **without** a vertex inside it correctly intersects. Inside `Ash.Query.filter`, `st_contains` keeps the indexed `point.withinBBox` bbox **prefilter** in Cypher and runs the exact `topo` test in-memory over the candidates (a true match always lies within the bbox, so the prefilter never drops one). Adds `topo ~> 1.0` runtime dep.

* **Exact geometry-to-Point distance** (#279) — `st_distance` (and `st_dwithin`, which delegates to it) now measures **any geometry to a Point** exactly: LineString/MultiLineString use the true closest-point-on-**segment** instead of closest-vertex (the old approximation could overstate a mid-edge proximity by tens of kilometres — e.g. 78.7 km reported where the perpendicular distance is 55.7 km), and Polygon/MultiPolygon return `0` when the point is inside (hole-aware via `topo`) or the nearest-boundary distance otherwise. `st_closest_point` likewise returns the closest point on the nearest segment of a LineString (an interior edge point, not just a vertex). New `AshNeo4j.Geo.point_segment_meters/3` / `closest_point_on_segment/3` / `min_segment_meters/2` primitives (local equirectangular projection to find the closest point, haversine for the distance). Distance between two non-Point geometries is still deferred. Also confirms MultiLineString — the sixth RFC 7946 geometry — round-trips through storage and works across the predicates, and extends `st_contains` to accept LineString / MultiLineString containees.

* **`AshNeo4j.GeoJson`** (#274) — RFC 7946 encoder/decoder wrapping `geo`; strips the obsolete `crs` member (which `geo` emits when `srid` is set — see [felt/geo#250](https://github.com/felt/geo/issues/250)), injects the `bbox` member, key-sorts via `AshNeo4j.Util.json_encode`. `Util.to_json_safe`/`json_decode` gained symmetric Geo handling so geometries survive nesting inside JSON-stored types. Local workarounds for [ash_geo#13](https://github.com/bcksl/ash_geo/pull/13) (bare-atom `geo_types` formatter crash) and [ash_geo#14](https://github.com/bcksl/ash_geo/pull/14) (`cast_stored` map handling) are in place pending those upstream fixes.

## [v0.7.0](https://github.com/diffo-dev/ash_neo4j/compare/v0.6.0...v0.7.0) (2026-05-25)

### Features

* **Spatial types and `st_*` expressions** (#45) — first-class WGS-84 2D spatial support. New attribute types `AshNeo4j.Type.Point` (native Neo4j Point) and `AshNeo4j.Type.Box` (axis-aligned bounding box, 4-vertex straight-sided polygon on disk). Six `Ash.Query.Function` modules matching ash_geo / PostGIS signatures: `st_contains` (box-point, box-box), `st_within`, `st_intersects`, `st_distance` (point-point, with comparison pushdown), `st_distance_in_meters` (alias), `st_dwithin` (point-point). Predicates push down to native Cypher (`point.distance`, `point.withinBBox`) wherever possible; in-memory `evaluate/1` is the correctness fallback. Box's on-disk storage uses a 4-Point vertex array plus 4 scalar bbox-corner companion properties (`<prop>.bbSW/.bbSE/.bbNE/.bbNW`) written by a generic `companions/1` callback on the Type module — the same shape future Polygon support ([#267](https://github.com/diffo-dev/ash_neo4j/issues/267)) will use, so no data migration when Polygon lands. The bbox companions are scalar Point properties specifically to be indexable via Neo4j's POINT index — storage is **indexable, not yet indexed** (operators run `CREATE POINT INDEX` themselves; lifecycle management is future work). Documentation in `usage-rules/spatial.md`. Requires `bolty >= 0.0.13` for native Point property serialisation ([bolty#32](https://github.com/diffo-dev/bolty/issues/32)).

* **Combination queries** (#10) — support for all five `Ash.Query.Combination` types (`:base`, `:union`, `:union_all`, `:intersect`, `:except`). Combinations of only `:union` or only `:union_all` push down to a single Cypher `CALL { … UNION/UNION ALL … } WITH s OPTIONAL MATCH (s)-[r]-(d) RETURN s, r, d` block, with per-branch parameter prefixing to avoid name collisions. Combinations involving `:intersect`, `:except`, or mixed union types take an in-memory orchestration path — each branch runs returning just node ids (`id(s) AS sid`), the set operation is computed in Elixir over `MapSet`s, then a final `MATCH WHERE id(s) IN $ids` fetches the keep-set with the standard OPTIONAL MATCH enrichment. Cypher has no native `INTERSECT`/`EXCEPT`; the in-memory implementation is the honest answer. Documentation in `usage-rules/combination-queries.md`. New `AshNeo4j.Cypher.Query` builders: `branch_node_read/3`, `branch_node_read_ids/3`, `combination_block/2`, `node_read_by_ids/2`; new `param_prefix:` opt on `node_read_filtered/3` and `build_conditions/3`. New `AshNeo4j.Cypher.Call` clause type.

## [v0.6.0](https://github.com/diffo-dev/ash_neo4j/compare/v0.5.1...v0.6.0) (2026-05-19)

### Breaking Changes

* **Introspection API renamed** (#105) — `AshNeo4j.DataLayer.Info` and `AshNeo4j.DataLayer.Domain.Info` are now generated by `Spark.InfoGenerator`. AshNeo4j now declares a direct `spark >= 2.7.0` dependency to guarantee availability. All functions follow the InfoGenerator convention: `neo4j_label/1` returns `{:ok, value} | :error`; `neo4j_label!/1` returns the value or raises; list options (`relate`, `guard`, `skip`) always return the list via the `!` variant. Previous hand-rolled helpers (`label/1`, `relate/1`, `guard/1`, `skip/1`) are removed.

### Features

* **Domain fragment label** (#261) — domains can declare a cross-domain graph label via `AshNeo4j.DataLayer.Domain` (`use Ash.Domain, extensions: [AshNeo4j.DataLayer.Domain]` with `neo4j do label :MyLabel end`). The fragment label is written as an additional Neo4j node label on CREATE, enabling polymorphic graph traversals across domains. Exposed via `ResourceInfo.domain_fragment_label/1` and included in `ResourceInfo.all_labels/1` and `ResourceInfo.mapping/1`.

### Bug Fixes

* **`belongs_to` source attribute always nil after read** (#258) — `belongs_to` source attributes (e.g. `specification_id`) were correctly populated on create but lost on any subsequent read. The enrichment step now correctly extracts the relationship attribute from the destination node returned by the OPTIONAL MATCH traversal when the source resource uses a fragment-inherited relationship whose destination lives in a different domain.

* **Domain fragment label dropped on Ash 3.25+** — `ResourceInfo.all_labels/1` was returning the compile-time persisted label list, which is baked before the domain extension compiles under Ash 3.25's updated compilation order, causing the domain fragment label to be silently omitted. `all_labels/1` now always computes dynamically from the individual label accessors, consistent with how `mapping/1` already worked.

### Improvements

* **Scalar filter pushdown for aggregates** (#253) — filtered aggregates whose filter consists entirely of scalar `==` equality predicates on non-embedded destination attributes now push a `WHERE d.prop = $val` clause directly into Cypher, avoiding full destination record loading in Elixir. Complex filters (OR, embedded fields, non-equality operators) continue to use the Elixir-side path introduced in #252.

## [v0.5.1](https://github.com/diffo-dev/ash_neo4j/compare/v0.5.0...v0.5.1) (2026-05-10)

### Improvements

* **Documentation** (#249) — ex_doc configuration overhauled: extras reorganised with titled entries, module groups defined for AshNeo4j, Introspection, Cypher, Utilities and Internals, Livebook added to How To, CHANGELOG included in About AshNeo4j, maintainer contact updated.

### Bug Fixes

* **Aggregate filters honoured** (#252) — filters declared via `filter expr(...)` on aggregate definitions were silently dropped. Filtered aggregates now load full destination records in Elixir and apply `Ash.Filter.Runtime.filter_matches/3` per source group before reducing. The fast Cypher push-down path is preserved for unfiltered aggregates.

* **Aggregate names with `?` suffix** (#251) — aggregate names following the Elixir predicate convention (e.g. `exists :cvc_defined?, :characteristics`) caused Neo4j to reject the generated Cypher with an invalid identifier error. Column aliases are now backtick-quoted, allowing any valid Elixir atom as an aggregate name.

## [v0.5.0](https://github.com/diffo-dev/ash_neo4j/compare/v0.4.1...v0.5.0) (2026-05-08)

### Features

* **Aggregates** — full support for `:count`, `:exists`, `:sum`, `:avg`, `:min`, `:max`, `:first`, `:list` aggregate kinds, declared in the standard Ash `aggregates` block. Aggregates are executed as Cypher `OPTIONAL MATCH` traversals; single-hop and multi-hop relationship paths are both supported.
* **Aggregates on embedded/JSON-type fields** — when `field:` points to an attribute stored as JSON (`Ash.TypedStruct`, `Ash.Type.NewType`, embedded resources, `Ash.Type.Map`, etc.) AshNeo4j collects raw JSON from Neo4j and deserializes in Elixir. `:list` and `:first` return fully-typed structs; `:sum`/`:avg`/`:min`/`:max` work on directly comparable values.
* **Expression aggregates (`expr:`)** — programmatic aggregate API (`Ash.aggregate/3`) accepts `expr:` to aggregate over a sub-field of an embedded struct or any Ash expression, without needing to elevate the field. Fetches full destination records and evaluates expressions in Elixir.
* **Expression calculations** — `calculate :name, :type, expr(...)` declarations are now evaluated in Elixir after records are loaded. Supports load (`Ash.load!`), filter (`Ash.Query.filter`), and sort (`Ash.Query.sort`). Embedded struct fields work directly via `get_path` — no elevation needed.

### Improvements

* Cypher query struct family extended; `Neo4jHelper` refactored to use it
* Calculation-based filter predicates are excluded from Cypher WHERE and evaluated in-memory via `Ash.Filter.Runtime`
* Calculation-based sort terms are applied in Elixir after records are loaded

## [v0.4.1](https://github.com/diffo-dev/ash_neo4j/compare/v0.4.0...v0.4.1) (2026-05-06)

### What's Changed
* fix in_transaction? by @matt-beanland in https://github.com/diffo-dev/ash_neo4j/pull/226
* fixed sandbox and non-sandbox paths by @matt-beanland in https://github.com/diffo-dev/ash_neo4j/pull/227
* fix unhandled throws by @matt-beanland in https://github.com/diffo-dev/ash_neo4j/pull/228

## [v0.4.0](https://github.com/diffo-dev/ash_neo4j/compare/v0.3.1...v0.4.0) (2026-05-01)

### Features:
* real Neo4j transactions via `Bolty.transaction` — `can?(_, :transact)` now advertised, rollback genuinely aborts the database transaction
* `AshNeo4j.Sandbox` — test isolation adapter analogous to `Ecto.Adapters.SQL.Sandbox`, enabling safe parallel test execution with `async: true`

### Improvements:
* silenced spurious runtime `Logger.warning` calls that fired on normal OPTIONAL MATCH traversal
* full test suite parallelised with `async: true`

## [v0.3.1](https://github.com/diffo-dev/ash_neo4j/compare/v0.3.0...v0.3.1) (2026-04-23)

This release changes the storage type for Ash.Type.DateTime, Ash.Type.UtcDateTime and Ash.Type.UtcDateTimeUsec

### What's Changed
* use native neo4j 5.x datetime by @matt-beanland

## [v0.3.0](https://github.com/diffo-dev/ash_neo4j/compare/v0.2.15...v0.3.0) (2026-04-18)

This release changes the storage type for most types. Ash.Type dump_to_native/cast_stored are used where possible.T
String.Chars is no longer required and JSON blobs/Base64 are employed. Native Neo4j types are used except for datetime, instead we use ISO8601 strings to work around Neo4j 5.x incompatibility. There is no data migration supported.

### What's Changed
* 196 remove need for structs to implement stringchars by @matt-beanland in https://github.com/diffo-dev/ash_neo4j/pull/197
* reduced advertised capability, fixed calculations by @matt-beanland in https://github.com/diffo-dev/ash_neo4j/pull/198
* refactored transformers as persisters, split DataLayer and Resource Info by @matt-beanland in https://github.com/diffo-dev/ash_neo4j/pull/201
* updated deps and reinstated keyword tests by @matt-beanland in https://github.com/diffo-dev/ash_neo4j/pull/204
* fixed persister and improved verifier to verify all labels by @matt-beanland in https://github.com/diffo-dev/ash_neo4j/pull/205
* added encoding test and fixed json_encode for map by @matt-beanland in https://github.com/diffo-dev/ash_neo4j/pull/207
* added defensive casting, returning error tuple by @matt-beanland in https://github.com/diffo-dev/ash_neo4j/pull/209
* expression calculations in memory by @matt-beanland in https://github.com/diffo-dev/ash_neo4j/pull/210

## [v0.2.15](https://github.com/diffo-dev/ash_neo4j/compare/v0.2.14...v0.2.15) (2026-03-19)

### Fixes

* fix domain label incorrect

## [v0.2.14](https://github.com/diffo-dev/ash_neo4j/compare/v0.2.13...v0.2.14) (2026-03-19)

### Fixes

* fix relationship enrichment inconsistent across neo4j versions

## [v0.2.13](https://github.com/diffo-dev/ash_neo4j/compare/v0.2.12...v0.2.13) (2026-03-12)

### Features

* translate using attribute source (translate DSL removed)
* nodes are also labelled with domain label

### Fixes

* fixed dates and times not native

### Maintenance

* uses bolty at https://github.com/diffo-dev/bolty, a reluctant fork of boltx
* updated deps and tool versions
* improved info documenation

## [v0.2.12](https://github.com/diffo-dev/ash_neo4j/compare/v0.2.11...v0.2.12) (2025-11-18)

### Features

* 173 relationship source attribute filtering by @matt-beanland in #174

### Maintenance

* added deep wiki badge by @matt-beanland in #171

## [v0.2.11](https://github.com/diffo-dev/ash_neo4j/compare/v0.2.10...v0.2.11) (2025-10-13)

### Features

* REUSE compliant

### Fixes

* updated ash dependency for CVE-2025-48043 fix

## [v0.2.10](https://github.com/diffo-dev/ash_neo4j/compare/v0.2.9...v0.2.10) (2025-09-09)

### Maintenance

* fixed update on_lookup relate on has_many exclusivity

## [v0.2.9](https://github.com/diffo-dev/ash_neo4j/compare/v0.2.8...v0.2.9) (2025-08-16)

### Maintenance

* fixed Ash.Error.Unknown when reading structs embedded in structs

## [v0.2.8](https://github.com/diffo-dev/ash_neo4j/compare/v0.2.7...v0.2.8) (2025-08-14)

### Features

* relate destination node label
* independent relationships
* simplified dsl

### Maintenance

* fixed unexpected empty query result
* fixed has_many enrichment incorrect cypher
* fixed create with multiple relationships doesn't relate nodes

## [v0.2.7](https://github.com/diffo-dev/ash_neo4j/compare/v0.2.6...v0.2.7) (2025-08-03)

### Features

* relates node cypher avoids cartesian product warning

### Maintenance

* fixed Ash.Error.Unknown no result to unrelate nodes
* fixed create or update belongs_to on same resoruce adds rather than replaces
* fixed Ash.Error.Unknown no case clause matching on update
* fixed guard edge label regex
* fixed sorting not working
* fixed nested calculations with references are nil

## [v0.2.6](https://github.com/diffo-dev/ash_neo4j/compare/v0.2.5...v0.2.6) (2025-07-25)

### Maintenance

* fixed nested calculations with references are nil
* fixed cypher error when filtering on atom type
* fixed Ash.Error.Unknown when a delete is guarded
* fixed Ash.Error.Unknown invalid filter statement provided

## [v0.2.5](https://github.com/diffo-dev/ash_neo4j/compare/v0.2.4...v0.2.5) (2025-07-21)

### Features:

* guard against destroy
* improved has_one and belongs_to enrichment
* improved logging

### Maintenance

* fixed destroy should fail when destination has allow_nil?: false

## [v0.2.4](https://github.com/diffo-dev/ash_neo4j/compare/v0.2.3...v0.2.4) (2025-07-16)

### Features:

* support AshStateMachine
* improved enrichment
* query on relationship attribute
* create with multiple relationships

### Maintenance

* fixed Ash.Error.Unknown no function matching clause in AshNeo4j.Cypher.expression/4

## [v0.2.3](https://github.com/diffo-dev/ash_neo4j/compare/v0.2.2...v0.2.3) (2025-07-10)

### Features:

* expression calculations
* unloaded attributes are Ash.NotLoaded
* improved metadata
* improved relate error messages
* improved relate verification

## [v0.2.2](https://github.com/diffo-dev/ash_neo4j/compare/v0.2.1...v0.2.2) (2025-06-26)

### Maintenance:

* refactored tests
* fixed Ash.Error.Unknown when filtering using contains
* fixed Ash.Error.Unknown in datalayer when relate not defined

## [v0.2.1](https://github.com/diffo-dev/ash_neo4j/compare/v0.2.0...v0.2.1) (2025-06-17)

### Features:

* many to many relationship (back to back has_many)
* has one relationship

## [v0.2.0](https://github.com/diffo-dev/ash_neo4j/compare/v0.1.6...v0.2.0) (2025-06-05)

### Features:

* improved BoltxHelper
* create relate
* livebook

## [v0.1.6](https://github.com/diffo-dev/ash_neo4j/compare/v0.1.5...v0.1.6) (2025-06-02)

### Features:

* embedded resources
* nil attributes
* nil relationship attributes

## [v0.1.5](https://github.com/diffo-dev/ash_neo4j/compare/v0.1.4...v0.1.5) (2025-05-31)

### Features:
* logger
* upsert nodes
* optional label

## [v0.1.4](https://github.com/diffo-dev/ash_neo4j/compare/v0.1.3...v0.1.4) (2025-05-28)

### Features:
* spark improvements

## [v0.1.3](https://github.com/diffo-dev/ash_neo4j/compare/v0.1.2...v0.1.3) (2025-05-24)

### Features:
* sort, offset, limit

## [v0.1.2](https://github.com/diffo-dev/ash_neo4j/compare/v0.1.1...v0.1.2) (2025-05-23)

### Features:
* property types, duration, relate, destroy

## [v0.1.1](https://github.com/diffo-dev/ash_neo4j/compare/v0.1.0...v0.1.1) (2025-05-05)

### Features:
* create

### Bug Fixes:
* read arbitrary resource

## [v0.1.0](https://github.com/diffo-dev/ash_neo4j/compare/v0.1.0...v0.1.0) (2025-04-30)

### Features:
* initial version, read only














