# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.Wave3FixesTest do
  @moduledoc """
  Regression tests for the wave-3 fixes, all against the real GraphLaw pool and real
  `Ash.DataLayer.Ets` rows: Graphlaw.translate catch-all, ORDER BY detection ignoring
  literals/comments, nil materialization bounds, and the CONSTRUCT raw row bound.
  """

  use ExUnit.Case, async: false

  alias AshR2RML.Mapping.{Datatype, LogicalTable, ObjectMap, PredicateObjectMap, Resource, SubjectMap}
  alias AshR2RML.OBDA.InMemory

  @s "https://schema.org/"
  @xsd_string "http://www.w3.org/2001/XMLSchema#string"

  defmodule Dom do
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      resource AshR2RML.Wave3FixesTest.Item
    end
  end

  defmodule Item do
    use Ash.Resource, domain: AshR2RML.Wave3FixesTest.Dom, data_layer: Ash.DataLayer.Ets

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

  # Inserted deliberately out of sorted order.
  @names ["delta", "alpha", "charlie", "bravo", "echo"]

  setup_all do
    for {name, i} <- Enum.with_index(@names) do
      Ash.create!(Item, %{code: "w#{i}", name: name}, domain: Dom)
    end

    :ok
  end

  defp mapping do
    %Resource{
      ash_resource: Item,
      logical_table: %LogicalTable{table_name: "item"},
      subject_map: %SubjectMap{strategy: :template, value: "urn:uuid:w3-{code}"},
      class_iris: [@s <> "Thing"],
      identities: [[:code]],
      graph_maps: [],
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

  defp opts(extra \\ []), do: Keyword.merge([authorize?: false, allow_unauthorized: true], extra)

  describe "Graphlaw.translate catch-all" do
    test "a GraphlawEx.Error whose code is outside the closed public set maps to :REFUSED_WORKER_CRASHED" do
      bogus = %GraphlawEx.Error{code: :REFUSED_NOT_A_REAL_CODE, detail: "future code", evidence: %{}}

      assert %AshR2RML.Error{} = error = AshR2RML.Graphlaw.translate(bogus)
      assert error.code == :REFUSED_WORKER_CRASHED
    end
  end

  describe "ORDER BY detection ignores literals and comments" do
    test "ORDER BY text inside a string literal still yields canonical row order" do
      sparql = "SELECT ?name WHERE { ?s <#{@s}name> ?name FILTER(?name != \"ORDER BY\") }"

      assert {{:ok, observation}, _stats} = InMemory.query_with_stats([{Item, mapping()}], sparql, opts())
      assert Enum.map(observation.rows, & &1["name"]) == Enum.sort(@names)
    end

    test "ORDER BY text inside a comment still yields canonical row order" do
      sparql = "SELECT ?name WHERE { ?s <#{@s}name> ?name } # ORDER BY DESC(?name)"

      assert {{:ok, observation}, _stats} = InMemory.query_with_stats([{Item, mapping()}], sparql, opts())
      assert Enum.map(observation.rows, & &1["name"]) == Enum.sort(@names)
    end

    test "a real ORDER BY DESC is still honoured" do
      sparql = "SELECT ?name WHERE { ?s <#{@s}name> ?name } ORDER BY DESC(?name)"

      assert {{:ok, observation}, _stats} = InMemory.query_with_stats([{Item, mapping()}], sparql, opts())
      assert Enum.map(observation.rows, & &1["name"]) == @names |> Enum.sort() |> Enum.reverse()
    end
  end

  describe "nil bounds apply defaults" do
    test "materialize with nil max_rows and max_triples succeeds" do
      assert {:ok, graph} = InMemory.materialize(Item, mapping(), opts(max_rows: nil, max_triples: nil))
      assert Enum.count(graph) == 10
    end

    test "materialize_many with nil bounds succeeds" do
      assert {:ok, graph} = InMemory.materialize_many([{Item, mapping()}], opts(max_rows: nil, max_triples: nil))
      assert Enum.count(graph) == 10
    end

    test "query with nil bounds succeeds" do
      sparql = "SELECT ?name WHERE { ?s <#{@s}name> ?name }"

      assert {:ok, observation} = InMemory.query(Item, mapping(), sparql, opts(max_rows: nil, max_triples: nil))
      assert length(observation.rows) == 5
    end
  end

  describe "CONSTRUCT raw row bound" do
    defp quads(n) do
      for i <- 1..n do
        {{:iri, "urn:uuid:s#{i}"}, {:iri, @s <> "name"}, {:literal, "v#{i}"}, nil}
      end
    end

    @construct "CONSTRUCT { ?s ?p ?o } WHERE { ?s ?p ?o }"

    test "exactly max_rows triples is accepted" do
      assert {:ok, observation} = AshR2RML.SPARQL.Local.query(quads(3), @construct, max_rows: 3)
      assert length(observation.rows) == 3
    end

    test "max_rows + 1 triples is refused with :REFUSED_RESOURCE_BOUND" do
      assert {:error, refusal} = AshR2RML.SPARQL.Local.query(quads(4), @construct, max_rows: 3)
      assert refusal.code == :REFUSED_RESOURCE_BOUND
    end
  end
end
