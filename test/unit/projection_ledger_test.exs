# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.ProjectionLedgerTest do
  use ExUnit.Case, async: true

  alias Mix.Tasks.AshR2rml.VerifyPins

  @root Path.expand("../..", __DIR__)

  defp pins, do: @root |> Path.join("priv/graphlaw.pins") |> File.read!() |> VerifyPins.parse()

  test "priv/graphlaw.pins parses and carries the four keys" do
    pins = pins()

    for key <- ~w(graphlaw_version abi_version wasm_blake3 registry_blake3) do
      assert is_binary(pins[key]) and pins[key] != "", "missing #{key}"
    end

    assert pins["wasm_blake3"] =~ ~r/\A[0-9a-f]{64}\z/
    assert pins["registry_blake3"] =~ ~r/\Ablake3:[0-9a-f]{64}\z/
  end

  test "check/2 passes on matching and refuses a perturbed digest" do
    pins = pins()
    assert VerifyPins.check(pins, pins) == :ok

    perturbed = Map.update!(pins, "wasm_blake3", &(&1 <> "x"))

    assert {:error, [{"wasm_blake3", pinned, live}]} = VerifyPins.check(pins, perturbed)
    assert pinned == pins["wasm_blake3"]
    assert live == perturbed["wasm_blake3"]
  end

  test "check/2 refuses an absent live value" do
    assert {:error, [{"abi_version", _, nil}]} =
             VerifyPins.check(pins(), Map.delete(pins(), "abi_version"))
  end

  test "check/2 refuses an empty pins map even when live is empty" do
    assert {:error, mismatches} = VerifyPins.check(%{}, %{})
    assert Enum.map(mismatches, &elem(&1, 0)) == VerifyPins.keys()
  end

  test "check/2 refuses a key missing from pins and names it" do
    live = pins()
    partial = Map.delete(live, "registry_blake3")

    assert {:error, [{"registry_blake3", nil, _}]} = VerifyPins.check(partial, live)

    assert {:error, [{"registry_blake3", nil, nil}]} =
             VerifyPins.check(partial, Map.delete(live, "registry_blake3"))
  end

  test "check/2 refuses when pinned and live are both nil or pin is empty" do
    live = pins()

    assert {:error, [{"abi_version", nil, nil}]} =
             VerifyPins.check(Map.delete(live, "abi_version"), Map.put(live, "abi_version", nil))

    assert {:error, [{"abi_version", "", ""}]} =
             VerifyPins.check(Map.put(live, "abi_version", ""), Map.put(live, "abi_version", ""))
  end

  test "ggen_sync.sh stages only inside run_sync" do
    script = File.read!(Path.join(@root, "scripts/ggen_sync.sh"))
    [before, rest] = String.split(script, "run_sync() {", parts: 2)
    [body, after_] = String.split(rest, "\n}\n", parts: 2)

    assert body =~ "ontology/.staged"
    refute before <> after_ =~ "mkdir"
    refute before <> after_ =~ ~r/\bcp\b/
    refute before <> after_ =~ ".staged"
  end
end
