# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.QueryBuilder.Verification do
  @moduledoc """
  Post-read soundness check of a limited pushdown, retired with SPARQL pushdown.

  `AshR2RML.QueryBuilder.Lowering.lower/3` never produces a narrowed read any more, so there is
  nothing to verify: `verify/3` answers `:ok`. It remains so `AshR2RML.QueryBuilder.verify/3`
  keeps compiling.

  ## Examples

      iex> pushdown = %AshR2RML.QueryBuilder.Pushdown{resource: nil, mapping: nil, plan: nil}
      iex> AshR2RML.QueryBuilder.Verification.verify(pushdown, [], 0)
      :ok
  """

  alias AshR2RML.QueryBuilder.Pushdown

  @doc "Always `:ok`."
  @spec verify(Pushdown.t(), term(), non_neg_integer()) :: :ok | :fallback
  def verify(%Pushdown{}, _graph, _solution_count), do: :ok
end
