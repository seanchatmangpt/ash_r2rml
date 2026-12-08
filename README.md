<!--
SPDX-FileCopyrightText: 2025 Matthew Graham Beanland and contributors
SPDX-FileCopyrightText: 2026 ash_r2rml contributors

SPDX-License-Identifier: MIT
-->

# AshR2RML (`ash_r2rml`)

**Semantic mappings for Ash. Keep PostgreSQL relational; expose the same admitted subject as RDF.**

AshR2RML is an Ash extension, published as the Hex package `ash_r2rml` (version `26.11.25` in `mix.exs`),
described there as the "W3C R2RML and RDF semantic mapping compiler for Ash Framework".
`lib/ash_r2rml.ex` calls it a "semantic mapping compiler between Ash resources and W3C R2RML": an Ash
application persists through its normal data layer (typically AshPostgres) while exposing the same
state as RDF through standards-oriented R2RML Turtle (`AshR2RML.R2RML.render/1`) and the in-process
`AshR2RML.OBDA.InMemory` backend, the only OBDA backend in the tree. No external engine is verified.

AshR2RML is **not** a graph database, **not** an `Ash.DataLayer`, and **not** a database-side
SPARQL-to-SQL rewriting engine. SPARQL is evaluated in-process by the GraphLaw engine (`graphlaw_ex`,
reached through `AshR2RML.SPARQL.Local` and `AshR2RML.Graphlaw`) over rows read through Ash.

## Scope

**Shipped**

- Sole runtime OBDA backend: `AshR2RML.OBDA.InMemory` (Ash-mediated `Ash.read/2` under the caller's
  actor/tenant). The public entry point is `AshR2RML.OBDA.query/3`, which bounds every evaluation with
  `max_rows`, `max_triples`, `max_heap_words` (worker-process isolation) and `timeout_ms`. Attributes
  marked `sensitive?: true` are refused unless `allow_sensitive?: true` (alias `:allow_sensitive`).
- `Ash.Query` narrowing is limited to constant-subject lookups plus resource preflight pruning.
  General pushdown is a no-op: `:pushdown` is accepted and ignored, and FILTER, ORDER BY and
  LIMIT/OFFSET are evaluated by the engine after a bounded read (`lib/ash_r2rml/obda.ex`).
- Runtime deps (`mix.exs` `deps/0`): `ash`, `db_connection`, `graphlaw_ex`, `spark`, `jason`,
  `telemetry`; `igniter` is optional. Zero Java, zero JDBC, no data-layer dependency; all reads go
  through Ash actions.
- `graphlaw_ex` is a sibling path dep by default (`../graphlaw/graphlaw_ex`, override
  `ASH_R2RML_GRAPHLAW_EX_PATH`), or the Hex requirement `~> 26.11.25` when `ASH_R2RML_HEX_DEPS=1`
  (`mix.exs` `graphlaw_ex_dep/0`). Run `mix graphlaw_ex.fetch` once to download the WASM artifact, or
  set `GRAPHLAW_WASM_PATH` / `config :ash_r2rml, :graphlaw_wasm_path` (`lib/ash_r2rml/graphlaw.ex`
  `wasm_path/0`). The WASM artifact is not in the Hex tarball; CI runs the fetch step before compile
  and test (`.github/workflows/ci.yaml`).
- Lease policy: `config :ash_r2rml, :graphlaw_lease_policy` defaults to `:required`
  (`config/config.exs`), so a `law` request with no signed lease is refused. `AshR2RML.Graphlaw.run/3`
  forwards the request unchanged and adds no lease; callers sending lease-less `law` requests must
  change the policy or carry a signed lease (`lease: %{signed_lease: s}` or `signed_lease: s`).
  Other ops (e.g. `capabilities`) are not gated by the lease policy: the gate lives in the sibling
  dependency, where `GraphlawEx.Authority.check_lease_policy/3` matches only `"law"` and passes every
  other op (`/Users/sac/graphlaw`, `lib/graphlaw_ex/authority.ex:446-463`).
- Engine refusals become `%AshR2RML.Error{}` through `AshR2RML.Graphlaw.translate_refusal/1`. Its
  `map_code/3` sends the lease-authority codes (`:malformed_lease`, `:lease_not_carried`,
  `:trusted_keys_absent`, `:ceiling_unmet`) to `REFUSED_UNAUTHORIZED`, except `:ceiling_unmet` with
  `required_by: "lease_policy"`, which becomes `REFUSED_LEASE_REQUIRED`. `:call_timeout` and
  `:fuel_exhausted` become `REFUSED_QUERY_TIMEOUT`; any code not listed falls through to
  `REFUSED_WORKER_CRASHED`.
- No external-engine OBDA is verified; the earlier Ontop/JDBC adapter was removed.
- R2RML Turtle from `AshR2RML.R2RML.render/1` is the frozen wire contract for a downstream
  PurRDF/graphlaw backend (`AGENTS.md`, "Unreleased handoff contract").

**Explicitly NOT built**

- Federated query mesh (no multi-endpoint federation or `SERVICE` routing; no HTTP SPARQL endpoint
  client, so the release is zero-egress)
- Reverse actuation (RDF writes back into Ash)
- AOT `.rq` compile
- Live streaming

**Documented divergence.** Ash field policies strip fields per actor on the Ash-mediated path. R2RML
Turtle rendered for a SQL/Postgres-backed engine reads columns directly and cannot apply those field
policies, so the two surfaces can differ for the same subject. `AshR2RML.Security.sanitize_mapping/2`
(`lib/ash_r2rml/security.ex`, wired into `AshR2RML.Compiler.compile_resources/1`) strips
field-policy-gated attributes from rendered R2RML only for resources whose data layer is not
`Ash.DataLayer.Ets` (an unrecognized layer fails closed), and strips `sensitive?: true` attributes for
every data layer; both exclusions are recorded in `mapping.metadata` and neither blocks compilation
(`AGENTS.md`, "Query backend security").

## Why AshR2RML

A conventional semantic integration often starts too late:

```text
application schema → database tables → retrofit RDF mapping
```

AshR2RML starts from the Ash resource instead: the resource declares its semantics once, and the R2RML
mapping is compiled from it. PostgreSQL remains the operational store; R2RML defines a semantic
projection over it. The same facts are not synchronized between two databases.

```text
Ash.Resource + semantic mapping
             │
             ▼
      AshR2RML.Mapping
         ╱         ╲
        ▼           ▼
  AshPostgres     R2RML
        │           │
        ▼           ▼
   PostgreSQL   virtual RDF graph
        │           │
        └─────┬─────┘
              ▼
       ONE SUBJECT
       SQL / Ash / SPARQL
```

That gives an application three query surfaces over one admitted subject: Ash queries and actions for
application behavior, SQL for relational analytics and operations, and SPARQL over the virtual RDF
graph for semantic interoperability.

## Installation

Add AshR2RML beside the Ash data layer you already use. The floors in `mix.exs` are Elixir `~> 1.18`
and `ash ~> 3.0 and >= 3.38.0`; `.tool-versions` pins `elixir 1.18.4-otp-27` and `erlang 27.2.4`.

```elixir
def deps do
  [
    {:ash, "~> 3.0 and >= 3.38.0"},
    {:ash_postgres, "~> 2.0"},  # your own data layer; only a test dep of ash_r2rml
    {:ash_r2rml, "~> 26.11"}
  ]
end
```

AshR2RML has no data-layer dependency and does not replace AshPostgres. A resource continues to use its
normal data layer:

```elixir
defmodule MyApp.Person do
  use Ash.Resource,
    domain: MyApp.Domain,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshR2RML.Resource]
end
```

With Igniter available, the installer task `ash_r2rml.install` (also `igniter.install ash_r2rml` from
within Igniter) wires the Spark formatter plugin and `.formatter.exs`; pass `--target MyApp.SomeResource`
to patch one resource (`lib/mix/tasks/ash_r2rml.install.ex`).

## Ash-first quick start

Define the relational resource normally, then add only the semantic information Ash cannot infer.
The DSL has two sections (`lib/ash_r2rml/resource.ex`, `sections: [@r2rml, @sparql]`): `r2rml` holds
the entities `class`, `subject`, `property`, `temporal`, `reference` and `graph`, and `sparql` holds
the entity `query` (defined in `lib/ash_r2rml/resource/dsl/sparql_query.ex`; `sparql_query` is only
the module-attribute name).

```elixir
defmodule MyApp.Person do
  use Ash.Resource,
    domain: MyApp.Domain,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshR2RML.Resource]

  postgres do
    table "people"
    repo MyApp.Repo
  end

  r2rml do
    class "http://xmlns.com/foaf/0.1/Person"

    subject template: "urn:uuid:{id}", term_type: :iri

    property :name, "http://xmlns.com/foaf/0.1/name"
  end

  attributes do
    uuid_primary_key :id

    attribute :name, :string do
      allow_nil? false
      public? true
    end
  end
end
```

AshR2RML introspects the Ash resource, its data layer metadata, attributes, identities and
relationships (`lib/ash_r2rml/introspection.ex`) and compiles them into a normalized mapping.

```elixir
mapping = AshR2RML.Resource.Info.mapping(MyApp.Person)
{:ok, turtle} = AshR2RML.R2RML.render([MyApp.Person])
File.write!("priv/r2rml/application.ttl", turtle)
```

From the command line, the `ash_r2rml.render` task renders Turtle for resources or an `Ash.Domain`
(`Mix.Tasks.AshR2rml.Render`, `lib/mix/tasks/ash_r2rml.render.ex`); `-o PATH` writes to a file.

The resulting triples map is equivalent in shape to:

```turtle
<#Person>
    a rr:TriplesMap ;
    rr:logicalTable [ rr:tableName "people" ] ;
    rr:subjectMap [
        rr:template "urn:uuid:{id}" ;
        rr:class foaf:Person ;
        rr:termType rr:IRI
    ] ;
    rr:predicateObjectMap [
        rr:predicate foaf:name ;
        rr:objectMap [
            rr:column "name" ;
            rr:datatype xsd:string
        ]
    ] .
```

## Relationships are semantic edges

Ash relationships are first-class inputs to the mapping compiler.

```elixir
r2rml do
  reference :organization, "https://schema.org/memberOf"
end

relationships do
  belongs_to :organization, MyApp.Organization do
    allow_nil? false
  end
end
```

For a relational data layer, AshR2RML derives the join from the relationship metadata and emits an R2RML
reference object map. Adding `use Ash.Domain, extensions: [AshR2RML.Domain]` verifies at compile time
that every reference object map's parent is in the domain, has a subject map and resolves
(`lib/ash_r2rml/domain.ex`).

One admitted relationship therefore has two projections: the PostgreSQL FK / join structure, and the
R2RML `rr:RefObjectMap` / RDF object property. AshR2RML refuses mappings that cannot be derived
without inventing semantics.

## Semantic identity

Database identity and RDF identity are separate concerns. Subject maps may be an IRI template, a
column, a constant IRI, or a blank node where explicitly configured (`lib/ash_r2rml/resource/dsl/subject.ex`).

```elixir
r2rml do
  class "https://schema.org/Organization"

  subject template: "urn:uuid:{tenant_id}-{id}", term_type: :iri
end
```

Every template field must resolve to an admitted Ash attribute. Subject construction is validated at
compile time; invalid or ambiguous identity mappings are refused rather than guessed.
`AshR2RML.Subject.to_iri/2` and `from_iri/2` convert between record keys and subject IRIs, refusing
templates whose inversion is not exact (`lib/ash_r2rml/subject.ex`).

## Datatypes

AshR2RML maps Ash types to RDF datatypes through the explicit registry in
`lib/ash_r2rml/datatype_registry.ex` (`@builtins`, `resolve/3`):

| Ash type | RDF datatype |
|---|---|
| `:string` | `xsd:string` |
| `:integer` | `xsd:integer` |
| `:float` | `xsd:double` |
| `:boolean` | `xsd:boolean` |
| `:decimal` | `xsd:decimal` |
| `:date` | `xsd:date` |
| `:time` | `xsd:time` |
| UTC and naive datetime types | `xsd:dateTime` |
| `:uuid`, `:uuid_v7` | `xsd:string` unless overridden |
| `:duration` (`Ash.Type.Duration`) | `xsd:duration` |
| `:vector` | `xsd:string` |

A type with no lawful mapping is `UNSUPPORTED_ASH_TYPE`; it is never silently coerced to a string.
Custom Ash types implement the `AshR2RML.Type` behaviour to define their RDF term and datatype IRI
(`lib/ash_r2rml/type.ex`).

## The mapping intermediate representation

Every public entry path compiles to the same IR, defined in `lib/ash_r2rml/mapping.ex`:

```text
AshR2RML.Mapping.Resource
AshR2RML.Mapping.SubjectMap
AshR2RML.Mapping.PredicateObjectMap
AshR2RML.Mapping.ReferenceObjectMap
AshR2RML.Mapping.JoinCondition
AshR2RML.Mapping.Datatype
AshR2RML.Mapping.GraphMap
```

This representation is deliberately close to R2RML terminology. It is inspectable, deterministic, and
independent of any one application ontology. `AshR2RML.Compiler.compile/2` accepts a resource, a list,
or an `Ash.Domain` (expanded to the domain's resources carrying the extension) and returns an
`AshR2RML.Mapping.Bundle`; `AshR2RML.validate/1` wraps compile and render into an
`AshR2RML.CompilationReceipt` (`lib/ash_r2rml.ex`, `lib/ash_r2rml/compiler.ex`).

```elixir
%AshR2RML.Mapping.Resource{
  ash_resource: MyApp.Person,
  logical_table: %AshR2RML.Mapping.LogicalTable{table_name: "people"},
  subject_map: %AshR2RML.Mapping.SubjectMap{...},
  class_iris: ["http://xmlns.com/foaf/0.1/Person"],
  predicate_object_maps: [...],
  reference_object_maps: [...],
  graph_maps: [],
  identities: [],
  metadata: %{}
}
```

## Unreleased capabilities

Named graphs (`graph "iri"`, `lib/ash_r2rml/resource/dsl/graph.ex`), money composites
(`AshR2RML.Money`, `lib/ash_r2rml/money.ex`), temporal intervals (`temporal start_attribute:,
end_attribute:`, `lib/ash_r2rml/temporal.ex`), the AshCloak enclave guard
(`test/cloak_enclave_guard_test.exs`), and opt-in strict domain mode
(`r2rml_domain do strict? true end`, `lib/ash_r2rml/domain.ex`). Downstream handoff contract:
deterministic R2RML, canonical N-Quads (`AshR2RML.NQuads`), the invertible `AshR2RML.Subject` codec,
and the `AshR2RML.OBDA.Result` digest. Details and status: `CHANGELOG.md` under "Unreleased".

## GraphLaw engine

RDF and SPARQL run on `graphlaw_ex`, a sibling path dep (there is no `graphlaw_ex` entry in
`mix.lock`) that `priv/graphlaw.pins` records as verified against `graphlaw_version=26.11.25`: typed
ops via `AshR2RML.Graphlaw` (`GraphlawEx.Capability.Dispatch`), a supervised `GraphlawEx.Pool`,
publication leases (`AshR2RML.Security.authorize_publication/3`, lease policy `:required` by
default), an optional kill-switch (`:kill_switch_path`), and engine limits. The `ash_r2rml.verify_pins`
task compares `priv/graphlaw.pins` with the live engine (`lib/mix/tasks/ash_r2rml.verify_pins.ex`).
See `usage-rules/graphlaw.md`.

## Typed refusals

AshR2RML fails closed at semantic boundaries. Mapping failures are typed `AshR2RML.Refusal` structs
(`lib/ash_r2rml/mapping.ex`, a `Splode.Error`); engine and runtime failures are `AshR2RML.Error`
structs whose catalog is `AshR2RML.Error.codes/0` (`lib/ash_r2rml/error.ex`). Representative codes:

```text
REFUSED_INVALID_CLASS_IRI
REFUSED_MISSING_SUBJECT_MAP
REFUSED_NON_UNIQUE_SEMANTIC_IDENTITY
REFUSED_UNMAPPED_DATATYPE
REFUSED_AMBIGUOUS_RELATIONSHIP
REFUSED_INVALID_JOIN_CONDITION
REFUSED_RELATIONSHIP_WITHOUT_PREDICATE
REFUSED_R2RML_JOIN_WITHOUT_IDENTITY
REFUSED_UNPROVEN_EQUIVALENCE
UNSUPPORTED_TERM_TYPE
UNSUPPORTED_ASH_TYPE
```

No mapping path silently drops a resource, attribute, relationship, or identity.

## Virtual RDF, not RDF synchronization

AshR2RML generates mappings; `AshR2RML.OBDA.InMemory` executes SPARQL by reading through Ash
(policies, field policies, tenants and the resource's own data layer), then evaluating in-process.

```text
SPARQL
   │
   ▼
OBDA.InMemory
   │ Ash.read (policy, tenant, limits)
   ▼
Ash data layer (ETS / SQLite / PostgreSQL)
```

There is no RDF replication requirement and no dual-write protocol. The RDF graph is virtual unless the
application deliberately materializes it elsewhere: the Postgres row/FK state is the source of truth,
and RDF triples are a semantic projection of that state.

## Architecture invariant

| Semantic construct | Ash | Relational projection | R2RML |
|---|---|---|---|
| RDF/OWL class | Resource | table/view | `rr:class` |
| datatype property | attribute | column/expression | predicate-object map |
| object property | relationship | FK/join | reference object map |
| semantic identity | subject DSL / Ash identity | unique key(s) | subject map |
| datatype | Ash type | storage type | `rr:datatype` |
| required property | `allow_nil? false` | NOT NULL where applicable | shape constraint |
| one-to-one / many-to-one | relationship | FK | reference object map |
| many-to-many | relationship/join resource | join table | chained reference maps |

R2RML should name and expose relationships the relational model already preserves. It should not repair
a semantically impoverished schema.

## Verification model

AshR2RML treats compile success as a checkpoint, not the crown. The verified path is in-process: Ash
resources, the mapping IR, `OBDA.InMemory` (`Ash.read/2`, actor/tenant), then the GraphLaw engine via
`SPARQL.Local`. The semantic identity and required relationships returned through SPARQL must match the
subject visible through Ash. Rendered R2RML Turtle for an external R2RML engine is not exercised
against any such engine.

## Project standing (the repository's own vocabulary)

The HEAD `README.md` describes AshR2RML as **PARTIAL_ALIVE**, not a finished product (`README.md:429`),
using the standing vocabulary that `AGENTS.md` defines under "Evidence / standing" (`AGENTS.md:26`:
`UNKNOWN | PARTIAL_ALIVE | ALIVE | BLOCKED | BUILD_BROKEN | UNSUPPORTED`); `AGENTS.md` itself only
defines that vocabulary and does not assign the standing. `AshR2RML.validate/1` returns a `:PARTIAL_ALIVE`
receipt because it executes the canonical mapping IR and R2RML render but blocks on SPARQL/SQL behavioral
parity and cutover authority (`lib/ash_r2rml.ex`). The current surface:

- `AshR2RML.Compiler.compile/2` accepts a resource, a list, or an `Ash.Domain`.
- The `ash_r2rml.render` task renders R2RML Turtle for resources or domains. It and the
  `ash_r2rml.install` task ship in the Hex package; only the dev-only `ash_r2rml.generate_docs` task
  does not (`mix.exs` `package_files/0`, `test/hex_package_test.exs`).
- `AshR2RML.Subject.to_iri/2` and `from_iri/2` convert between records/keys and subject IRIs.
- `OBDA.InMemory` reads run with `authorize?: true` by default; weakening is explicit and refused
  otherwise (`allow_unauthorized`, `require_authorizer`, `require_tenant`).
- SELECT results without `ORDER BY` are returned in canonical row order, so output is deterministic.

The wide surface was removed on 2026-11-24 in `fcf1847` ("chore(release): v26.11.24 strip to DSL + IR +
R2RML + OBDA core", 535 files, 71,338 lines deleted: ontology-first ingestion and semantic types,
ggen packs, GraphQL projection, Reactor sagas, OCEL telemetry, knowledge hooks, VKG, federation, DfCM
and production admission) and `7140ac8` ("feat!: remove Ontop/JDBC", 14 files, 2,999 lines deleted).
The pre-strip tree is recoverable from `5defc87`, the parent of `fcf1847` (`git -C /Users/sac/ash_r2rml
log -1 --format=%P fcf1847`). OBDA verification against an external SPARQL-to-SQL engine is
UNVERIFIED by design: the Ontop/JDBC adapter is recoverable from the parent of `7140ac8` (`26f5f49`).
Evidence for the in-process path is the `InMemory` and `SPARQL.Local` suites, including field-policy
denial (`test/obda_in_memory_field_policy_denial_test.exs`) and the zero-JDBC guard
(`test/zero_jdbc_guard_test.exs`).

Never treat this README, `AGENTS.md`, or `CHANGELOG.md` as proof a capability is wired end to end;
the evidence is the cited test file and its actual passing run.

## What AshR2RML does not do

AshR2RML deliberately does not:

- replace AshPostgres, AshSql, Ecto, or another Ash data layer;
- store RDF triples itself;
- rewrite SPARQL to SQL (only constant-subject `Ash.Query` narrowing ships);
- infer arbitrary OWL semantics;
- invent missing relationship or identity information;
- make generated ontology facts executable with ambient authority.

## Development

`AGENTS.md` is the authoritative contributor contract; its "Work / verification" section lists the
verification ladder (format check, compile with warnings as errors, unit then adversarial and negative
suites, the full suite, Dialyzer, the `hex.build` step, then `bin/mutation-court`).
`.github/workflows/ci.yaml` runs that ladder in four jobs: `types` (clean resolve, format, compile,
Dialyzer, `hex.build`), `release-security` (lock determinism, WASM fetch, database-free suite,
`hex.build`), `test` (suite with `--include sqlite`), and `test-postgres` (PostgreSQL 16 service,
`--include postgres`). `test/test_helper.exs` starts ExUnit with `:postgres` excluded and `:sqlite`
included, and waits for the GraphlawEx pool; the Postgres tier needs `ASH_R2RML_POSTGRES_URL`.
`mix.exs` defines the aliases `spark.formatter`, `spark.cheat_sheets` and `ash_r2rml.codegen` (the
first two chained), `credo --strict` and `sobelow --skip`. Tagging `v*` triggers CalVer publication to
Hex.pm (`.github/workflows/release.yaml`).

Tutorial and reference docs live under `documentation/` (`documentation/tutorials/get-started.md`,
`documentation/topics/*.md`, `documentation/reference/dsl_cheatsheet.md`); per-topic contributor
rules live under `usage-rules/`. `bench/` holds `mix run` stress and memory harnesses
(`bench/README.md`, `bench/stress_and_memory_bench.exs`, `bench/stress/*.exs`, timing helpers in
`bench/support/stats.exs`) and a baseline (`bench/BASELINE-26.11.24.md`); no bench script uses Benchee,
which is only a dev/test dependency (`mix.exs:239`, `git -C /Users/sac/ash_r2rml grep -il benchee HEAD --
bench lib test` returns only `test/delta_budget_test.exs`).

## License

MIT. See `LICENSES/MIT.txt`.

## Repository status

| Item | Value |
|---|---|
| As-of commit | `ae58a8240d` (`ae58a8240d901b8926d3f84db7f172c5832bdb08`, `git -C /Users/sac/ash_r2rml rev-parse HEAD`) |
| Branch | `main` (`git -C /Users/sac/ash_r2rml rev-parse --abbrev-ref HEAD`) |
| Primary language | Elixir. The 59,465 counted source lines are the `.ex`/`.exs` files under `lib/`, `test/` and `bench/` (`git -C /Users/sac/ash_r2rml ls-tree -r --name-only HEAD \| grep -E '^(lib\|test\|bench)/.*\.exs?$' \| while read f; do git -C /Users/sac/ash_r2rml show "HEAD:$f"; done \| wc -l`); the whole-tree `.exs?` figure is 59,852 because it also counts `mix.exs`, `.formatter.exs`, `.dialyzer_ignore.exs` and `config/*.exs` (same command with `grep -E '\.exs?$'`). The next group is YAML at 517 lines (`git -C /Users/sac/ash_r2rml ls-tree -r --name-only HEAD \| grep -E '\.ya?ml$' \| while read f; do git -C /Users/sac/ash_r2rml show "HEAD:$f"; done \| wc -l`) |
| Active source lines | `lib/` `.ex`: 14,663 lines in 71 files (`git -C /Users/sac/ash_r2rml ls-tree -r --name-only HEAD \| grep -E '^lib/.*\.ex$' \| while read f; do git -C /Users/sac/ash_r2rml show "HEAD:$f"; done \| wc -l`; file count via the same `ls-tree` piped to `wc -l`) |
| Test and bench lines | `test/` `.exs`: 33,060 lines in 275 files (same command with `^test/.*\.exs$`); `test/support/` `.ex`: 4,094 lines (`^test/support/.*\.ex$`); `bench/` `.exs`: 7,648 lines (`^bench/.*\.exs$`) |
| Last commit | 2026-12-05T21:52:26-08:00, "chore: preserve in-flight work (sweep 2026-12-05)" (`git -C /Users/sac/ash_r2rml log -1 --format='%cI %s'`) |
| README last changed | 2026-12-05 (`git -C /Users/sac/ash_r2rml log -1 --format=%cI -- README.md`) |
| Status | active |
| Evidence | HEAD is 3 days before the as-of date 2026-12-08, and 79 of 1,421 commits landed since 2026-11-08 (`git -C /Users/sac/ash_r2rml log --since=2026-11-08 --format=%h \| wc -l`; `git -C /Users/sac/ash_r2rml log --format=%h \| wc -l`) |
