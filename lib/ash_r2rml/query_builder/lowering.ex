# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.QueryBuilder.Lowering do
  @moduledoc """
  SPARQL-to-Ash pushdown lowering, retired as an execution path.

  Pushdown depended on the SPARQL.ex algebra. The GraphLaw engine now evaluates every query
  over a full read of the mapped resources, so `lower/3` always answers `:fallback` (read
  everything, let the engine apply FILTER, ORDER BY, LIMIT and OFFSET) and `verify/3` always
  answers `:ok`. The functions remain so callers of `AshR2RML.QueryBuilder.lower/3` and
  `verify/3` keep compiling; `AshR2RML.QueryBuilder.build_ash_query/3` and
  `pushdown_query/4` are unchanged.

  ## Examples

      iex> AshR2RML.QueryBuilder.Lowering.lower("SELECT * WHERE { ?s ?p ?o }", [])
      :fallback
  """

  alias AshR2RML.Mapping.Resource
  alias AshR2RML.QueryBuilder.Pushdown

  @doc "Always `:fallback`: the engine reads and evaluates the full query."
  @spec lower(String.t(), [{module(), Resource.t()}], keyword()) :: {:ok, Pushdown.t()} | :fallback
  def lower(sparql, specs, _opts \\ []) when is_binary(sparql) and is_list(specs), do: :fallback

  @doc "Always `:ok`: there is no narrowed read to verify."
  @spec verify(Pushdown.t(), term(), non_neg_integer()) :: :ok | :fallback
  def verify(%Pushdown{}, _graph, _solution_count), do: :ok
end
