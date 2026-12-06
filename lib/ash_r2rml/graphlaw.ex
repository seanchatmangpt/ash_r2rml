# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.Graphlaw do
  @moduledoc """
  Thin, stateless adapter over `GraphlawEx.Pool`.

  WASM-backed calls go through `GraphlawEx.Capability.Dispatch.run/3` (authority
  pre-gate enforced) to a pool member, without
  wrapping inside `AshR2RML.OBDA.Worker` — `GraphlawEx.Pool` and `GraphlawEx.Host`
  already enforce bounded concurrency, shortest-mailbox routing, queue shedding,
  Wasmtime fuel/memory caps, and instance recycling on trap or timeout.

  Every `GraphlawEx.Refusal` (transport, host, pool, or engine-envelope
  `%{"ok" => false, "error" => ...}`) is translated into an `%AshR2RML.Error{}`
  so no `GraphlawEx.*` refusal struct leaks across this boundary.
  """

  alias AshR2RML.Error
  alias GraphlawEx.Capability.Refusal, as: CapRefusal
  alias GraphlawEx.Pool
  alias GraphlawEx.Refusal, as: GraphlawRefusal

  @doc """
  Resolves the GraphLaw WASM artifact path at runtime.

  Precedence:
  1. `Application.get_env(:ash_r2rml, :graphlaw_wasm_path)` (explicit; may be a sibling checkout)
  2. `System.get_env("GRAPHLAW_WASM_PATH")` (explicit)
  3. `GraphlawEx.WasmConfig.wasm_path/0` (pinned, sha256-gated artifact; run `mix graphlaw_ex.fetch`)

  No sibling or cwd-relative path is probed implicitly: an unpinned artifact is used only when
  explicitly configured.
  """
  @spec wasm_path() :: String.t()
  def wasm_path do
    present_string(Application.get_env(:ash_r2rml, :graphlaw_wasm_path)) ||
      present_string(System.get_env("GRAPHLAW_WASM_PATH")) ||
      GraphlawEx.WasmConfig.wasm_path()
  end

  @doc """
  Builds keyword options for supervising `GraphlawEx.Pool`.

  Passes `:wasm_path` explicitly so `GraphlawEx.WasmConfig.expected_sha256/1`
  resolves `:unpinned` for non-vendored sibling artifacts unless
  `:graphlaw_expected_sha256` (or `opts[:expected_sha256]`) is explicitly set.
  """
  @spec pool_opts(keyword()) :: GraphlawEx.Pool.opts()
  def pool_opts(opts \\ []) when is_list(opts) do
    base_extra = Application.get_env(:ash_r2rml, :graphlaw_pool_opts, [])
    path = Keyword.get_lazy(opts, :wasm_path, &wasm_path/0)
    size = Keyword.get(opts, :size, Application.get_env(:ash_r2rml, :graphlaw_pool_size, System.schedulers_online()))

    base =
      [wasm_path: path, size: size]
      |> maybe_put(
        :expected_sha256,
        Keyword.get(opts, :expected_sha256, Application.get_env(:ash_r2rml, :graphlaw_expected_sha256))
      )

    base_extra
    |> Keyword.merge(base)
    |> Keyword.merge(opts)
  end

  @doc "Returns true when at least one live `GraphlawEx.Host` member is registered in the pool."
  @spec available?() :: boolean()
  def available?, do: Pool.members() != []

  @doc "Alias for `available?/0`."
  @spec healthy?() :: boolean()
  def healthy?, do: available?()

  @doc "Returns engine identity metadata from the supervised `GraphlawEx.Pool`."
  @spec info() :: {:ok, map()} | {:error, Error.t()}
  def info do
    case Pool.info() do
      {:ok, info} -> {:ok, info}
      {:error, %GraphlawRefusal{} = refusal} -> {:error, translate_refusal(refusal)}
    end
  end

  @doc """
  Resource limits resolved by `GraphlawEx.WasmConfig.limits/1` (opts over app env over defaults).
  """
  @spec limits(keyword()) :: map()
  def limits(opts \\ []), do: GraphlawEx.WasmConfig.limits(opts)

  @doc """
  Runs capability `op` through `GraphlawEx.Capability.Dispatch.run/3`, so the authority
  pre-gate (op floors, lease policy, signed-lease forwarding) always applies.

  The call is routed to the shortest-mailbox `GraphlawEx.Host` of the supervised pool and
  defaults `:timeout_ms` from `GraphlawEx.WasmConfig.limits/1`. It is wrapped in
  `GraphlawEx.Telemetry.admit/3` and in the `[:ash_r2rml, :graphlaw, :request]` span.
  Every refusal becomes `{:error, %AshR2RML.Error{}}`; authority refusals map to
  `:REFUSED_UNAUTHORIZED` and a missing required lease to `:REFUSED_LEASE_REQUIRED`.
  A signed lease is passed as `lease: %{signed_lease: s}` or `signed_lease: s`.
  """
  @spec run(String.t(), map() | keyword(), keyword()) :: {:ok, term()} | {:error, Error.t()}
  def run(op, args \\ %{}, opts \\ []) when is_binary(op) and is_list(opts) do
    with :ok <- validate_opts(opts) do
      :telemetry.span([:ash_r2rml, :graphlaw, :request], %{op: op}, fn ->
        result = admit(op, args, opts)
        status = if match?({:ok, _}, result), do: :ok, else: :error
        {result, %{op: op, status: status}}
      end)
    end
  end

  defp admit(op, args, opts) do
    case Pool.pick() do
      nil ->
        {:error,
         "no GraphlawEx.Host member is registered in the pool"
         |> then(&GraphlawRefusal.new(:call_exited, &1))
         |> translate_refusal()}

      server ->
        dispatch_opts =
          opts
          |> Keyword.put_new(:server, server)
          |> Keyword.put_new_lazy(:timeout_ms, fn -> limits().timeout_ms end)

        GraphlawEx.Telemetry.admit(op, dispatch_opts, fn ->
          case GraphlawEx.Capability.Dispatch.run(op, args, dispatch_opts) do
            {:ok, _} = ok -> ok
            {:error, reason} -> {:error, translate(reason)}
          end
        end)
    end
  end

  @typed_ops [
    capabilities: "Engine ABI, dialects, ops and registry digests (`GraphlawEx.Capability.Capabilities`).",
    sniff: "Routes text to a dialect and engine without parsing (`GraphlawEx.Capability.Sniff`).",
    parse: "Parses text with the owning engine (`GraphlawEx.Capability.Parse`).",
    convert: "Serializes RDF text into another dialect (`GraphlawEx.Capability.Convert`).",
    canonical: "RDFC-1.0 canonical N-Quads and content id (`GraphlawEx.Capability.Canonical`).",
    sparql: "Evaluates a SPARQL query over a dataset (`GraphlawEx.Capability.Sparql`).",
    shacl: "Validates data against SHACL shapes (`GraphlawEx.Capability.Shacl`).",
    shex: "Validates data against a ShEx schema and shape map (`GraphlawEx.Capability.Shex`).",
    n3: "Bounded Notation3 forward reasoning (`GraphlawEx.Capability.N3`).",
    entail: "Materializes an entailment regime (`GraphlawEx.Capability.Entail`).",
    datalog: "Datalog fixpoint over triple facts (`GraphlawEx.Capability.Datalog`).",
    hooks: "Materializes a knowledge-hook pack (`GraphlawEx.Capability.Hooks`).",
    law: "Ordered law-step chain with receipts; a lease is required by default (`GraphlawEx.Capability.Law`).",
    policy: "Admits a FOND policy as strong-cyclic (`GraphlawEx.Capability.Policy`)."
  ]

  @op_names Enum.map(Keyword.keys(@typed_ops), &Atom.to_string/1)

  @doc "Wire names of every typed capability op exposed by this facade (including `\"sql\"`)."
  @spec ops() :: [String.t()]
  def ops, do: @op_names ++ ["sql"]

  for {op, summary} <- @typed_ops do
    wire = Atom.to_string(op)

    @doc """
    #{summary}

    Routed through `run/3`: pool member, authority pre-gate, telemetry, and refusals as
    `%AshR2RML.Error{}`. Success returns the typed `GraphlawEx.Capability.*` result struct.
    """
    @spec unquote(op)(map() | keyword(), keyword()) :: {:ok, term()} | {:error, Error.t()}
    def unquote(op)(args \\ [], opts \\ []), do: run(unquote(wire), args, opts)

    @doc "Like `#{op}/2` but raises the `AshR2RML.Error` on refusal."
    @spec unquote(:"#{op}!")(map() | keyword(), keyword()) :: term()
    def unquote(:"#{op}!")(args \\ [], opts \\ []), do: bang(unquote(op)(args, opts))
  end

  @doc """
  SQL-in-RDF admission (`GraphlawEx.Capability.Sql`): admits the sql-ast Turtle in `args[:text]`
  through the `law` op's `sql` step. Raw SQL text is refused (`:REFUSED_RAW_SQL_FORBIDDEN`).
  """
  @spec sql(map() | keyword(), keyword()) :: {:ok, term()} | {:error, Error.t()}
  def sql(args \\ [], opts \\ []) do
    via_pool("sql", opts, fn dispatch_opts -> GraphlawEx.Capability.Sql.run(args, dispatch_opts) end)
  end

  @doc "Like `sql/2` but raises on refusal."
  @spec sql!(map() | keyword(), keyword()) :: term()
  def sql!(args \\ [], opts \\ []), do: bang(sql(args, opts))

  @doc "Canonical N-Quads of a graph (`GraphlawEx.Capability.Graph.canonicalize/2`)."
  @spec graph_canonicalize(term(), keyword()) :: {:ok, String.t()} | {:error, Error.t()}
  def graph_canonicalize(graph, opts \\ []),
    do: graph_op("canonicalize", opts, &GraphlawEx.Capability.Graph.canonicalize(graph, &1))

  @doc "Content-addressed digest of a graph (`GraphlawEx.Capability.Graph.digest/2`)."
  @spec graph_digest(term(), keyword()) :: {:ok, term()} | {:error, Error.t()}
  def graph_digest(graph, opts \\ []), do: graph_op("digest", opts, &GraphlawEx.Capability.Graph.digest(graph, &1))

  @doc "Isomorphism check of two graphs (`GraphlawEx.Capability.Graph.equivalent?/3`)."
  @spec graph_equivalent?(term(), term(), keyword()) :: {:ok, boolean()} | {:error, Error.t()}
  def graph_equivalent?(a, b, opts \\ []),
    do: graph_op("equivalent", opts, &GraphlawEx.Capability.Graph.equivalent?(a, b, &1))

  @doc "Canonical union of two graphs (`GraphlawEx.Capability.Graph.union/3`)."
  @spec graph_union(term(), term(), keyword()) :: {:ok, String.t()} | {:error, Error.t()}
  def graph_union(a, b, opts \\ []), do: graph_op("union", opts, &GraphlawEx.Capability.Graph.union(a, b, &1))

  @doc "Graph difference; refuses blank nodes (`GraphlawEx.Capability.Graph.diff/3`)."
  @spec graph_diff(term(), term(), keyword()) :: {:ok, String.t()} | {:error, Error.t()}
  def graph_diff(a, b, opts \\ []), do: graph_op("diff", opts, &GraphlawEx.Capability.Graph.diff(a, b, &1))

  @doc "Graph intersection; refuses blank nodes (`GraphlawEx.Capability.Graph.intersection/3`)."
  @spec graph_intersection(term(), term(), keyword()) :: {:ok, String.t()} | {:error, Error.t()}
  def graph_intersection(a, b, opts \\ []),
    do: graph_op("intersection", opts, &GraphlawEx.Capability.Graph.intersection(a, b, &1))

  defp graph_op(name, opts, fun), do: via_pool("graph." <> name, opts, fun)

  defp bang({:ok, result}), do: result
  defp bang({:error, %Error{} = error}), do: raise(error)

  defp via_pool(op, opts, fun) do
    with :ok <- validate_opts(opts) do
      :telemetry.span([:ash_r2rml, :graphlaw, :request], %{op: op}, fn ->
        result = pooled(op, opts, fun)
        {result, %{op: op, status: if(match?({:ok, _}, result), do: :ok, else: :error)}}
      end)
    end
  end

  defp pooled(op, opts, fun) do
    case Pool.pick() do
      nil ->
        {:error,
         "no GraphlawEx.Host member is registered in the pool"
         |> then(&GraphlawRefusal.new(:call_exited, &1))
         |> translate_refusal()}

      server ->
        dispatch_opts =
          opts
          |> Keyword.put_new(:server, server)
          |> Keyword.put_new_lazy(:timeout_ms, fn -> limits().timeout_ms end)

        GraphlawEx.Telemetry.admit(op, dispatch_opts, fn ->
          case fun.(dispatch_opts) do
            {:ok, _} = ok -> ok
            {:error, reason} -> {:error, translate(reason)}
          end
        end)
    end
  end

  @doc """
  Sends a request map (`"op"` plus capability args) through `run/3`; the `"op"` key is
  removed from the args. See `run/3` for authority, telemetry and refusal behaviour.
  """
  @spec request(map(), keyword()) :: {:ok, term()} | {:error, Error.t()}
  def request(payload, opts \\ []) when is_map(payload) and is_list(opts) do
    case Map.get(payload, "op") || Map.get(payload, :op) do
      op when is_binary(op) ->
        run(op, Map.drop(payload, ["op", :op]), opts)

      other ->
        {:error,
         Error.new(:REFUSED_INVALID_OPTION,
           message: "graphlaw request needs a binary \"op\"",
           details: %{option: :op, value: inspect(other)}
         )}
    end
  end

  @doc """
  Translates any GraphLaw refusal-shaped term (`GraphlawEx.Refusal`,
  `GraphlawEx.Capability.Refusal`, `GraphlawEx.Error`, or anything `GraphlawEx.Error.wrap/1`
  accepts) into an `%AshR2RML.Error{}`. Already-translated errors pass through.
  """
  @spec translate(term()) :: Error.t()
  def translate(%Error{} = error), do: error
  def translate(%GraphlawRefusal{} = refusal), do: translate_refusal(refusal)
  def translate(%CapRefusal{} = refusal), do: translate_refusal(refusal)
  def translate(other), do: other |> GraphlawEx.Error.wrap() |> translate_wrapped(nil)

  @doc """
  Translates a `%GraphlawEx.Refusal{}` or `%GraphlawEx.Capability.Refusal{}` into a Splode
  `%AshR2RML.Error{}` with a valid catalog code and lossless `details`. The error is first
  normalized with `GraphlawEx.Error.wrap/1`; its public code and `GraphlawEx.Error.Class.of/1`
  category are kept in `details.graphlaw_public_code` / `details.graphlaw_category`.
  """
  @spec translate_refusal(GraphlawRefusal.t() | CapRefusal.t()) :: Error.t()
  def translate_refusal(%GraphlawRefusal{} = refusal) do
    wrapped = GraphlawEx.Error.wrap(refusal)

    build(refusal.code, wrapped, refusal.message, %{
      graphlaw_class: refusal.class,
      broken_term: refusal.broken_term,
      graphlaw_details: refusal.details,
      raw: refusal.raw
    })
  end

  def translate_refusal(%CapRefusal{} = refusal) do
    wrapped = GraphlawEx.Error.wrap(refusal)

    build(refusal.code, wrapped, refusal.message, %{
      graphlaw_class: wrapped.class,
      broken_term: refusal.broken_term,
      graphlaw_details: refusal.details,
      raw: refusal.raw
    })
  end

  # Terms that are neither refusal struct (e.g. an existing GraphlawEx.Error).
  defp translate_wrapped(%GraphlawEx.Error{} = wrapped, original_code) do
    build(original_code || wrapped.code, wrapped, wrapped.detail, %{
      graphlaw_class: wrapped.class,
      broken_term: nil,
      graphlaw_details: wrapped.evidence,
      raw: nil
    })
  end

  defp build(original_code, %GraphlawEx.Error{} = wrapped, message, base_details) do
    details =
      Map.merge(base_details, %{
        graphlaw_code: original_code,
        graphlaw_public_code: wrapped.code,
        graphlaw_category: GraphlawEx.Error.Class.of(wrapped)
      })

    code = map_code(original_code, wrapped.code, base_details.graphlaw_details)

    opts =
      [message: message, details: details]
      |> maybe_put(:hint, custom_hint(original_code))

    Error.new(code, opts)
  end

  @lease_authority_codes [:malformed_lease, :lease_not_carried, :trusted_keys_absent, :ceiling_unmet]

  # Authority codes first (including the required-policy refusal), then operational
  # overrides, then the closed GraphlawEx.Error public code set.
  defp map_code(:ceiling_unmet, _public, %{"required_by" => "lease_policy"}), do: :REFUSED_LEASE_REQUIRED
  defp map_code(code, _public, _details) when code in @lease_authority_codes, do: :REFUSED_UNAUTHORIZED
  defp map_code(code, _public, _details) when code in [:call_timeout, :fuel_exhausted], do: :REFUSED_QUERY_TIMEOUT

  defp map_code(code, _public, _details) when code in [:duckdb_failure, :batch_member_failed],
    do: :REFUSED_WORKER_CRASHED

  defp map_code(:REFUSED_TIER_MISMATCH, _public, _details), do: :REFUSED_TIER_MISMATCH

  defp map_code(code, public, _details) do
    case public do
      :REFUSED_AMBIGUOUS_DIALECT -> :REFUSED_AMBIGUOUS_DIALECT
      :REFUSED_RAW_SQL_FORBIDDEN -> :REFUSED_RAW_SQL_FORBIDDEN
      :REFUSED_ARTIFACT_INTEGRITY -> :REFUSED_ARTIFACT_INTEGRITY
      :REFUSED_LEASE_REQUIRED -> :REFUSED_LEASE_REQUIRED
      :REFUSED_UNSUPPORTED_SPARQL_FEATURE -> :REFUSED_UNSUPPORTED_SPARQL_FEATURE
      :REFUSED_MEMORY_LIMIT_EXCEEDED -> :REFUSED_MEMORY_LIMIT_EXCEEDED
      :REFUSED_QUERY_TIMEOUT -> :REFUSED_QUERY_TIMEOUT
      :REFUSED_RESOURCE_BOUND -> :REFUSED_RESOURCE_BOUND
      :REFUSED_WASM_TRAP -> :REFUSED_WORKER_CRASHED
      :REFUSED_INVALID_INPUT -> if known_code?(code), do: :REFUSED_INVALID_OPTION, else: :REFUSED_WORKER_CRASHED
      _other -> :REFUSED_WORKER_CRASHED
    end
  end

  # A code GraphlawEx knows is a caller-input problem; an unknown/future one is not guessable.
  defp known_code?(code) when is_atom(code) do
    code in GraphlawRefusal.codes() or code in [:REFUSED_INVALID_INPUT, :unknown_capability] or
      code in GraphlawEx.Capability.Refusal.client_codes()
  end

  defp known_code?(_), do: false

  defp custom_hint(:lease_revoked),
    do: "an operator revocation epoch covers this lease; obtain a freshly signed lease issued after the revocation"

  defp custom_hint(:call_exited) do
    if available?(),
      do: nil,
      else:
        "ensure :ash_r2rml is started and GRAPHLAW_WASM_PATH or :graphlaw_wasm_path points to a readable graphlaw.wasm"
  end

  defp custom_hint(_), do: nil

  defp validate_opts(opts) do
    case Keyword.fetch(opts, :timeout_ms) do
      :error ->
        :ok

      {:ok, n} when is_integer(n) and n > 0 ->
        :ok

      {:ok, bad} ->
        {:error,
         Error.new(:REFUSED_INVALID_OPTION,
           message: "graphlaw option timeout_ms must be a positive integer",
           details: %{option: :timeout_ms, value: inspect(bad)}
         )}
    end
  end

  defp present_string(value) when is_binary(value) and value != "", do: value
  defp present_string(_), do: nil

  defp maybe_put(kw, _key, nil), do: kw
  defp maybe_put(kw, key, value), do: Keyword.put(kw, key, value)
end
