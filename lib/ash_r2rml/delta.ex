# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.Delta do
  @spec_budget_ms 20
  @default_iterations 7

  @moduledoc """
  Differential ΔG projection over materialized graphs: what changed between a
  previous materialization and the current one, plus a deterministic root digest of
  the current graph.

  ## Graph representation

  A graph is a list or `MapSet` of `{subject_iri, predicate_iri, object}` tuples:
  subject and predicate are IRI strings, the object is `{:iri, iri}` or a literal
  term as accepted by `AshR2RML.NQuads` (`{:literal, lex}`,
  `{:literal, lex, {:datatype, iri}}`, `{:literal, lex, {:lang, tag}}`). Blank nodes
  are not supported (the digest path refuses them with a typed refusal).

  ## Diff semantics

  `diff/2` is plain triple-set algebra over the tuples above; lists are
  deduplicated into sets first:

      added   = new − old
      removed = old − new
      unchanged_count = |old ∩ new|

  `added`/`removed` are returned as lists sorted by term order for a deterministic
  result (diff(old, new) twice yields byte-identical maps). The digest is the only
  content-derived field; the sets are materialized so callers can apply them without
  re-diffing.

  ## Root digest (superseded: now `"blake3:"` via GraphlawEx)

  `root_digest/2` returns the engine's `"blake3:<hex>"` content id from
  `GraphlawEx.Capability.Canonical`, computed over the canonical (sorted,
  de-duplicated) serialization produced by `AshR2RML.NQuads.serialize/2` with every
  triple in the default graph (N-Quads without a graph label is N-Triples). The
  serialization is invariant under input order and duplicates.

  Determinism scope (honest boundary): graphs here are bnode-free by construction
  (IRIs and typed/string/language literals over real row values); a blank-node term
  is refused by the serializer rather than hashed label-dependently.

  ## Wasmex memory surface (zero-copy disclosure)

  The spec's zero-copy goal for a future wasm-based digest path is **infeasible on
  wasmex 0.15.1** and is not shipped. wasmex 0.15.1's entire host memory surface is
  `Wasmex.Memory.read_binary/4` and `Wasmex.Memory.write_binary/4` (see ash_graphlaw
  `lib/ash_graphlaw/host.ex:531` and `:579`) -- both byte-copy across the NIF
  boundary in both directions (host→wasm on write, wasm→host on read); there is no
  memory-view/zero-copy API. So the honest v1 contract is:

  1. **Pinned slice contract**: the digest is computed over a pinned
     serialization (canonical N-Quads from `AshR2RML.NQuads`, above) and the
     `"blake3:"` prefix pins the algorithm. A consumer can reproduce the digest
     byte-identically from any serialization of the same graph.
  2. **Measured copy cost, disclosed** (see `test/delta_budget_test.exs`, whose
     measured medians are recorded in the budget table below): the digest path costs
     one serialization + one hash over the whole graph -- the same asymptotics the
     wasm byte-copy path would pay, without the two extra wasm-boundary copies.

  The named upgrade path if true zero-copy is ever required: a dedicated NIF that
  holds the wasmtime `Store`/`Memory` directly and exposes an owned binary sub-view,
  or replacing wasmex with a direct `wasmtime` host. Neither is built in this lane;
  both are new-NIF-scale decisions, not options on the existing 0.15.1 surface.

  ## Measured budgets (this machine, macOS/Darwin 25.2.0, Elixir #{System.version()})

  From `test/delta_budget_test.exs` (real `Ash.DataLayer.Ets` rows, real
  `materialize_many/2`, median of #{@default_iterations} iterations; the test asserts
  the spec budget of ≤ #{@spec_budget_ms} ms at the 100-row tier directly and a ≤
  5×-median outlier guard per tier):

  | tier (rows) | diff+digest (ms, median) | materialize+diff combined (ms, median) |
  |-------------|--------------------------|----------------------------------------|
  | 10          | 0.138                    | 0.505                                  |
  | 100         | 1.501                    | 4.540                                  |
  | 1000        | 17.087                   | 45.925                                 |

  CI multiplier: the test's per-tier regression guard is 5× the measured median of
  the same run (documented here per the spec's "generous CI multiplier"), which
  absorbs scheduler noise without weakening the absolute 20 ms spec budget at the
  100-row tier.
  """

  @typedoc "Object term: `{:iri, iri}` or a literal tuple (see `AshR2RML.NQuads`)."
  @type object :: AshR2RML.NQuads.term_t()

  @typedoc "A statement: subject IRI string, predicate IRI string, object term."
  @type triple :: {String.t(), String.t(), object()}

  @typedoc "A graph: a list or `MapSet` of triples."
  @type graph :: [triple()] | MapSet.t(triple()) | struct()

  @typedoc "The Δ between two materialized graphs plus the current graph's root digest."
  @type t :: %{
          required(:added) => [triple()],
          required(:removed) => [triple()],
          required(:unchanged_count) => non_neg_integer(),
          required(:root_digest) => String.t()
        }

  @doc """
  Diffs `old_graph` against `new_graph` (triple-set algebra; see moduledoc) and
  returns the delta map with `root_digest` over `new_graph`.
  """
  @spec diff(graph(), graph(), keyword()) :: t() | {:error, AshR2RML.Refusal.t()}
  def diff(old_graph, new_graph, opts \\ []) when is_list(opts) do
    opts = normalize_bounds(opts)

    with :ok <- check_bound(old_graph, opts),
         :ok <- check_bound(new_graph, opts),
         digest when is_binary(digest) <- root_digest(new_graph, opts) do
      old_set = triple_set(old_graph)
      new_set = triple_set(new_graph)

      %{
        added: new_set |> MapSet.difference(old_set) |> Enum.sort(),
        removed: old_set |> MapSet.difference(new_set) |> Enum.sort(),
        unchanged_count: old_set |> MapSet.intersection(new_set) |> MapSet.size(),
        root_digest: digest
      }
    end
  end

  @doc """
  The default resource bounds applied to `diff/3` and `root_digest/2`, derived from
  `GraphlawEx.Capability.Limits` (datalog derived facts, join steps, output bytes).
  """
  @spec bounds() :: %{
          items: non_neg_integer(),
          bytes: non_neg_integer(),
          join_steps: non_neg_integer()
        }
  def bounds, do: AshR2RML.MaterializationBound.defaults()

  defp check_bound(graph, opts) do
    AshR2RML.MaterializationBound.check(:delta, "triple", triple_count(graph), graph, opts)
  end

  defp triple_count(%MapSet{} = set), do: MapSet.size(set)
  defp triple_count(list) when is_list(list), do: length(list)

  @doc """
  The root digest of `graph`: `"blake3:" <> hex`, the content id minted by
  `GraphlawEx.Capability.Canonical` (RDFC-1.0 canonical form) over the sorted
  `AshR2RML.NQuads` serialization. Needs the supervised `GraphlawEx.Pool`. Pass
  `graphlaw_opts: [...]` to forward options (e.g. `lease:`) to the capability.
  Authority refusals map to `:REFUSED_UNAUTHORIZED` / `:REFUSED_LEASE_REQUIRED`.
  """
  @spec root_digest(graph(), keyword()) :: String.t() | {:error, AshR2RML.Refusal.t()}
  def root_digest(graph, opts \\ []) when is_list(opts) do
    opts = normalize_bounds(opts)

    with :ok <- check_bound(graph, opts),
         {:ok, nquads} <- AshR2RML.NQuads.serialize(quads(graph), nquads_opts(opts)) do
      graphlaw_digest(nquads, Keyword.get(opts, :graphlaw_opts, []))
    end
  end

  # Triples are default-graph quads; N-Quads without a graph label is N-Triples.
  defp quads(graph) do
    for {s, p, o} <- triple_set(graph), do: {{:iri, s}, {:iri, p}, o, nil}
  end

  # Fail closed: the caller's bounds (and `unsafe: true`, the only way to honour `:infinity`)
  # are forwarded to NQuads; absent bounds fall to the default materialization bounds.
  defp nquads_opts(opts), do: Keyword.take(opts, [:max, :max_bytes, :unsafe])

  # Fail-closed `:infinity` resolution: without `unsafe: true`, a caller `max: :infinity` /
  # `max_bytes: :infinity` opts out of the application-env bound but stays bounded by the
  # engine default (`AshR2RML.MaterializationBound.defaults/0`) — it never becomes unbounded,
  # and an explicit opt-out is never silently downgraded to a tighter env bound. Concrete
  # integer bounds and absent bounds pass through untouched. `unsafe: true` honours `:infinity`
  # through both stages (this function and the NQuads stage via `nquads_opts/1`). Idempotent:
  # `diff/3` normalizes, then `root_digest/2` normalizes the already-normalized opts again.
  defp normalize_bounds(opts) do
    if Keyword.get(opts, :unsafe, false) == true do
      opts
    else
      %{items: items, bytes: bytes} = AshR2RML.MaterializationBound.defaults()
      opts |> normalize_bound(:max, items) |> normalize_bound(:max_bytes, bytes)
    end
  end

  defp normalize_bound(opts, key, default) do
    if Keyword.get(opts, key) == :infinity do
      Keyword.put(opts, key, default)
    else
      opts
    end
  end

  # Content id minted by the GraphLaw engine's `canonical` op (RDFC-1.0, BLAKE3):
  # `"blake3:" <> hex`. Blank-node-stable, unlike a plain hash of N-Triples.
  defp graphlaw_digest(ntriples, graphlaw_opts) do
    "canonical"
    |> AshR2RML.Graphlaw.run(%{"data" => %{"text" => ntriples}}, graphlaw_opts)
    |> digest_result()
  end

  @doc false
  @spec digest_result(term()) :: String.t() | {:error, AshR2RML.Refusal.t()}
  def digest_result(result) do
    case result do
      {:ok, %{id: "blake3:" <> _ = id}} ->
        id

      {:ok, %{id: id}} ->
        {:error,
         AshR2RML.Refusal.new(
           :REFUSED_WORKER_CRASHED,
           :delta,
           "graphlaw canonical returned a non-blake3 id",
           %{id: inspect(id)}
         )}

      {:error, %AshR2RML.Error{code: code} = error} ->
        {:error, AshR2RML.Refusal.new(code, :delta, "graphlaw canonical refused: #{error.message}", %{})}

      {:ok, other} ->
        {:error,
         AshR2RML.Refusal.new(
           :REFUSED_WORKER_CRASHED,
           :delta,
           "graphlaw canonical returned a result without an id",
           %{result: inspect(other)}
         )}

      {:error, other} ->
        {:error,
         AshR2RML.Refusal.new(
           :REFUSED_WORKER_CRASHED,
           :delta,
           "graphlaw canonical refused with a non-AshR2RML error",
           %{error: inspect(other)}
         )}

      other ->
        {:error,
         AshR2RML.Refusal.new(
           :REFUSED_WORKER_CRASHED,
           :delta,
           "graphlaw canonical returned an unexpected term",
           %{result: inspect(other)}
         )}
    end
  end

  defp triple_set(%MapSet{} = set), do: set
  defp triple_set(list) when is_list(list), do: MapSet.new(list)

  @doc false
  def spec_budget_ms, do: @spec_budget_ms

  @doc false
  def default_iterations, do: @default_iterations
end
