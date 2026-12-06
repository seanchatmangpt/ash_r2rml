# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.ObdaPushdownModifiersTest do
  @moduledoc """
  SPARQL solution modifiers (FILTER, ORDER BY, LIMIT, OFFSET, OPTIONAL), executed through
  `AshR2RML.OBDA.query/3` against real `Ash.DataLayer.Ets` rows (30 employees, 5 teams) by the
  GraphLaw engine. The `:pushdown` option is accepted and ignored: every query reads every row.

  Expected rows come from an independent `Enum` oracle over the seed data, never from the code
  under test.
  """

  use ExUnit.Case, async: false

  alias AshR2RML.Mapping.{
    Datatype,
    JoinCondition,
    LogicalTable,
    ObjectMap,
    PredicateObjectMap,
    ReferenceObjectMap,
    Resource,
    SubjectMap
  }

  @ex "urn:uuid:"
  @s "https://schema.org/"
  @xsd_string "http://www.w3.org/2001/XMLSchema#string"
  @total_subjects 35

  defmodule Dom do
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      resource AshR2RML.ObdaPushdownModifiersTest.Team
      resource AshR2RML.ObdaPushdownModifiersTest.Emp
    end
  end

  defmodule Team do
    use Ash.Resource, domain: AshR2RML.ObdaPushdownModifiersTest.Dom, data_layer: Ash.DataLayer.Ets

    actions do
      defaults [:read]

      create :create do
        primary? true
        accept [:tcode, :title]
      end
    end

    attributes do
      attribute :tcode, :string, primary_key?: true, allow_nil?: false, public?: true
      attribute :title, :string, public?: true
    end
  end

  defmodule Emp do
    use Ash.Resource, domain: AshR2RML.ObdaPushdownModifiersTest.Dom, data_layer: Ash.DataLayer.Ets

    actions do
      defaults [:read]

      create :create do
        primary? true
        accept [:code, :name, :rank, :team_code]
      end
    end

    attributes do
      attribute :code, :string, primary_key?: true, allow_nil?: false, public?: true
      attribute :name, :string, public?: true
      attribute :rank, :string, public?: true
      attribute :team_code, :string, public?: true
    end
  end

  # -- seed + oracle ---------------------------------------------------------------------

  defp pad(i), do: i |> Integer.to_string() |> String.pad_leading(2, "0")

  # i in 27..29 reference a team that does not exist, i == 26 has no team, ranks tie in threes.
  defp emp_rows do
    for i <- 0..29 do
      team =
        cond do
          i >= 27 -> "tx"
          i == 26 -> nil
          true -> "t#{rem(i, 5)}"
        end

      %{code: "e" <> pad(i), name: "n" <> pad(rem(i * 7, 30)), rank: "r" <> pad(div(i, 3)), team_code: team}
    end
  end

  defp team_rows, do: for(k <- 0..4, do: %{tcode: "t#{k}", title: "Team #{k}"})

  defp joined_rows do
    for e <- emp_rows(), t <- team_rows(), e.team_code == t.tcode, do: %{name: e.name, rank: e.rank, title: t.title}
  end

  defp by_rank_desc_name(rows) do
    Enum.sort(rows, fn a, b -> {b.rank, a.name} <= {a.rank, b.name} end)
  end

  setup_all do
    for row <- team_rows(), do: Ash.create!(Team, row, domain: Dom)
    for row <- emp_rows(), do: Ash.create!(Emp, row, domain: Dom)
    :ok
  end

  # -- mappings --------------------------------------------------------------------------

  @string_dt %Datatype{ash_type: :string, rdf_datatype: @xsd_string}

  defp pom(attribute, predicate, datatype) do
    %PredicateObjectMap{
      attribute: attribute,
      predicate_iri: @s <> predicate,
      object_map: %ObjectMap{strategy: :column, value: Atom.to_string(attribute), datatype: datatype}
    }
  end

  defp team_mapping do
    %Resource{
      ash_resource: Team,
      logical_table: %LogicalTable{table_name: "team"},
      subject_map: %SubjectMap{strategy: :template, value: @ex <> "team-{tcode}"},
      class_iris: [@s <> "Organization"],
      identities: [[:tcode]],
      predicate_object_maps: [pom(:title, "title", @string_dt)]
    }
  end

  defp emp_mapping do
    %Resource{
      ash_resource: Emp,
      logical_table: %LogicalTable{table_name: "emp"},
      subject_map: %SubjectMap{strategy: :template, value: @ex <> "emp-{code}"},
      class_iris: [@s <> "Person"],
      identities: [[:code]],
      predicate_object_maps: [pom(:name, "name", @string_dt), pom(:rank, "rank", @string_dt)],
      reference_object_maps: [
        %ReferenceObjectMap{
          relationship: :team,
          predicate_iri: @s <> "team",
          parent_resource: Team,
          joins: [%JoinCondition{child: "team_code", parent: "tcode"}]
        }
      ]
    }
  end

  defp specs, do: [{Team, team_mapping()}, {Emp, emp_mapping()}]

  defp run(sparql, extra \\ []) do
    AshR2RML.OBDA.query(specs(), sparql, [domain: Dom, authorize?: false, allow_unauthorized: true] ++ extra)
  end

  defp col(result, var), do: Enum.map(result.bindings, & &1[var])

  defp triples(extra_filter, tail) do
    """
    SELECT ?name ?rank ?title WHERE {
      ?e <#{@s}name> ?name ; <#{@s}rank> ?rank ; <#{@s}team> ?t .
      ?t <#{@s}title> ?title .
      #{extra_filter}
    } #{tail}
    """
  end

  defp projected(result),
    do: Enum.map(result.bindings, &%{name: &1["name"], rank: &1["rank"], title: &1["title"]})

  # -- end to end through OBDA.query -----------------------------------------------------

  describe "results through OBDA.query" do
    test "range FILTER + join + ORDER BY + LIMIT returns the oracle rows" do
      sparql = triples(~s|FILTER(?rank >= "r02" && ?rank <= "r07")|, "ORDER BY DESC(?rank) ?name LIMIT 4")
      assert {:ok, result} = run(sparql)

      expected =
        joined_rows()
        |> Enum.filter(&(&1.rank >= "r02" and &1.rank <= "r07"))
        |> by_rank_desc_name()
        |> Enum.take(4)

      assert length(expected) == 4
      assert projected(result) == expected
    end

    test "join starvation (top-ranked rows have no team) still returns the oracle rows" do
      sparql = triples(~s|FILTER(?rank >= "r02")|, "ORDER BY DESC(?rank) ?name LIMIT 4")
      assert {:ok, result} = run(sparql)

      expected = joined_rows() |> Enum.filter(&(&1.rank >= "r02")) |> by_rank_desc_name() |> Enum.take(4)

      assert projected(result) == expected
      assert Enum.map(projected(result), & &1.rank) == ["r08", "r08", "r07", "r07"]
    end

    test "a tie at the LIMIT boundary returns the oracle rank multiset" do
      sparql = "SELECT ?rank WHERE { ?e <#{@s}rank> ?rank ; <#{@s}name> ?name } ORDER BY DESC(?rank) LIMIT 4"
      assert {:ok, result} = run(sparql)

      expected = emp_rows() |> Enum.map(& &1.rank) |> Enum.sort(:desc) |> Enum.take(4)
      assert col(result, "rank") == expected
      assert expected == ["r09", "r09", "r09", "r08"]
    end

    test "OFFSET + LIMIT over ORDER BY returns the oracle window" do
      sparql = "SELECT ?name WHERE { ?e <#{@s}name> ?name ; <#{@s}rank> ?rank } ORDER BY ?name LIMIT 3 OFFSET 2"
      assert {:ok, result} = run(sparql)

      expected = emp_rows() |> Enum.map(& &1.name) |> Enum.sort() |> Enum.slice(2, 3)
      assert col(result, "name") == expected
    end

    test "LIMIT without ORDER BY returns that many distinct employee names and reads everything" do
      assert {:ok, result} = run("SELECT ?name WHERE { ?e <#{@s}name> ?name } LIMIT 5")

      names = col(result, "name")
      assert length(names) == 5
      assert names == Enum.uniq(names)
      assert MapSet.subset?(MapSet.new(names), MapSet.new(Enum.map(emp_rows(), & &1.name)))
      assert result.stats.rows_read == @total_subjects
    end

    test "OPTIONAL keeps every employee and reads every row" do
      sparql = """
      SELECT ?name ?title WHERE {
        ?e <#{@s}name> ?name .
        OPTIONAL { ?e <#{@s}team> ?t . ?t <#{@s}title> ?title }
      }
      """

      assert {:ok, result} = run(sparql)
      assert length(result.bindings) == 30
      assert result.stats.rows_read == @total_subjects

      with_title = Enum.count(result.bindings, &Map.has_key?(&1, "title"))
      assert with_title == length(joined_rows())
    end

    test "the ignored :pushdown option yields the same rows as the default path" do
      sparql = triples(~s|FILTER(?rank >= "r02" && ?rank <= "r07")|, "ORDER BY DESC(?rank) ?name LIMIT 4")
      assert {:ok, default} = run(sparql)
      assert {:ok, off} = run(sparql, pushdown: false)

      assert projected(default) == projected(off)
      assert default.stats.rows_read == @total_subjects
      assert off.stats.rows_read == @total_subjects
    end
  end
end
