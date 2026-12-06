# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.Mapping.ChangesetTest do
  use ExUnit.Case, async: true

  alias AshR2RML.Mapping.Changeset

  @s "urn:uuid:00000000-0000-0000-0000-000000000000"
  @s1 "urn:uuid:00000000-0000-0000-0000-000000000001"
  @s2 "urn:uuid:00000000-0000-0000-0000-000000000002"
  @p "https://schema.org/name"
  @p1 "https://schema.org/alternateName"
  @p2 "https://schema.org/title"
  @o {:iri, "urn:uuid:00000000-0000-0000-0000-0000000000f0"}
  @o1 {:iri, "urn:uuid:00000000-0000-0000-0000-0000000000f1"}
  @o2 {:iri, "urn:uuid:00000000-0000-0000-0000-0000000000f2"}

  defp set(triples), do: MapSet.new(List.wrap(triples))

  test "diff/2 computes real add/remove statements between two graphs" do
    old_graph = set({@s1, @p, @o1})
    new_graph = set([{@s1, @p, @o1}, {@s2, @p, @o2}])

    assert {:ok, %Changeset{} = changeset} = Changeset.diff(old_graph, new_graph)

    assert Enum.count(changeset.add) == 1
    assert {@s2, @p, @o2} in changeset.add
    assert is_nil(changeset.remove)
  end

  test "diff/2 detects a real removal" do
    old_graph = set([{@s1, @p, @o1}, {@s2, @p, @o2}])
    new_graph = set({@s1, @p, @o1})

    assert {:ok, %Changeset{} = changeset} = Changeset.diff(old_graph, new_graph)

    assert is_nil(changeset.add)
    assert Enum.count(changeset.remove) == 1
    assert {@s2, @p, @o2} in changeset.remove
  end

  test "diff/2 accepts lists and normalizes them to sets" do
    assert {:ok, changeset} = Changeset.diff([{@s1, @p, @o1}], [{@s1, @p, @o1}, {@s1, @p, @o1}, {@s2, @p, @o2}])
    assert changeset.add == set({@s2, @p, @o2})
  end

  test "diff/2 of identical graphs is empty" do
    graph = set({@s1, @p, @o1})

    assert {:ok, changeset} = Changeset.diff(graph, graph)
    assert Changeset.empty?(changeset)
  end

  test "diff/2 refuses a non-triple element with a typed refusal" do
    assert {:error, refusal} = Changeset.diff([{@s1, @p}], [])
    assert refusal.code == :REFUSED_CHANGESET_CONFLICT
  end

  test "new/1 refuses overlapping add/remove triples" do
    triple = {@s, @p, @o}

    assert {:error, refusal} = Changeset.new(add: set(triple), remove: set(triple))

    assert refusal.code == :REFUSED_CHANGESET_CONFLICT
  end

  test "new/1 refuses overlapping update/replace subjects" do
    update_triple = {@s, @p1, @o1}
    replace_triple = {@s, @p2, @o2}

    assert {:error, refusal} = Changeset.new(update: set(update_triple), replace: set(replace_triple))

    assert refusal.code == :REFUSED_CHANGESET_CONFLICT
  end

  test "invert/1 swaps add and remove" do
    add_triple = {@s1, @p, @o1}
    remove_triple = {@s2, @p, @o2}

    {:ok, changeset} = Changeset.new(add: set(add_triple), remove: set(remove_triple))
    inverted = Changeset.invert(changeset)

    assert add_triple in inverted.remove
    assert remove_triple in inverted.add
  end

  test "inserts/1 unions add, update, and replace but excludes remove" do
    {:ok, changeset} =
      Changeset.new(
        add: set({@s1, @p, @o1}),
        remove: set({@s2, @p, @o2})
      )

    inserts = Changeset.inserts(changeset)
    assert {@s1, @p, @o1} in inserts
    refute {@s2, @p, @o2} in inserts
    assert Changeset.removals(changeset) == set({@s2, @p, @o2})
  end
end
