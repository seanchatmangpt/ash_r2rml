# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.SPARQLGraphlawAdapterTest do
  use ExUnit.Case, async: true

  alias AshR2RML.Graphlaw
  alias AshR2RML.SPARQL.GraphlawResult, as: GR
  alias AshR2RML.SPARQL.{Observation, Result}

  doctest AshR2RML.SPARQL.GraphlawResult

  @name "https://schema.org/name"
  @age "https://schema.org/age"
  @alice "urn:uuid:6f1c2b1e-0000-4000-8000-000000000001"
  @bob "urn:uuid:6f1c2b1e-0000-4000-8000-000000000002"
  @g1 "urn:uuid:6f1c2b1e-0000-4000-8000-0000000000a1"
  @g2 "urn:uuid:6f1c2b1e-0000-4000-8000-0000000000a2"
  @xsd "http://www.w3.org/2001/XMLSchema#"

  @default_nq """
  <#{@alice}> <#{@name}> "Alice" .
  <#{@alice}> <#{@age}> "30"^^<#{@xsd}integer> .
  <#{@bob}> <#{@name}> "Bob"@en .
  """

  defp sparql!(nq, query) do
    {:ok, result} = Graphlaw.run("sparql", %{"data" => %{"text" => nq, "dialect" => "nquads"}, "query" => query})
    result
  end

  describe "form_of/1" do
    test "detects each form after comments and prologue" do
      assert GR.form_of("SELECT * WHERE {?s ?p ?o}") == :select
      assert GR.form_of("ask { ?s ?p ?o }") == :ask

      assert GR.form_of(
               "# hi\nPREFIX s: <https://schema.org/>\nBASE <urn:uuid:1>\nCONSTRUCT {?s ?p ?o} WHERE {?s ?p ?o}"
             ) == :construct

      assert GR.form_of("PREFIX s: <https://schema.org/> DESCRIBE <urn:uuid:1>") == :describe
      assert GR.form_of("garbage") == nil
    end

    test "any whitespace after PREFIX/BASE, case-insensitive (fails before fix for newline)" do
      assert GR.form_of("PREFIX\ns: <https://schema.org/>\nSELECT * WHERE {}") == :select
      assert GR.form_of("prefix\r\n s: <https://schema.org/> ASK {}") == :ask
      assert GR.form_of("BASE\n<urn:uuid:1>\nCONSTRUCT {?s ?p ?o} WHERE {?s ?p ?o}") == :construct
    end
  end

  describe "parse_nquads/1" do
    test "iris, bnodes, datatype, lang, escapes, graph label" do
      nq = """
      # comment
      <urn:uuid:1> <https://schema.org/name> "a\\tb\\n\\"q\\" \\u00e9" <urn:uuid:g> .
      _:b0 <https://schema.org/age> "5"^^<#{@xsd}integer> .
      <urn:uuid:1> <https://schema.org/name> "hi"@en-US .
      <urn:uuid:1> <https://schema.org/knows> _:b0 .
      """

      assert {:ok, [r1, r2, r3, r4]} = GR.parse_nquads(nq)
      assert r1["o"] == {:literal, "a\tb\n\"q\" é", nil, nil}
      assert r1["g"] == {:iri, "urn:uuid:g"}
      assert r2["s"] == {:bnode, "b0"}
      assert r2["o"] == {:literal, "5", @xsd <> "integer", nil}
      assert r3["o"] == {:literal, "hi", nil, "en-US"}
      assert r4["o"] == {:bnode, "b0"}
      refute Map.has_key?(r4, "g")
    end

    test "out-of-range IRI escapes are syntax errors, not raises (fails before fix: ArgumentError)" do
      for esc <- ["\\uD800", "\\U00110000"] do
        line = "<urn:uuid:1#{esc}> <https://schema.org/a> <urn:uuid:2> .\n"
        assert {:error, {:nquads_syntax, 1, _}} = GR.parse_nquads(line)
      end
    end

    test "syntax error reports the line" do
      assert {:error, {:nquads_syntax, 2, _}} =
               GR.parse_nquads("<urn:uuid:1> <https://schema.org/a> <urn:uuid:2> .\nnot a quad\n")
    end
  end

  describe "real engine round-trips" do
    test "SELECT" do
      q = "SELECT ?s ?n WHERE { ?s <#{@name}> ?n } ORDER BY ?n"
      assert {:ok, %Observation{} = obs} = @default_nq |> sparql_default(q) |> GR.to_observation(q)
      assert obs.result_kind == :bindings
      assert obs.query_form == :select
      assert Enum.sort_by(obs.rows, & &1["n"]) == [%{"s" => @alice, "n" => "Alice"}, %{"s" => @bob, "n" => "Bob"}]
      assert obs.result_sha256 == Result.hash_rows(obs.rows)
    end

    test "SELECT native integer and omitted unbound" do
      q = "SELECT ?s ?a WHERE { ?s <#{@name}> ?n . OPTIONAL { ?s <#{@age}> ?a } }"
      assert {:ok, obs} = @default_nq |> sparql_default(q) |> GR.to_observation(q)
      assert %{"s" => @alice, "a" => 30} in obs.rows
      assert %{"s" => @bob} in obs.rows
    end

    test "ASK" do
      yes = "ASK { <#{@alice}> <#{@name}> ?n }"
      no = "ASK { <#{@alice}> <#{@name}> \"Nobody\" }"

      assert {:ok, %Observation{rows: [%{"ask" => true}], result_kind: :boolean}} =
               @default_nq |> sparql_default(yes) |> GR.to_observation(yes)

      assert {:ok, %Observation{rows: [%{"ask" => false}]}} = @default_nq |> sparql_default(no) |> GR.to_observation(no)
    end

    test "CONSTRUCT" do
      q = "CONSTRUCT { ?s <#{@name}> ?n } WHERE { ?s <#{@name}> ?n }"
      assert {:ok, obs} = @default_nq |> sparql_default(q) |> GR.to_observation(q)
      assert obs.result_kind == :rdf
      assert obs.query_form == :construct

      assert Enum.sort_by(obs.rows, & &1["subject"]) == [
               %{"subject" => @alice, "predicate" => @name, "object" => "Alice"},
               %{"subject" => @bob, "predicate" => @name, "object" => "Bob"}
             ]
    end

    test "no-GRAPH query over named-graph-only data sees the empty default graph (engine does not union named graphs)" do
      nq = """
      <#{@alice}> <#{@name}> "Alice" <#{@g1}> .
      <#{@bob}> <#{@name}> "Bob" <#{@g2}> .
      """

      q = "SELECT ?s WHERE { ?s <#{@name}> ?n }"
      %GraphlawEx.Result.Sparql{kind: :solutions} = result = sparql!(nq, q)
      {:ok, obs} = GR.to_observation(result, q)
      # The engine's actual semantics decide which; either is a typed, lawful outcome.
      assert obs.rows == []

      graph_q = "SELECT ?g ?s WHERE { GRAPH ?g { ?s <#{@name}> ?n } }"
      {:ok, gobs} = nq |> sparql!(graph_q) |> GR.to_observation(graph_q)
      assert Enum.sort_by(gobs.rows, & &1["g"]) == [%{"g" => @g1, "s" => @alice}, %{"g" => @g2, "s" => @bob}]
    end
  end

  defp sparql_default(nq, q), do: sparql!(nq, q)
end
