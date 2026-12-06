# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.RefactorW7SparqlLensTest do
  use ExUnit.Case, async: true

  alias AshR2RML.SPARQL.Local

  @g "http://schema.org/Thing"
  @s "urn:uuid:00000000-0000-0000-0000-000000000001"
  @p "https://schema.org/name"

  defp quads do
    [
      {{:iri, @s}, {:iri, @p}, {:literal, "named"}, {:iri, @g}},
      {{:iri, @s}, {:iri, @p}, {:literal, "named"}, nil}
    ]
  end

  test "GRAPH with a default-prefix name is evaluated against that named graph" do
    sparql = """
    PREFIX : <http://schema.org/>
    SELECT ?o WHERE { GRAPH :Thing { ?s <#{@p}> ?o } }
    """

    assert {:ok, obs} = Local.query(quads(), sparql)
    assert obs.rows == [%{"o" => "named"}]
  end

  test "GRAPH with an undeclared default-prefix name is refused by the engine" do
    sparql = "SELECT * WHERE { GRAPH :Thing { ?s ?p ?o } }"

    assert {:error, %AshR2RML.Refusal{code: :REFUSED_UNSUPPORTED_SPARQL_FEATURE}} = Local.query(quads(), sparql)
  end
end
