# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.RefactorW12OrderAnchorTest do
  @moduledoc """
  The GraphLaw engine owns ORDER BY semantics (the lexical projected-variable pre-check is
  gone). Decoy `SELECT` text inside a comment or a string literal must neither confuse
  admission nor the engine; ORDER BY over a variable that is not projected is applied.
  """
  use ExUnit.Case, async: true

  alias AshR2RML.SPARQL.Local

  @name "https://schema.org/name"
  @url "https://schema.org/url"
  @decoy "SELECT ?a ?b WHERE {"

  @body "{ ?s <#{@name}> ?a . ?s <#{@url}> ?b }"

  defp quad(s, p, o), do: {{:iri, s}, {:iri, p}, {:literal, o}, nil}

  defp quads do
    [
      quad("urn:uuid:s1", @name, "n1"),
      quad("urn:uuid:s1", @url, "u2"),
      quad("urn:uuid:s2", @name, "n2"),
      quad("urn:uuid:s2", @url, "u1"),
      quad("urn:uuid:s3", @name, @decoy),
      quad("urn:uuid:s3", @url, "u0")
    ]
  end

  defp column(observation, var), do: Enum.map(observation.rows, & &1[var])

  test "a decoy SELECT inside a leading comment does not hijack the real query" do
    sparql = "# SELECT ?z WHERE { }\nSELECT ?a WHERE #{@body} ORDER BY ?b"
    assert {:ok, observation} = Local.query(quads(), sparql)
    assert observation.query_form == :select
    assert column(observation, "a") == [@decoy, "n2", "n1"]
  end

  test "a decoy SELECT inside a string literal is matched as data, not parsed as a clause" do
    sparql = "SELECT ?a WHERE { ?s <#{@name}> \"#{@decoy}\" . ?s <#{@url}> ?b } ORDER BY ?b"
    assert {:ok, observation} = Local.query(quads(), sparql)
    # ?a is projected but never bound: exactly the one matching subject, cell omitted
    assert observation.rows == [%{}]
  end

  test "comment decoy before the real SELECT orders by a projected variable" do
    sparql = "# SELECT ?z WHERE { }\nSELECT ?a ?b WHERE #{@body} ORDER BY ?b"
    assert {:ok, observation} = Local.query(quads(), sparql)
    assert column(observation, "b") == ["u0", "u1", "u2"]
    assert column(observation, "a") == [@decoy, "n2", "n1"]
  end
end
