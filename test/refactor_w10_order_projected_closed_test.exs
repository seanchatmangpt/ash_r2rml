defmodule AshR2RML.RefactorW10OrderProjectedClosedTest do
  @moduledoc """
  ORDER BY over a variable that is not projected is answered by the GraphLaw engine through
  `AshR2RML.OBDA.query/3` (the engine sorts before projecting); a no-ORDER-BY query and a
  syntactically broken one behave as before.
  """

  use ExUnit.Case, async: false

  alias AshR2RML.Mapping.{Datatype, LogicalTable, ObjectMap, PredicateObjectMap, Resource, SubjectMap}

  @ex "urn:uuid:"
  @s "https://schema.org/"
  @xsd_string "http://www.w3.org/2001/XMLSchema#string"

  defmodule Dom do
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      resource AshR2RML.RefactorW10OrderProjectedClosedTest.Person
    end
  end

  defmodule Person do
    use Ash.Resource,
      domain: AshR2RML.RefactorW10OrderProjectedClosedTest.Dom,
      data_layer: Ash.DataLayer.Ets

    ets do
      private? false
    end

    actions do
      defaults [:read]

      create :create do
        primary? true
        accept [:code, :name, :rank]
      end
    end

    attributes do
      attribute :code, :string, primary_key?: true, allow_nil?: false, public?: true
      attribute :name, :string, public?: true
      attribute :rank, :string, public?: true
    end

    identities do
      identity :by_code, [:code], pre_check_with: AshR2RML.RefactorW10OrderProjectedClosedTest.Dom
    end
  end

  setup_all do
    for {code, name, rank} <- [{"p1", "carol", "c"}, {"p2", "alice", "b"}, {"p3", "bob", "a"}] do
      Ash.create!(Person, %{code: code, name: name, rank: rank}, domain: Dom)
    end

    :ok
  end

  @dt %Datatype{ash_type: :string, rdf_datatype: @xsd_string}

  defp pom(attribute, predicate) do
    %PredicateObjectMap{
      attribute: attribute,
      predicate_iri: @s <> predicate,
      object_map: %ObjectMap{strategy: :column, value: Atom.to_string(attribute), datatype: @dt}
    }
  end

  defp specs do
    [
      {Person,
       %Resource{
         ash_resource: Person,
         logical_table: %LogicalTable{table_name: "person"},
         subject_map: %SubjectMap{strategy: :template, value: @ex <> "person-{code}"},
         class_iris: [@s <> "Person"],
         identities: [[:code]],
         predicate_object_maps: [pom(:name, "name"), pom(:rank, "rank")]
       }}
    ]
  end

  defp run(sparql),
    do: AshR2RML.OBDA.query(specs(), sparql, domain: Dom, authorize?: false, allow_unauthorized: true)

  @where "WHERE { ?p <#{@s}name> ?name ; <#{@s}rank> ?rank }"

  test "ORDER BY an unprojected variable orders the projected rows" do
    assert {:ok, result} = run("SELECT ?name #{@where} ORDER BY ?rank")
    assert Enum.map(result.bindings, & &1["name"]) == ["bob", "alice", "carol"]
  end

  test "ORDER BY a projected variable orders the rows" do
    assert {:ok, result} = run("SELECT ?name #{@where} ORDER BY ?name")
    assert Enum.map(result.bindings, & &1["name"]) == ["alice", "bob", "carol"]
  end

  test "a query without ORDER BY returns every row" do
    assert {:ok, result} = run("SELECT ?name #{@where}")
    assert Enum.sort(Enum.map(result.bindings, & &1["name"])) == ["alice", "bob", "carol"]
  end

  test "a syntactically broken query is a typed refusal" do
    assert {:error, error} = run("SELECT ?name WHERE { ?p <#{@s}name> ?name ORDER BY ?name")
    assert is_atom(Map.get(error, :code))
  end
end
