# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.RefactorW16BooleanFalseTest do
  use ExUnit.Case, async: true

  alias AshR2RML.SPARQL.Local

  @s "https://schema.org/"
  @xsd "http://www.w3.org/2001/XMLSchema#"

  defp rows_for(object) do
    quads = [{{:iri, @s <> "a"}, {:iri, @s <> "p"}, object, nil}]

    assert {:ok, observation} = Local.query(quads, "SELECT ?o WHERE { ?s ?p ?o }")
    Enum.map(observation.rows, & &1["o"])
  end

  test "xsd:boolean false stays the boolean false, not the string \"false\"" do
    assert rows_for({:literal, "false", {:datatype, @xsd <> "boolean"}}) == [false]
  end

  test "xsd:boolean true and a zero integer keep their native values" do
    assert rows_for({:literal, "true", {:datatype, @xsd <> "boolean"}}) == [true]
    assert rows_for({:literal, "0", {:datatype, @xsd <> "integer"}}) == [0]
  end
end
