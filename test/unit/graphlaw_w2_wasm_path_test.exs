# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.GraphlawW2WasmPathTest do
  # Mutates app env, OS env and cwd: must not run concurrently.
  use ExUnit.Case, async: false

  alias AshR2RML.Graphlaw

  setup do
    prior_app = Application.fetch_env(:ash_r2rml, :graphlaw_wasm_path)
    prior_env = System.get_env("GRAPHLAW_WASM_PATH")
    prior_cwd = File.cwd!()

    Application.delete_env(:ash_r2rml, :graphlaw_wasm_path)
    System.delete_env("GRAPHLAW_WASM_PATH")

    root = Path.join(System.tmp_dir!(), "graphlaw_w2_#{System.unique_integer([:positive])}")
    proj = Path.join(root, "proj")
    sibling = Path.join(root, "graphlaw/priv/graphlaw.wasm")
    File.mkdir_p!(proj)
    File.mkdir_p!(Path.dirname(sibling))
    File.write!(sibling, "unpinned")

    on_exit(fn ->
      File.cd!(prior_cwd)

      case prior_app do
        {:ok, v} -> Application.put_env(:ash_r2rml, :graphlaw_wasm_path, v)
        :error -> Application.delete_env(:ash_r2rml, :graphlaw_wasm_path)
      end

      if prior_env,
        do: System.put_env("GRAPHLAW_WASM_PATH", prior_env),
        else: System.delete_env("GRAPHLAW_WASM_PATH")

      File.rm_rf!(root)
    end)

    {:ok, proj: proj, sibling: sibling}
  end

  test "an unpinned cwd sibling is NOT picked implicitly (pinned artifact wins)", %{proj: proj, sibling: sibling} do
    File.cd!(proj)
    refute Graphlaw.wasm_path() == sibling
    assert Graphlaw.wasm_path() == GraphlawEx.WasmConfig.wasm_path()
  end

  test "app config selects an explicit sibling path", %{proj: proj, sibling: sibling} do
    File.cd!(proj)
    Application.put_env(:ash_r2rml, :graphlaw_wasm_path, sibling)
    assert Graphlaw.wasm_path() == sibling
  end

  test "GRAPHLAW_WASM_PATH selects an explicit path; app config outranks env", %{sibling: sibling} do
    System.put_env("GRAPHLAW_WASM_PATH", sibling)
    assert Graphlaw.wasm_path() == sibling

    other = sibling <> ".other"
    File.write!(other, "x")
    Application.put_env(:ash_r2rml, :graphlaw_wasm_path, other)
    assert Graphlaw.wasm_path() == other
  end

  test "empty explicit values fall through to the pinned artifact" do
    Application.put_env(:ash_r2rml, :graphlaw_wasm_path, "")
    System.put_env("GRAPHLAW_WASM_PATH", "")
    assert Graphlaw.wasm_path() == GraphlawEx.WasmConfig.wasm_path()
  end
end
