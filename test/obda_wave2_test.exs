# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.ObdaWave2Test do
  # async: false -- mutates application env.
  use ExUnit.Case, async: false

  alias AshR2RML.Application, as: App
  alias AshR2RML.OBDA

  describe "OBDA.order_by?/1 (fails before fix: regex matched literals and comments)" do
    test "real ORDER BY detected" do
      assert OBDA.order_by?("SELECT ?x WHERE { ?s ?p ?x } ORDER BY ?x")
      assert OBDA.order_by?("SELECT ?x WHERE { ?s ?p ?x }\norder   by DESC(?x) LIMIT 2")
    end

    test "ORDER BY inside a string literal is ignored" do
      refute OBDA.order_by?(~s|SELECT ?x WHERE { ?s ?p ?x FILTER(?x = "ORDER BY me") }|)
      refute OBDA.order_by?("SELECT ?x WHERE { ?s ?p ?x FILTER(?x = 'ORDER BY me') }")
    end

    test "ORDER BY inside a comment is ignored" do
      refute OBDA.order_by?("SELECT ?x WHERE { ?s ?p ?x } # ORDER BY ?x\nLIMIT 1")
    end

    test "a # inside an IRI does not hide a following ORDER BY" do
      assert OBDA.order_by?("SELECT ?x WHERE { ?s <https://schema.org/a#b> ?x } ORDER BY ?x")
    end
  end

  describe "Application.children/0 (fails before fix: it wrote :graphlaw_ex env)" do
    setup do
      prev_ash = Application.fetch_env(:ash_r2rml, :kill_switch_path)
      prev_gl = Application.fetch_env(:graphlaw_ex, :kill_switch_path)
      Application.delete_env(:graphlaw_ex, :kill_switch_path)

      on_exit(fn ->
        restore(:ash_r2rml, prev_ash)
        restore(:graphlaw_ex, prev_gl)
      end)
    end

    test "children/0 is pure with a configured kill switch path" do
      Application.put_env(:ash_r2rml, :kill_switch_path, "/tmp/ash_r2rml_wave2.ks")

      assert GraphlawEx.KillSwitch.Server in App.children()
      assert :error == Application.fetch_env(:graphlaw_ex, :kill_switch_path)
    end
  end

  defp restore(app, {:ok, value}), do: Application.put_env(app, :kill_switch_path, value)
  defp restore(app, :error), do: Application.delete_env(app, :kill_switch_path)
end
