# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.SPARQL.Local do
  @moduledoc """
  SPARQL execution over in-process quads through the GraphLaw engine.

  `query/3` takes a list of quads (see `AshR2RML.NQuads`) or ready N-Quads text, serializes
  the quads canonically and runs the `"sparql"` capability through `AshR2RML.Graphlaw.run/3`.
  The pool already bounds concurrency, wall time (`:timeout_ms`) and memory, so no extra
  worker isolation is added here. The engine's default graph is not the union of its named
  graphs, so callers (see `AshR2RML.OBDA.InMemory.engine_quads/1`) place every triple in the
  default graph and additionally in its named graph.

  Engine failures keep their typed `AshR2RML.Error` (`:REFUSED_QUERY_TIMEOUT`,
  `:REFUSED_MEMORY_LIMIT_EXCEEDED`, authority refusals, ...). An engine rejection of the
  query text itself (the data and dialect are generated here) becomes a
  `:REFUSED_UNSUPPORTED_SPARQL_FEATURE` refusal carrying the engine message.
  """

  alias AshR2RML.Refusal
  alias AshR2RML.SPARQL.{GraphlawResult, Observation, Query, Result}

  @default_max_nquads_bytes 16 * 1024 * 1024

  @doc """
  Options: `:max_rows` bounds the result (default 100_000), else `:REFUSED_RESOURCE_BOUND`;
  `:timeout_ms` bounds engine evaluation; `:graphlaw_opts` is forwarded to
  `AshR2RML.Graphlaw.run/3` (e.g. a signed lease).
  """
  @spec query([AshR2RML.NQuads.quad()] | String.t(), String.t() | Query.t(), keyword()) ::
          {:ok, Observation.t()} | {:error, Refusal.t() | AshR2RML.Error.t()}
  def query(data, query, opts \\ []) do
    max_rows = Keyword.get(opts, :max_rows, Result.default_max_rows())
    max_bytes = Keyword.get(opts, :max_nquads_bytes, @default_max_nquads_bytes)

    with :ok <- check_max_rows(max_rows),
         {:ok, admitted} <- Query.admit(query),
         {:ok, nquads} <- nquads_text(data, max_bytes),
         {:ok, sparql} <- run_engine(nquads, admitted, opts),
         :ok <- bound_raw(sparql, max_rows),
         {:ok, observation} <- observe(sparql, admitted),
         {:ok, _kind, _rows} <-
           Result.bound({:ok, observation.result_kind, observation.rows}, :graphlaw_sparql_execution, max_rows) do
      {:ok, observation}
    end
  end

  # Validated before the engine runs: an invalid bound must not cost an evaluation.
  defp check_max_rows(max_rows) do
    case Result.bound({:ok, :bindings, []}, :graphlaw_sparql_execution, max_rows) do
      {:ok, _, _} -> :ok
      {:error, _} = error -> error
    end
  end

  # Bounds the raw engine output (row count / N-Quads line count) before any decoding.
  defp bound_raw(%GraphlawEx.Result.Sparql{kind: :solutions, rows: rows}, max_rows) when is_list(rows),
    do: raw_check(length(rows), max_rows)

  defp bound_raw(%GraphlawEx.Result.Sparql{kind: :graph, nquads: nq}, max_rows) when is_binary(nq),
    do: raw_check(nquads_line_count(nq), max_rows)

  defp bound_raw(%GraphlawEx.Result.Sparql{kind: {:unknown, tag}} = sparql, _max_rows) do
    {:error,
     Refusal.new(
       :REFUSED_UNPROVEN_EQUIVALENCE,
       :graphlaw_sparql_execution,
       "GraphLaw returned a SPARQL result variant this version does not model",
       %{variant: inspect(tag), result: inspect(sparql, limit: 10)}
     )}
  end

  defp bound_raw(_sparql, _max_rows), do: :ok

  defp nquads_line_count(""), do: 0

  defp nquads_line_count(nq) do
    newlines = length(:binary.matches(nq, "\n"))
    if String.ends_with?(nq, "\n"), do: newlines, else: newlines + 1
  end

  defp raw_check(count, max_rows) when count <= max_rows, do: :ok

  defp raw_check(count, max_rows) do
    {:error,
     Refusal.new(
       :REFUSED_RESOURCE_BOUND,
       :graphlaw_sparql_execution,
       "SPARQL engine output exceeds the max_rows bound before decoding",
       %{max_rows: max_rows, raw_rows: count, stage: :engine_raw}
     )}
  end

  defp nquads_text(text, max_bytes) when is_binary(text), do: bound_bytes(text, max_bytes)

  defp nquads_text(quads, max_bytes) when is_list(quads) do
    with {:ok, text} <- AshR2RML.NQuads.serialize(quads), do: bound_bytes(text, max_bytes)
  end

  defp nquads_text(other, _max_bytes) do
    {:error,
     Refusal.new(
       :REFUSED_UNPROVEN_EQUIVALENCE,
       :graphlaw_sparql_execution,
       "expected a quad list or N-Quads text",
       %{got: inspect(other, limit: 5)}
     )}
  end

  defp bound_bytes(text, max_bytes) when is_integer(max_bytes) and max_bytes > 0 do
    if byte_size(text) > max_bytes do
      {:error,
       Refusal.new(
         :REFUSED_RESOURCE_BOUND,
         :graphlaw_sparql_execution,
         "N-Quads input exceeds the max_nquads_bytes bound",
         %{max_nquads_bytes: max_bytes, bytes: byte_size(text)}
       )}
    else
      {:ok, text}
    end
  end

  defp bound_bytes(_text, max_bytes) do
    {:error,
     Refusal.new(
       :REFUSED_RESOURCE_BOUND,
       :graphlaw_sparql_execution,
       "max_nquads_bytes must be a positive integer",
       %{max_nquads_bytes: inspect(max_bytes)}
     )}
  end

  defp run_engine(nquads, %Query{source: source}, opts) do
    run_opts =
      opts
      |> Keyword.get(:graphlaw_opts, [])
      |> put_timeout(Keyword.get(opts, :timeout_ms))

    args = %{"data" => %{"text" => nquads, "dialect" => "nquads"}, "query" => source}

    case AshR2RML.Graphlaw.run(GraphlawEx.Capability.Sparql.op(), args, run_opts) do
      {:ok, %GraphlawEx.Result.Sparql{} = sparql} -> {:ok, sparql}
      {:ok, other} -> {:error, unexpected(other)}
      {:error, %AshR2RML.Error{} = error} -> {:error, query_error(error)}
      {:error, other} -> {:error, unexpected(other)}
      other -> {:error, unexpected(other)}
    end
  end

  defp put_timeout(run_opts, nil), do: run_opts
  defp put_timeout(run_opts, ms), do: Keyword.put(run_opts, :timeout_ms, ms)

  defp observe(sparql, %Query{source: source}) do
    case GraphlawResult.to_observation(sparql, source) do
      {:ok, %Observation{}} = ok -> ok
      {:error, reason} -> {:error, unexpected(reason)}
    end
  end

  defp unexpected(other) do
    Refusal.new(
      :REFUSED_UNPROVEN_EQUIVALENCE,
      :graphlaw_sparql_execution,
      "unsupported GraphLaw SPARQL result shape",
      %{result: inspect(other, limit: 10)}
    )
  end

  # Engine-origin `:REFUSED_INVALID_OPTION` is a rejected query text (data/dialect are ours).
  defp query_error(%AshR2RML.Error{code: :REFUSED_INVALID_OPTION, details: %{graphlaw_code: _} = details} = error) do
    Refusal.new(
      :REFUSED_UNSUPPORTED_SPARQL_FEATURE,
      :graphlaw_sparql_execution,
      "GraphLaw engine refused the query: #{error.message}",
      %{graphlaw_code: inspect(details.graphlaw_code), engine_scope: :graphlaw}
    )
  end

  defp query_error(%AshR2RML.Error{} = error), do: error
end
