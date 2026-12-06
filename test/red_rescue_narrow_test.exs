# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.RedRescueNarrowTest do
  @moduledoc """
  `SPARQL.Local` must not blanket-rescue programmer errors, and a refusal produced at the
  boundary must name what it rejected: non-RDF input is a typed refusal carrying the offending
  term, and an engine-rejected query keeps its own typed failure instead of being folded into
  `:REFUSED_UNPROVEN_EQUIVALENCE`.
  """
  use ExUnit.Case, async: true

  alias AshR2RML.Refusal
  alias AshR2RML.SPARQL.Local

  @query "SELECT * WHERE { ?s ?p ?o }"

  test "H06 Local: non-RDF data is a typed refusal naming the offending term" do
    assert {:error, %Refusal{} = refusal} = Local.query(:not_rdf_data, @query)
    assert refusal.code == :REFUSED_UNPROVEN_EQUIVALENCE
    assert inspect(refusal.evidence) =~ "not_rdf_data"
  end

  test "H30 Local: an engine-rejected query is not rescued into REFUSED_UNPROVEN_EQUIVALENCE" do
    assert {:error, reason} = Local.query([], "SELECT ?x WHERE { ?s ?p")
    assert %{code: code} = reason
    assert is_atom(code)
    refute code == :REFUSED_UNPROVEN_EQUIVALENCE
  end

  test "H30 Local: valid RDF text with a valid query succeeds (positive control)" do
    nquads = "<urn:uuid:a> <https://schema.org/name> \"Ada\" .\n"
    assert {:ok, observation} = Local.query(nquads, "SELECT ?n WHERE { ?s <https://schema.org/name> ?n }")
    assert observation.rows == [%{"n" => "Ada"}]
  end
end
