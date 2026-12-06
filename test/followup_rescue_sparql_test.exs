# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.FollowupRescueSparqlTest do
  use ExUnit.Case, async: true

  alias AshR2RML.Refusal

  # SPARQL.Result.normalize/1 is gone with the SPARQL.ex dependency; the equivalent
  # unsupported-input refusal now lives in Local.query/3.
  test "Local.query refuses data that is neither quads nor N-Quads text" do
    assert {:error, %Refusal{code: :REFUSED_UNPROVEN_EQUIVALENCE}} =
             AshR2RML.SPARQL.Local.query(:not_rdf_data, "SELECT ?s WHERE { ?s ?p ?o }")
  end

  test "a lexically admitted query with a syntax error is refused by the engine at execution" do
    assert {:ok, admitted} = AshR2RML.SPARQL.Query.admit("SELECT ?s WHERE { ?s ?p")
    assert admitted.form == :select
    assert {:error, _refusal_or_error} = AshR2RML.SPARQL.Local.query([], admitted)
  end

  test "admit refuses invalid query text with a typed refusal" do
    assert {:error, %Refusal{code: :REFUSED_UNSUPPORTED_SPARQL_FEATURE}} =
             AshR2RML.SPARQL.Query.admit("SELEC nonsense {")
  end

  test "admit refuses non-query input" do
    assert {:error, %Refusal{code: :REFUSED_UNPROVEN_EQUIVALENCE}} = AshR2RML.SPARQL.Query.admit(42)
  end

  test "admit accepts a valid query and keeps its identity" do
    q = "SELECT ?s WHERE { ?s <http://schema.org/name> ?o }"
    assert {:ok, admitted} = AshR2RML.SPARQL.Query.admit(q)
    assert admitted.form == :select
    assert admitted.source == q
  end
end
