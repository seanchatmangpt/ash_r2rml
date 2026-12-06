# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.OBDA do
  @moduledoc """
  Public OBDA entry point: one SPARQL query over mapped Ash resources, returned as an
  `AshR2RML.OBDA.Result` envelope.

  Materialization into quads is delegated to `AshR2RML.OBDA.InMemory` (real `Ash.read/2` under
  the caller's actor/tenant) and query execution to `AshR2RML.SPARQL.Local` (the GraphLaw
  engine over N-Quads); this module adds canonical ordering, bounds, a digest, stats and
  telemetry, and runs the work inside `AshR2RML.OBDA.Worker.call/2`.

  ## Sources

  `resources_or_domain` is one of

    * an Ash domain module (its AshR2RML-extended resources are mapped via
      `AshR2RML.Resource.Info`),
    * a list of resource modules carrying the AshR2RML extension,
    * a list of `{ash_resource, %AshR2RML.Mapping.Resource{}}` specs (may be mixed with
      resource modules).

  ## Options

  `:actor`, `:tenant`, `:authorize?`, `:allow_sensitive?` (alias `:allow_sensitive`),
  `:max_rows`, `:max_triples`, `:timeout_ms`, `:max_heap_words`; `:action` (read action name),
  `:context`, `:domain`, `:allow_unauthorized`, `:require_authorizer`, `:require_tenant` are
  forwarded to the read. Exceeding `:max_triples` yields `:REFUSED_TRIPLE_LIMIT_EXCEEDED`
  (raised by `AshR2RML.OBDA.InMemory`); `:max_rows` bounds the materialized rows per resource
  and the result rows. `:timeout_ms` is also the engine's evaluation budget; `:graphlaw_opts`
  (e.g. a signed lease) is forwarded to `AshR2RML.Graphlaw.run/3`. The four bounds must be
  positive integers, else `:REFUSED_INVALID_OPTION`.

  Resources on a `private?: true` ETS table are refused with `:REFUSED_PRIVATE_DATA_LAYER`:
  the read runs in a worker process that cannot see a private table.

  `:pushdown` is accepted and ignored: every query reads the full mapped resources and the
  GraphLaw engine applies FILTER, ORDER BY, LIMIT and OFFSET (see `AshR2RML.QueryBuilder.Lowering`).
  The only read narrowing left is the constant-subject key lookup (`constant_subject/1`).

  Named graphs: each triple is materialized into the default graph and into its `rr:graphMap`
  graphs, so a query without `GRAPH` sees the union and `GRAPH` patterns read the named copies.

  ## Stats

    * `rows_read` -- distinct subjects materialized into the graph.
    * `triples_emitted` -- triples in the materialized graph.
    * `duration_us` -- wall time of the whole query.
    * `resources_pruned_by_policy` -- resources whose read the actor is not authorized for
      (`Ash.can?/3`); always 0 when `authorize?: false`.

  ## Telemetry

  `[:ash_r2rml, :obda, :query, :start | :stop | :exception]`. `:stop` metadata carries
  `result: :ok | :error` (and `code` for a refusal) and fires only for queries that complete,
  including refusals; a raised, thrown or exited failure emits `:exception` and no `:stop`.
  `:exception` carries `kind`, `reason`, `stacktrace`. Durations are in native time units per telemetry convention.
  """

  alias AshR2RML.Error
  alias AshR2RML.Mapping.Bundle
  alias AshR2RML.OBDA.{InMemory, Result, Worker}
  alias AshR2RML.Refusal
  alias AshR2RML.SPARQL.Local

  @forwarded [:actor, :tenant, :authorize?, :context, :domain, :action] ++
               [:allow_unauthorized, :require_authorizer, :require_tenant, :max_rows, :max_triples]

  @engine_opts [:max_rows, :timeout_ms, :graphlaw_opts]

  # An explicit `nil` bound means "use the default"; it is dropped before forwarding so a bound
  # can never be disabled (`Keyword.put_new`/`Keyword.get` defaults do not replace a present nil).
  @bound_forwarded [:max_rows, :max_triples]

  @event [:ash_r2rml, :obda, :query]

  @doc """
  Runs one SPARQL query over mapped Ash resources and returns `{:ok, %AshR2RML.OBDA.Result{}}`
  or `{:error, %AshR2RML.Error{}}` (every `%AshR2RML.Refusal{}` is converted with
  `AshR2RML.Error.from_refusal/1`).

  `resources_or_domain` and `opts` are described in the module documentation. A `nil` value for
  `:max_rows` or `:max_triples` selects the default bound (never "unbounded"); `:timeout_ms` and
  `:max_heap_words` must be positive integers or absent. On success the result carries
  canonically ordered `bindings` (SELECT/ASK) or `triples`/`quads` (CONSTRUCT/DESCRIBE), the
  result `kind`, `stats` and a content `digest`. Bound violations return typed refusals such as
  `:REFUSED_RESULT_LIMIT_EXCEEDED` and `:REFUSED_TRIPLE_LIMIT_EXCEEDED`.
  """
  @spec query(module() | [module() | InMemory.spec()], String.t(), keyword()) ::
          {:ok, Result.t()} | {:error, Error.t()}
  def query(resources_or_domain, sparql, opts \\ []) when is_binary(sparql) and is_list(opts) do
    started = System.monotonic_time()
    meta = %{sparql_bytes: byte_size(sparql)}

    :telemetry.execute(@event ++ [:start], %{system_time: System.system_time(), monotonic_time: started}, meta)

    try do
      result =
        with :ok <- check_sparql_text(sparql),
             :ok <- validate_bounds(opts),
             :ok <- check_private_data_layers(resources_or_domain) do
          wopts = worker_opts(opts)
          limits = request_limits(opts, wopts)

          case Worker.call(fn -> execute(resources_or_domain, sparql, opts, started, limits) end, wopts) do
            # Worker wraps the function's own {:ok, _} | {:error, _} return; flatten it.
            {:ok, inner} ->
              normalize_result(inner)

            {:error, _} = worker_error ->
              normalize_result(worker_error)

            # Raises/throws/exits inside the worker keep their real reason, so a Forbidden is
            # classified REFUSED_UNAUTHORIZED instead of a generic worker crash.
            {:raised, kind, reason, stack} ->
              :telemetry.execute(
                @event ++ [:exception],
                %{duration: System.monotonic_time() - started},
                Map.merge(meta, %{kind: kind, reason: reason, stacktrace: stack})
              )

              {:raised_failure, wrap_failure(kind, reason, stack)}
          end
        else
          {:error, _} = refused -> normalize_result(refused)
        end

      # A raised failure already emitted `:exception`; `:stop` fires only for completed queries.
      case result do
        {:raised_failure, error} ->
          {:error, error}

        _ ->
          :telemetry.execute(@event ++ [:stop], %{duration: System.monotonic_time() - started}, stop_meta(meta, result))
          result
      end
    catch
      kind, reason ->
        :telemetry.execute(
          @event ++ [:exception],
          %{duration: System.monotonic_time() - started},
          Map.merge(meta, %{kind: kind, reason: reason, stacktrace: __STACKTRACE__})
        )

        # A shutdown aimed at the calling process is never swallowed into an error tuple.
        if kind == :exit and shutdown_reason?(reason), do: :erlang.raise(kind, reason, __STACKTRACE__)

        {:error, wrap_failure(kind, reason, __STACKTRACE__)}
    end
  end

  @default_max_sparql_bytes 1_048_576

  @doc """
  Checks SPARQL text size against `Application.get_env(:ash_r2rml, :max_sparql_bytes)`
  (default #{@default_max_sparql_bytes}) before any regex scan. At the cap is accepted.

      iex> AshR2RML.OBDA.check_sparql_size("ASK {}", 100)
      :ok
      iex> AshR2RML.OBDA.check_sparql_size("ASK {}", 3)
      {:error, {:refused_resource_bound, :sparql_text, 6, 3}}
  """
  @spec check_sparql_size(String.t(), pos_integer() | nil) ::
          :ok | {:error, {:refused_resource_bound, :sparql_text, non_neg_integer(), pos_integer()}}
  def check_sparql_size(sparql, limit \\ nil) when is_binary(sparql) do
    limit = limit || max_sparql_bytes()
    size = byte_size(sparql)
    if size > limit, do: {:error, {:refused_resource_bound, :sparql_text, size, limit}}, else: :ok
  end

  defp max_sparql_bytes do
    case Application.get_env(:ash_r2rml, :max_sparql_bytes, @default_max_sparql_bytes) do
      n when is_integer(n) and n > 0 -> n
      _ -> @default_max_sparql_bytes
    end
  end

  defp check_sparql_text(sparql) do
    case check_sparql_size(sparql) do
      :ok ->
        :ok

      {:error, {:refused_resource_bound, :sparql_text, size, limit}} ->
        {:error,
         Error.new(:REFUSED_RESOURCE_BOUND,
           message: "SPARQL text of #{size} bytes exceeds the #{limit} byte limit",
           details: %{bound: :sparql_text, size: size, limit: limit}
         )}
    end
  end

  defp shutdown_reason?(:shutdown), do: true
  defp shutdown_reason?({:shutdown, _}), do: true
  defp shutdown_reason?(_), do: false

  @doc false
  # Total error boundary: every non-ok outcome leaves `query/3` as `%Error{}`.
  @spec normalize_result(term()) :: {:ok, Result.t()} | {:error, Error.t()}
  def normalize_result({:ok, _} = ok), do: ok
  def normalize_result({:error, %Error{} = e}), do: {:error, e}
  def normalize_result({:error, %Refusal{} = r}), do: {:error, Error.from_refusal(r)}
  def normalize_result({:error, [%Refusal{} = r | _]}), do: {:error, Error.from_refusal(r)}
  def normalize_result({:error, other}), do: {:error, wrap_failure(:error, other)}
  def normalize_result(other), do: {:error, wrap_failure(:error, {:unexpected_result, other})}

  @doc false
  @spec wrap_failure(atom(), term(), Exception.stacktrace()) :: Error.t()
  def wrap_failure(kind, reason, stack \\ [])
  def wrap_failure(_kind, %Error{} = e, _stack), do: e
  def wrap_failure(_kind, %Refusal{} = r, _stack), do: Error.from_refusal(r)

  def wrap_failure(kind, reason, stack) do
    {code, resource} = classify(reason)

    Error.new(code,
      resource: resource,
      message: nil,
      details: %{
        kind: kind,
        class: class_of(reason),
        reason: inspect(reason, limit: 20, printable_limit: 500),
        stacktrace: Exception.format_stacktrace(stack)
      }
    )
  end

  @doc false
  # Classifies a real Ash/Splode error, recursing into nested `.errors`, so Forbidden and
  # TenantRequired survive wrapping in `Ash.Error.Forbidden`/`Ash.Error.Invalid` classes.
  @spec classify(term()) :: {atom(), module() | nil}
  def classify(%{__struct__: _} = reason) do
    resource = resource_of(reason)

    cond do
      forbidden?(reason) -> {:REFUSED_UNAUTHORIZED, resource}
      tenant_required?(reason) -> {:REFUSED_MISSING_TENANT, resource}
      true -> {:REFUSED_READ_FAILED, resource}
    end
  end

  def classify(_reason), do: {:REFUSED_READ_FAILED, nil}

  defp forbidden?(%{__struct__: mod} = reason) do
    Map.get(reason, :class) == :forbidden or
      mod |> Module.split() |> Enum.member?("Forbidden") or nested?(reason, &forbidden?/1)
  rescue
    # Module.split/1 raises on a non-Elixir module name; that is simply "not a Forbidden".
    ArgumentError -> false
  end

  defp forbidden?(_), do: false

  defp tenant_required?(%{__struct__: mod} = reason),
    do: mod == Ash.Error.Invalid.TenantRequired or nested?(reason, &tenant_required?/1)

  defp tenant_required?(_), do: false

  defp nested?(reason, predicate) do
    case Map.get(reason, :errors) do
      errors when is_list(errors) -> Enum.any?(errors, predicate)
      _ -> false
    end
  end

  defp resource_of(reason) do
    case Map.get(reason, :resource) do
      mod when is_atom(mod) and not is_nil(mod) -> mod
      _ -> nil
    end
  end

  defp class_of(%{__struct__: mod}), do: inspect(mod)
  defp class_of(_), do: nil

  defp stop_meta(meta, {:ok, _}), do: Map.put(meta, :result, :ok)
  defp stop_meta(meta, {:error, %Error{code: code}}), do: meta |> Map.put(:result, :error) |> Map.put(:code, code)

  @bound_keys [:max_rows, :max_triples, :timeout_ms, :max_heap_words]

  # A nil worker bound means "absent" (default), exactly as validate_bounds/1 admits it.
  defp worker_opts(opts) do
    Enum.reject(opts, fn {key, value} -> key in [:timeout_ms, :max_heap_words] and is_nil(value) end)
  end

  # Bounds must be positive integers (or absent/nil); anything else is refused up front rather than
  # reaching the worker or the engine with a nonsensical limit.
  defp validate_bounds(opts) do
    case Enum.find(@bound_keys, fn key ->
           value = Keyword.get(opts, key)
           not (is_nil(value) or (is_integer(value) and value > 0))
         end) do
      nil ->
        :ok

      key ->
        {:error,
         Refusal.new(
           :REFUSED_INVALID_OPTION,
           "option #{key}",
           "#{key} must be a positive integer",
           %{option: key, value: inspect(Keyword.get(opts, key))}
         )}
    end
  end

  # The read runs in a spawned worker; a `private?: true` ETS table belongs to the process that
  # created it, so the worker would silently read an empty table.
  defp check_private_data_layers(source) do
    with {:ok, specs} <- resolve_specs(source),
         [{resource, verdict} | _] <- non_confirmed_public(specs) do
      {:error,
       Error.new(:REFUSED_PRIVATE_DATA_LAYER,
         resource: resource,
         details: %{detail: private_detail(resource, verdict)}
       )}
    else
      _ -> :ok
    end
  end

  defp non_confirmed_public(specs) do
    for {resource, _} <- specs,
        verdict = private_ets(resource),
        verdict != false,
        do: {resource, verdict}
  end

  defp private_detail(resource, :private),
    do: "#{inspect(resource)} is backed by a private ETS table"

  defp private_detail(resource, :unknown),
    do: "#{inspect(resource)} data layer could not be introspected; refusing (fail closed)"

  # Fail closed: only a positively introspected non-private (or non-ETS) layer yields `false`.
  defp private_ets(resource) do
    cond do
      Ash.DataLayer.data_layer(resource) != Ash.DataLayer.Ets -> false
      not Code.ensure_loaded?(Ash.DataLayer.Ets.Info) -> :unknown
      not function_exported?(Ash.DataLayer.Ets.Info, :private?, 1) -> :unknown
      Ash.DataLayer.Ets.Info.private?(resource) == true -> :private
      Ash.DataLayer.Ets.Info.private?(resource) == false -> false
      true -> :unknown
    end
  rescue
    _e in [UndefinedFunctionError, ArgumentError, FunctionClauseError, KeyError] -> :unknown
  end

  # The bounds the request runs under, echoed on the Result.
  defp request_limits(opts, wopts) do
    Worker.limits(wopts)
    |> Map.put(:max_rows, Keyword.get(opts, :max_rows))
    |> Map.put(:max_triples, Keyword.get(opts, :max_triples))
  end

  defp execute(source, sparql, opts, started, limits) do
    with {:ok, admitted} <- AshR2RML.SPARQL.Query.admit(sparql),
         {:ok, specs} <- resolve_specs(source),
         {:ok, readable, pruned} <- preflight(specs, opts),
         {:ok, counts, ttl, observation} <- run_pipeline(readable, specs, admitted, opts) do
      {:ok, %{envelope(observation, counts, pruned, ttl, sparql, started) | limits: limits}}
    end
  end

  # Materializes quads (default graph copy of every triple plus its named graphs), renders the
  # R2RML Turtle for the digest, and runs the query through the GraphLaw engine. Stats come from
  # the default-graph quads: one per distinct triple.
  defp run_pipeline(readable, specs, admitted, opts) do
    with {:ok, quads} <- InMemory.materialize_quads(readable, materialize_opts(opts, admitted.source)),
         {:ok, ttl} <- AshR2RML.R2RML.render(%Bundle{resources: Enum.map(specs, &elem(&1, 1))}),
         {:ok, observation} <- Local.query(quads, admitted, local_opts(opts)) do
      {:ok, counts(quads), ttl, observation}
    end
  end

  defp counts(quads) do
    triples = for {s, _p, _o, nil} <- quads, do: s
    %{rows_read: triples |> Enum.uniq() |> length(), triples_emitted: length(triples)}
  end

  # Per-resource policy/tenant preflight. Skipped entirely for `authorize?: false` so the
  # existing guard refusals of the read path keep their semantics. Pruned resources are
  # dropped from the read (zero rows) but still counted.
  defp preflight(specs, opts) do
    if Keyword.get(opts, :authorize?, true) == false do
      {:ok, specs, 0}
    else
      pre_opts = Keyword.take(opts, [:actor, :tenant, :context, :domain, :action])
      guard_opts = Keyword.take(opts, [:allow_unauthorized, :require_authorizer, :require_tenant])

      Enum.reduce_while(specs, {:ok, [], 0}, fn {resource, _mapping} = spec, {:ok, keep, pruned} ->
        case AshR2RML.OBDA.Preflight.check(resource, pre_opts) do
          :ok ->
            {:cont, {:ok, [spec | keep], pruned}}

          :pruned ->
            # Pruning must not skip the guards the read path would have applied.
            case InMemory.check_read_guards(resource, guard_opts, tenant: opts[:tenant], authorize?: true) do
              :ok -> {:cont, {:ok, keep, pruned + 1}}
              {:error, _} = error -> {:halt, error}
            end

          {:error, _} = error ->
            {:halt, error}
        end
      end)
      |> case do
        {:ok, keep, pruned} -> {:ok, Enum.reverse(keep), pruned}
        error -> error
      end
    end
  end

  # A constant subject IRI is pushed down only when the query is a single group whose
  # statements all belong to that one subject (a lone pattern, optionally `;`-chained) and
  # exactly one spec is queried. Anything else reads unnarrowed.
  @doc false
  @spec constant_subject(String.t()) :: String.t() | nil
  def constant_subject(sparql) do
    with :ok <- check_sparql_size(sparql),
         [[_, body]] <- Regex.scan(~r/\bWHERE\s*\{([^{}]*)\}/is, sparql, capture: :all),
         1 <- sparql |> String.graphemes() |> Enum.count(&(&1 == "{")),
         [_, iri] <- Regex.run(~r/^\s*<([^>\s]+)>\s/, body),
         stripped = body |> String.replace(~r/<[^>\s]*>/, "<I>") |> String.replace(~r/"[^"]*"/, "\"S\""),
         false <- Regex.match?(~r/\b(UNION|OPTIONAL|MINUS|GRAPH|SERVICE|FILTER|BIND|VALUES)\b/i, stripped),
         true <- Regex.match?(~r/^\s*<I>[^.{}]*?\.?\s*$/s, stripped) do
      iri
    else
      _ -> nil
    end
  end

  defp envelope(observation, counts, pruned, ttl, sparql, started) do
    rows = canonical_rows(observation, sparql)

    {bindings, triples} =
      case observation.result_kind do
        :rdf -> {[], rows}
        _ -> {rows, []}
      end

    quads = Enum.map(triples, &Map.put_new(&1, "graph", nil))

    stats = %{
      rows_read: counts.rows_read,
      triples_emitted: counts.triples_emitted,
      duration_us: System.convert_time_unit(System.monotonic_time() - started, :native, :microsecond),
      resources_pruned_by_policy: pruned
    }

    %Result{
      bindings: bindings,
      triples: triples,
      quads: quads,
      kind: observation.result_kind,
      stats: stats,
      digest: Result.digest(ttl, sparql, rows)
    }
  end

  # The engine applies ORDER BY / LIMIT / OFFSET; without ORDER BY the row order is unspecified, so
  # SELECT rows are sorted canonically (scan-order independent).
  defp canonical_rows(%{result_kind: :bindings, rows: rows}, sparql) do
    if order_by?(sparql), do: rows, else: Result.canonical_sort(rows)
  end

  defp canonical_rows(%{rows: rows}, _sparql), do: Result.canonical_sort(rows)

  @doc false
  # True when the query has a real ORDER BY clause: comments and string literals are blanked
  # first (IRIs are kept intact so `#` inside `<...>` is not read as a comment).
  @spec order_by?(String.t()) :: boolean()
  def order_by?(sparql) when is_binary(sparql) do
    check_sparql_size(sparql) == :ok and order_by_scan?(sparql)
  end

  defp order_by_scan?(sparql) do
    stripped =
      Regex.replace(
        ~r/<[^>\s]*>|"""(?:.|\n)*?"""|'''(?:.|\n)*?'''|"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|#[^\n]*/u,
        sparql,
        fn
          "<" <> _ = iri -> iri
          _ -> " "
        end
      )

    Regex.match?(~r/\bORDER\s+BY\b/i, stripped)
  end

  defp materialize_opts(opts, sparql) do
    base =
      opts
      |> Keyword.take(@forwarded)
      |> Enum.reject(fn {key, value} -> key in @bound_forwarded and is_nil(value) end)
      |> Keyword.put(:allow_sensitive, allow_sensitive?(opts))

    case constant_subject(sparql) do
      iri when is_binary(iri) -> base |> Keyword.put(:subject_iri, iri) |> Keyword.put(:pushdown_ok, true)
      nil -> base
    end
  end

  # Both spellings are accepted; only literal `true` opts in (first non-nil entry wins).
  defp allow_sensitive?(opts) do
    case Enum.find(opts, fn {key, value} -> key in [:allow_sensitive?, :allow_sensitive] and not is_nil(value) end) do
      {_, true} -> true
      _ -> false
    end
  end

  defp local_opts(opts), do: opts |> Keyword.take(@engine_opts) |> Enum.reject(fn {_k, v} -> is_nil(v) end)

  @doc false
  @spec resolve_specs(term()) :: {:ok, [InMemory.spec()]} | {:error, Refusal.t()}
  def resolve_specs(domain) when is_atom(domain) and not is_nil(domain) do
    resolve_specs(AshR2RML.Resource.Info.domain_resources(domain))
  rescue
    # A non-domain atom fails introspection with one of these; anything else is a real bug and crashes
    # into the `query/3` boundary instead of being relabelled.
    _e in [UndefinedFunctionError, ArgumentError, FunctionClauseError, KeyError, MatchError] ->
      {:error, refusal(domain, "not an Ash domain or mapped resource", %{})}
  end

  def resolve_specs([]), do: {:error, refusal(nil, "no mapped resources given", %{})}

  def resolve_specs(list) when is_list(list) do
    Enum.reduce_while(list, {:ok, []}, fn item, {:ok, acc} ->
      case to_spec(item) do
        {:ok, spec} -> {:cont, {:ok, [spec | acc]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, specs} -> {:ok, Enum.reverse(specs)}
      error -> error
    end
  end

  def resolve_specs(other), do: {:error, refusal(other, "unsupported OBDA source", %{})}

  defp to_spec({resource, %AshR2RML.Mapping.Resource{} = mapping}) when is_atom(resource),
    do: {:ok, {resource, mapping}}

  defp to_spec(resource) when is_atom(resource) do
    case AshR2RML.Resource.Info.mapping_result(resource) do
      {:ok, mapping} -> {:ok, {resource, mapping}}
      {:error, %Refusal{}} = error -> error
    end
  end

  defp to_spec(other), do: {:error, refusal(other, "unsupported OBDA source entry", %{})}

  defp refusal(subject, detail, evidence),
    do: Refusal.new(:REFUSED_UNSUPPORTED_SPARQL_FEATURE, subject, detail, evidence)
end
