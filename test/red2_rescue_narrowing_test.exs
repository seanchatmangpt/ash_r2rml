# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.Red2RescueNarrowingTest do
  use ExUnit.Case, async: true

  alias AshR2RML.QueryBuilder.Pushdown
  alias AshR2RML.QueryBuilder.Verification

  @root Path.expand("..", __DIR__)

  defp source(rel), do: @root |> Path.join(rel) |> File.read!()

  describe "Verification.verify/3 rescue scope" do
    test "verification.ex carries no rescue clause" do
      refute source("lib/ash_r2rml/query_builder/verification.ex") =~ "rescue"
    end

    test "unlimited pushdown is still :ok" do
      pushdown = %Pushdown{resource: nil, mapping: nil, plan: nil, fetch: nil}
      assert Verification.verify(pushdown, [], 0) == :ok
    end
  end

  describe "SPARQL.Local rescue scope" do
    test "local.ex does not rescue FunctionClauseError (moduledoc contract)" do
      refute source("lib/ash_r2rml/sparql/local.ex") =~ "FunctionClauseError"
    end

    test "local.ex decides engine failures by typed result, not by rescuing exceptions" do
      refute source("lib/ash_r2rml/sparql/local.ex") =~ "rescue"
    end

    test "non-quad input is a typed refusal, not a raise" do
      assert {:error, %AshR2RML.Refusal{code: :REFUSED_UNPROVEN_EQUIVALENCE}} =
               AshR2RML.SPARQL.Local.query(:not_quads, "ASK { ?s ?p ?o }")
    end
  end
end
