# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.Gates.UpstreamPinGateTest do
  use ExUnit.Case, async: true

  alias Mix.Tasks.AshR2rml.VerifyPins

  @pins_path Path.expand("../../../priv/graphlaw.pins", __DIR__)

  defp pins do
    assert {:ok, text} = File.read(@pins_path)
    VerifyPins.parse(text)
  end

  test "priv/graphlaw.pins parses and carries all four pin keys with non-empty values" do
    pins = pins()

    for key <- VerifyPins.keys() do
      assert is_binary(pins[key]) and pins[key] != "", "pin #{key} missing or empty"
    end
  end

  # No pin key is a 40-hex git SHA: graphlaw_version/abi_version are versions, the other two
  # are blake3 digests (64 hex, registry with a "blake3:" prefix). Format is asserted per key.
  @pin_formats %{
    "graphlaw_version" => ~r/^\d+\.\d+\.\d+$/,
    "abi_version" => ~r/^\d+$/,
    "wasm_blake3" => ~r/^[0-9a-f]{64}$/,
    "registry_blake3" => ~r/^blake3:[0-9a-f]{64}$/
  }

  test "every pin value has the well-formed shape for its key" do
    pins = pins()

    for key <- VerifyPins.keys() do
      assert pins[key] =~ Map.fetch!(@pin_formats, key), "pin #{key} malformed: #{inspect(pins[key])}"
    end
  end

  test "parser output for malformed pin text fails the format check" do
    bad = VerifyPins.parse("wasm_blake3=NOT-A-HASH\nregistry_blake3=blake3:xyz\nabi_version=one\n")
    refute bad["wasm_blake3"] =~ @pin_formats["wasm_blake3"]
    refute bad["registry_blake3"] =~ @pin_formats["registry_blake3"]
    refute bad["abi_version"] =~ @pin_formats["abi_version"]
    refute is_binary(bad["graphlaw_version"])
  end

  test "mix.exs declares graphlaw_ex as a direct dependency" do
    names = for dep <- Mix.Project.config()[:deps], do: elem(dep, 0)
    assert :graphlaw_ex in names
  end

  test "pins match graphlaw_ex live values" do
    assert VerifyPins.check(pins(), VerifyPins.live()) == :ok
  end

  test "every mutated pin is refused with its key named" do
    live = VerifyPins.live()

    for key <- VerifyPins.keys() do
      mutated = Map.put(pins(), key, "mutated-" <> to_string(Map.get(pins(), key)))
      assert {:error, mismatches} = VerifyPins.check(mutated, live)
      assert Enum.any?(mismatches, fn {k, _pinned, _live} -> k == key end)
    end
  end

  test "a pin absent from the pins file is refused" do
    [key | _] = VerifyPins.keys()
    assert {:error, mismatches} = VerifyPins.check(Map.delete(pins(), key), VerifyPins.live())
    assert Enum.any?(mismatches, fn {k, pinned, _} -> k == key and is_nil(pinned) end)
  end
end
