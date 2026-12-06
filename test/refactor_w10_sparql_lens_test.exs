# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.RefactorW10SparqlLensTest do
  use ExUnit.Case, async: true

  alias AshR2RML.SPARQL.Local

  @quads [
    {{:iri, "https://schema.org/s1"}, {:iri, "https://schema.org/name"}, {:literal, "one"}, {:iri, "urn:uuid:g"}}
  ]

  test "unbalanced GRAPH group is a typed refusal, not a crash" do
    sparql = "SELECT * WHERE { GRAPH <https://schema.org/g> { ?s ?p ?o "
    assert {:error, error} = Local.query(@quads, sparql)
    assert error.code == :REFUSED_UNSUPPORTED_SPARQL_FEATURE
  end

  test "balanced GRAPH query executes" do
    sparql = "SELECT * WHERE { GRAPH <urn:uuid:g> { ?s ?p ?o } }"
    assert {:ok, observation} = Local.query(@quads, sparql)
    assert length(observation.rows) == 1
  end
end
