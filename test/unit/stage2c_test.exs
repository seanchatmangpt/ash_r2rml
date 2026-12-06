# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.Stage2CTest do
  # async: false -- the application test mutates global Application env.
  use ExUnit.Case, async: false

  alias AshR2RML.{Application, Delta, Error}
  alias AshR2RML.Mapping.Changeset
  alias AshR2RML.OBDA.InMemory

  describe "Application.children/0 kill switch opt-in" do
    setup do
      prior_path = Elixir.Application.get_env(:ash_r2rml, :kill_switch_path)
      prior_gl = Elixir.Application.get_env(:graphlaw_ex, :kill_switch_path)

      on_exit(fn ->
        restore(:ash_r2rml, :kill_switch_path, prior_path)
        restore(:graphlaw_ex, :kill_switch_path, prior_gl)
      end)
    end

    test "no kill switch child when :kill_switch_path is unset" do
      Elixir.Application.delete_env(:ash_r2rml, :kill_switch_path)
      refute GraphlawEx.KillSwitch.Server in Application.children()
    end

    test "kill switch server precedes the pool when :kill_switch_path is set" do
      path = Path.join(System.tmp_dir!(), "ks-#{System.unique_integer([:positive])}.json")
      Elixir.Application.put_env(:ash_r2rml, :kill_switch_path, path)

      children = Application.children()
      assert GraphlawEx.KillSwitch.Server in children

      ks = Enum.find_index(children, &(&1 == GraphlawEx.KillSwitch.Server))
      pool = Enum.find_index(children, &match?({GraphlawEx.Pool, _}, &1))
      assert ks < pool
    end

    test "an empty path does not opt in" do
      Elixir.Application.put_env(:ash_r2rml, :kill_switch_path, "")
      refute GraphlawEx.KillSwitch.Server in Application.children()
    end
  end

  describe "InMemory :engine option" do
    test "default and :in_memory_ets are admitted" do
      assert :ok = InMemory.validate_engine([])
      assert :ok = InMemory.validate_engine(engine: :in_memory_ets)
    end

    test "bad value is a typed refusal" do
      assert {:error, %Error{code: :REFUSED_INVALID_OPTION} = err} = InMemory.validate_engine(engine: :bogus)
      assert err.details.option == :engine
    end

    test "materialize_many refuses a bad engine before any read" do
      assert {:error, %Error{code: :REFUSED_INVALID_OPTION}} = InMemory.materialize_many([], engine: "sql")
    end

    test "a valid engine passes through materialization" do
      assert {:ok, graph} = InMemory.materialize_many([], engine: :in_memory_ets)
      assert MapSet.size(graph) == 0
    end
  end

  describe "Delta.root_digest/2 via GraphlawEx canonical" do
    defp graph(objects) do
      for o <- objects do
        {"https://schema.org/name", "https://schema.org/description", {:literal, o}}
      end
    end

    test "a MapSet input yields the same digest and native delta as the list form" do
      set = MapSet.new(graph(["x"]))

      assert Delta.root_digest(set) == Delta.root_digest(graph(["x"]))
      assert %{added: [{"https://schema.org/name", _, {:literal, "y"}}]} = Delta.diff(set, graph(["x", "y"]))
    end

    test "a blank-node object is a typed refusal, and list/MapSet inputs agree" do
      bnode = [{"urn:uuid:a", "https://schema.org/knows", {:bnode, "b0"}}]
      assert {:error, %AshR2RML.Refusal{}} = Delta.root_digest(bnode)
      assert Delta.root_digest(graph(["x", "y"])) == Delta.root_digest(MapSet.new(graph(["y", "x", "x"])))
    end

    test "is a blake3 content id, deterministic, and content-sensitive" do
      a = Delta.root_digest(graph(["x"]))
      assert "blake3:" <> hex = a
      assert hex =~ ~r/^[0-9a-f]+$/
      assert a == Delta.root_digest(graph(["x"]))
      refute a == Delta.root_digest(graph(["y"]))
    end

    test "diff carries the blake3 root of the new graph" do
      new = graph(["x", "y"])
      delta = Delta.diff(graph(["x"]), new)
      assert delta.root_digest == Delta.root_digest(new)
      assert String.starts_with?(delta.root_digest, "blake3:")
      assert delta.unchanged_count == 1
    end
  end

  describe "Mapping.Changeset over plain terms" do
    @t1 {"urn:uuid:00000000-0000-0000-0000-000000000001", "urn:uuid:00000000-0000-0000-0000-0000000000a1", "a"}
    @t2 {"urn:uuid:00000000-0000-0000-0000-000000000002", "urn:uuid:00000000-0000-0000-0000-0000000000a1", "b"}

    test "diff of plain lists yields MapSets" do
      assert {:ok, cs} = Changeset.diff([@t1], [@t1, @t2])
      assert cs.add == MapSet.new([@t2])
      assert is_nil(cs.remove)

      assert {:ok, cs2} = Changeset.diff([@t1, @t2], [@t1])
      assert cs2.remove == MapSet.new([@t2])
    end

    test "identical snapshots are empty" do
      assert {:ok, cs} = Changeset.diff([@t1], [@t1])
      assert Changeset.empty?(cs)
    end

    test "add/remove overlap and update/replace subject overlap are refused" do
      assert {:error, %{code: :REFUSED_CHANGESET_CONFLICT}} = Changeset.new(add: [@t1], remove: [@t1])

      assert {:error, %{code: :REFUSED_CHANGESET_CONFLICT}} =
               Changeset.new(
                 update: [@t1],
                 replace: [
                   {"urn:uuid:00000000-0000-0000-0000-000000000001", "urn:uuid:00000000-0000-0000-0000-0000000000a2",
                    "z"}
                 ]
               )
    end

    test "non-triple input and unknown keys are refused, not raised" do
      assert {:error, %{code: :REFUSED_CHANGESET_CONFLICT}} = Changeset.new(add: [:nope])
      assert {:error, %{code: :REFUSED_CHANGESET_CONFLICT}} = Changeset.new(add: 5)
      assert {:error, %{code: :REFUSED_CHANGESET_CONFLICT}} = Changeset.new(ad: [@t1])
      assert {:error, %{code: :REFUSED_CHANGESET_CONFLICT}} = Changeset.diff(:x, [@t1])
    end

    test "invert, inserts, removals, merged_graph" do
      {:ok, cs} = Changeset.new(add: [@t1], remove: [@t2])
      inv = Changeset.invert(cs)
      assert inv.add == MapSet.new([@t2])
      assert inv.remove == MapSet.new([@t1])
      assert Changeset.inserts(cs) == MapSet.new([@t1])
      assert Changeset.removals(cs) == MapSet.new([@t2])
      assert Changeset.merged_graph(cs) == MapSet.new([@t1, @t2])
    end

    test "module source has no RDF.* calls" do
      src = File.read!(Path.expand("../../lib/ash_r2rml/mapping/changeset.ex", __DIR__))
      refute src =~ ~r/\bRDF\.[A-Z]/
      refute src =~ "GraphAlgebra"
    end
  end

  defp restore(app, key, nil), do: Elixir.Application.delete_env(app, key)
  defp restore(app, key, value), do: Elixir.Application.put_env(app, key, value)
end
