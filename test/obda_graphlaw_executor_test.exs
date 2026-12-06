# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.OBDAGraphlawExecutorTest do
  @moduledoc """
  Real-engine tests: `AshR2RML.OBDA.query/3` over real `Ash.DataLayer.Ets` rows, executed by the
  GraphLaw engine (no SPARQL.ex / RDF.ex). Covers ORDER BY / LIMIT / OFFSET, ASK, CONSTRUCT,
  `GRAPH <iri>` / `GRAPH ?g` and the default-graph-is-union placement.
  """

  use ExUnit.Case, async: false

  alias AshR2RML.Mapping.{Datatype, GraphMap, LogicalTable, ObjectMap, PredicateObjectMap, Resource, SubjectMap}
  alias AshR2RML.OBDA
  alias AshR2RML.OBDA.InMemory

  @s "https://schema.org/"
  @xsd_string "http://www.w3.org/2001/XMLSchema#string"
  @graph "urn:uuid:graph-one"

  defmodule Dom do
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      resource AshR2RML.OBDAGraphlawExecutorTest.Item
    end
  end

  defmodule Item do
    use Ash.Resource, domain: AshR2RML.OBDAGraphlawExecutorTest.Dom, data_layer: Ash.DataLayer.Ets

    actions do
      defaults [:read]

      create :create do
        primary? true
        accept [:code, :name]
      end
    end

    attributes do
      attribute :code, :string, primary_key?: true, allow_nil?: false, public?: true
      attribute :name, :string, public?: true
    end
  end

  @names ["delta", "alpha", "charlie", "bravo", "echo"]
  @sorted Enum.sort(@names)

  setup_all do
    for {name, i} <- Enum.with_index(@names) do
      Ash.create!(Item, %{code: "i#{i}", name: name}, domain: Dom)
    end

    :ok
  end

  defp mapping(graph_maps \\ []) do
    %Resource{
      ash_resource: Item,
      logical_table: %LogicalTable{table_name: "item"},
      subject_map: %SubjectMap{strategy: :template, value: "urn:uuid:item-{code}"},
      class_iris: [@s <> "Thing"],
      identities: [[:code]],
      graph_maps: graph_maps,
      predicate_object_maps: [
        %PredicateObjectMap{
          attribute: :name,
          predicate_iri: @s <> "name",
          object_map: %ObjectMap{
            strategy: :column,
            value: "name",
            datatype: %Datatype{ash_type: :string, rdf_datatype: @xsd_string}
          }
        }
      ]
    }
  end

  defp named, do: mapping([%GraphMap{strategy: :constant, value: @graph}])

  defp run(mapping, sparql, opts \\ []) do
    OBDA.query([{Item, mapping}], sparql, Keyword.merge([authorize?: false, allow_unauthorized: true], opts))
  end

  defp names(%OBDA.Result{bindings: bindings}), do: Enum.map(bindings, & &1["name"])

  test "SELECT returns every row, canonically ordered without ORDER BY" do
    assert {:ok, result} = run(mapping(), "SELECT ?name WHERE { ?s <#{@s}name> ?name }")
    assert result.kind == :bindings
    assert names(result) == @sorted
    assert result.stats.rows_read == 5
    assert result.stats.triples_emitted == 10
  end

  test "ORDER BY DESC with LIMIT and OFFSET is applied by the engine" do
    sparql = "SELECT ?name WHERE { ?s <#{@s}name> ?name } ORDER BY DESC(?name) LIMIT 2 OFFSET 1"
    assert {:ok, result} = run(mapping(), sparql)
    assert names(result) == ["delta", "charlie"]
  end

  test "ORDER BY ASC LIMIT keeps the query order" do
    sparql = "SELECT ?name WHERE { ?s <#{@s}name> ?name } ORDER BY ?name LIMIT 2"
    assert {:ok, result} = run(mapping(), sparql)
    assert names(result) == ["alpha", "bravo"]
  end

  test "ASK answers true and false" do
    assert {:ok, yes} = run(mapping(), "ASK { ?s <#{@s}name> \"alpha\" }")
    assert yes.kind == :boolean
    assert yes.bindings == [%{"ask" => true}]

    assert {:ok, no} = run(mapping(), "ASK { ?s <#{@s}name> \"zulu\" }")
    assert no.bindings == [%{"ask" => false}]
  end

  test "CONSTRUCT returns canonically sorted triples" do
    sparql = "CONSTRUCT { ?s <#{@s}label> ?name } WHERE { ?s <#{@s}name> ?name }"
    assert {:ok, result} = run(mapping(), sparql)
    assert result.kind == :rdf
    assert length(result.triples) == 5
    assert Enum.all?(result.triples, &(&1["predicate"] == @s <> "label"))
    assert Enum.map(result.triples, & &1["object"]) |> Enum.sort() == @sorted
  end

  test "named-graph mapping: the default graph is still the union" do
    assert {:ok, result} = run(named(), "SELECT ?name WHERE { ?s <#{@s}name> ?name }")
    assert names(result) == @sorted
  end

  test "GRAPH <iri> reads the named copy and an absent graph is empty" do
    inside = "SELECT ?name WHERE { GRAPH <#{@graph}> { ?s <#{@s}name> ?name } }"
    assert {:ok, result} = run(named(), inside)
    assert names(result) == @sorted

    outside = "SELECT ?name WHERE { GRAPH <urn:uuid:other> { ?s <#{@s}name> ?name } }"
    assert {:ok, empty} = run(named(), outside)
    assert empty.bindings == []
  end

  test "GRAPH ?g binds the graph name" do
    sparql = "SELECT DISTINCT ?g WHERE { GRAPH ?g { ?s <#{@s}name> ?name } }"
    assert {:ok, result} = run(named(), sparql)
    assert result.bindings == [%{"g" => @graph}]
  end

  test "GRAPH query over an unnamed mapping has no solutions" do
    sparql = "SELECT ?name WHERE { GRAPH ?g { ?s <#{@s}name> ?name } }"
    assert {:ok, result} = run(mapping(), sparql)
    assert result.bindings == []
  end

  test "materialize_quads emits each triple into the default graph and its named graph" do
    assert {:ok, plain} = InMemory.materialize_quads([{Item, mapping()}], authorize?: false, allow_unauthorized: true)
    assert length(plain) == 10
    assert Enum.all?(plain, fn {_s, _p, _o, g} -> is_nil(g) end)

    assert {:ok, quads} = InMemory.materialize_quads([{Item, named()}], authorize?: false, allow_unauthorized: true)
    assert length(quads) == 20
    assert Enum.count(quads, fn {_s, _p, _o, g} -> g == {:iri, @graph} end) == 10
  end

  test "an input with no query form is a typed refusal before any read" do
    assert {:error, error} = run(mapping(), "INSERT DATA { <urn:uuid:a> <urn:uuid:b> <urn:uuid:c> }")
    assert error.code == :REFUSED_UNSUPPORTED_SPARQL_FEATURE
  end

  test "an engine syntax error is a typed refusal" do
    assert {:error, %AshR2RML.Error{code: code}} = run(mapping(), "SELECT ?x WHERE { ?s ?p")
    assert is_atom(code) and code != :ok
  end

  test "max_rows bounds the result" do
    assert {:error, error} = run(mapping(), "SELECT ?name WHERE { ?s <#{@s}name> ?name }", max_rows: 2)
    assert error.code in [:REFUSED_RESULT_LIMIT_EXCEEDED, :REFUSED_RESOURCE_BOUND]
  end
end
