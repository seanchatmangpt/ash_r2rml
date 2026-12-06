# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.RefactorW11SparqlLensTest do
  @moduledoc """
  Malformed GRAPH queries are engine refusals at execution (never a raise); a balanced GRAPH
  query runs on the GraphLaw engine over real quads.
  """
  use ExUnit.Case, async: true

  alias AshR2RML.SPARQL.Local

  @graph "urn:uuid:5f1c2a64-0000-4000-8000-000000000001"

  defp quads do
    s = {:iri, "urn:uuid:5f1c2a64-0000-4000-8000-0000000000a1"}
    p = {:iri, "https://schema.org/name"}
    o = {:literal, "A"}
    [{s, p, o, nil}, {s, p, o, {:iri, @graph}}]
  end

  defp refused?({:error, %AshR2RML.Refusal{}}), do: true
  defp refused?({:error, %AshR2RML.Error{}}), do: true
  defp refused?(_), do: false

  test "an unclosed outer WHERE group is refused, not executed" do
    sparql = "SELECT * WHERE { GRAPH <#{@graph}> { ?s ?p ?o }"

    assert refused?(Local.query(quads(), sparql))
  end

  test "an unclosed FILTER paren beside a GRAPH pattern does not raise" do
    sparql = "SELECT * WHERE { GRAPH <#{@graph}> { ?s ?p ?o } FILTER ( ?s "

    assert refused?(Local.query(quads(), sparql))
  end

  test "a balanced GRAPH query still executes" do
    sparql = "SELECT * WHERE { GRAPH <#{@graph}> { ?s ?p ?o } }"

    assert {:ok, %{rows: rows}} = Local.query(quads(), sparql)
    assert length(rows) == 1
  end
end
