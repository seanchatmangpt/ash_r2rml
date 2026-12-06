# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.RefactorW16PathPrefixedTest do
  @moduledoc """
  Property paths written with a prefixed name are no longer refused up front: the GraphLaw engine
  evaluates them over the materialized quads. Real `Ash.DataLayer.Ets` rows, real engine.
  """
  use ExUnit.Case, async: false

  alias AshR2RML.Mapping.{LogicalTable, ObjectMap, PredicateObjectMap, Resource, SubjectMap}
  alias AshR2RML.OBDA

  @prefix "PREFIX ex: <https://schema.org/> "

  defmodule Dom do
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      resource AshR2RML.RefactorW16PathPrefixedTest.Person
    end
  end

  defmodule Person do
    use Ash.Resource, domain: AshR2RML.RefactorW16PathPrefixedTest.Dom, data_layer: Ash.DataLayer.Ets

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

  setup_all do
    for {code, name} <- [{"p1", "alpha"}, {"p2", "bravo"}] do
      Ash.create!(Person, %{code: code, name: name}, domain: Dom)
    end

    :ok
  end

  defp mapping do
    %Resource{
      ash_resource: Person,
      logical_table: %LogicalTable{table_name: "person"},
      subject_map: %SubjectMap{strategy: :template, value: "urn:uuid:person-{code}"},
      class_iris: ["https://schema.org/Person"],
      identities: [[:code]],
      predicate_object_maps: [
        %PredicateObjectMap{
          attribute: :name,
          predicate_iri: "https://schema.org/name",
          object_map: %ObjectMap{strategy: :column, value: "name"}
        }
      ]
    }
  end

  defp run(body, select \\ "?s ?o") do
    OBDA.query([{Person, mapping()}], @prefix <> "SELECT #{select} WHERE { " <> body <> " }",
      authorize?: false,
      allow_unauthorized: true
    )
  end

  defp column(result, var), do: result.bindings |> Enum.map(& &1[var]) |> Enum.sort()

  test "prefixed one-or-more path over a literal-valued predicate matches the direct statements" do
    assert {:ok, result} = run("?s ex:name+ ?o")
    assert column(result, "o") == ["alpha", "bravo"]
  end

  test "prefixed alternative path returns the statements of the matching branch" do
    assert {:ok, result} = run("?s ex:name|ex:missing ?o")
    assert column(result, "o") == ["alpha", "bravo"]
  end

  test "prefixed inverse path swaps subject and object" do
    assert {:ok, result} = run("?o ^ex:name ?s")
    assert column(result, "o") == ["alpha", "bravo"]
    assert Enum.all?(result.bindings, &String.starts_with?(&1["s"], "urn:uuid:person-"))
  end

  test "prefixed sequence paths over a literal object have no solutions" do
    assert {:ok, bare} = run("?s ex:name/ex:name ?o")
    assert bare.bindings == []

    assert {:ok, grouped} = run("?s (ex:name/ex:name) ?o")
    assert grouped.bindings == []
  end

  test "prefixed zero-or-more and zero-or-one paths are accepted by the engine" do
    assert {:ok, star} = run("?s ex:name* ?o")
    assert star.kind == :bindings

    assert {:ok, opt} = run("?s ex:name? ?o")
    assert opt.kind == :bindings
  end

  test "positive controls: plain basic graph patterns still answer" do
    assert {:ok, bgp} = run("?s ex:name ?o . ?s a ex:Person")
    assert column(bgp, "o") == ["alpha", "bravo"]

    assert {:ok, typed} = run("?s a ex:Person", "?s")
    assert length(typed.bindings) == 2
  end
end
