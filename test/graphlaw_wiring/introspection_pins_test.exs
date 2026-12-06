# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.GraphlawWiring.IntrospectionPinsTest do
  @moduledoc """
  Chicago-style: real `GraphlawEx.Introspection` / `Capability.Registry` data and the real
  `priv/graphlaw.pins` file compared through `Mix.Tasks.AshR2rml.VerifyPins`.
  """
  use ExUnit.Case, async: true

  alias GraphlawEx.Capability.Registry
  alias GraphlawEx.Introspection
  alias Mix.Tasks.AshR2rml.VerifyPins

  @pins_path Path.expand("../../priv/graphlaw.pins", __DIR__)

  describe "introspection manifest" do
    test "capabilities/0 lists every registry op in registry order" do
      caps = Introspection.capabilities()
      assert Enum.map(caps, & &1.name) == Registry.names()
      assert "capabilities" in Enum.map(caps, & &1.name)
    end

    test "every entry carries the documented plain-data keys" do
      for info <- Introspection.capabilities() do
        assert %{
                 name: name,
                 summary: summary,
                 input: input,
                 output: output,
                 limits: limits,
                 refusals: refusals,
                 refusal_codes: codes
               } = info

        assert is_binary(name) and is_binary(summary)
        assert is_list(input) and is_list(output) and is_map(limits)
        assert is_list(refusals) and is_list(codes)
        assert info.authority_ceiling in [nil, "observe", "select", "construct"]

        for %{kind: kind, class: class} <- refusals do
          assert class in [:invalid, :forbidden, :unknown]
          assert Introspection.error_class(kind) == class
        end
      end
    end

    test "info/1 resolves sparql and refuses unknown names with :error" do
      assert {:ok, %{name: "sparql"}} = Introspection.info("sparql")
      assert Introspection.info("no-such-op") == :error
      assert Introspection.info(:sparql) == :error
    end

    test "the ops ash_r2rml wires are advertised" do
      names = Registry.names()
      for op <- ~w(sparql shacl law), do: assert(op in names)
    end

    test "error_class/1 maps engine refusal kinds" do
      assert Introspection.error_class("EngineRejected") == :invalid
      assert Introspection.error_class("ResourceLimit") == :forbidden
      assert Introspection.error_class("Unsupported") == :unknown
    end
  end

  describe "graphlaw pins" do
    test "priv/graphlaw.pins parses to all four pin keys" do
      pins = @pins_path |> File.read!() |> VerifyPins.parse()
      for key <- VerifyPins.keys(), do: assert(pins[key] not in [nil, ""])
    end

    test "pins agree with graphlaw_ex live values" do
      live = VerifyPins.live()

      if Enum.any?(live, fn {_k, v} -> is_nil(v) end) do
        # loud skip unless ASH_R2RML_REQUIRE_WASM=1 (CI), which makes absence a failure
        if System.get_env("ASH_R2RML_REQUIRE_WASM") == "1" do
          flunk("graphlaw pins: live values unavailable #{inspect(live)}")
        end

        IO.puts("[SKIP] graphlaw pins: live values unavailable #{inspect(live)}")
      else
        pins = @pins_path |> File.read!() |> VerifyPins.parse()
        assert VerifyPins.check(pins, live) == :ok
      end
    end

    test "registry pin equals the registry's own digest and version" do
      pins = @pins_path |> File.read!() |> VerifyPins.parse()
      assert pins["registry_blake3"] == Registry.registry_blake3()
      assert pins["graphlaw_version"] == Registry.graphlaw_version()
      assert pins["abi_version"] == to_string(Registry.abi_version())
    end

    test "a tampered pin is reported as a mismatch (non-vacuous)" do
      pins = @pins_path |> File.read!() |> VerifyPins.parse()
      live = Map.new(VerifyPins.keys(), &{&1, Map.fetch!(pins, &1)})
      assert VerifyPins.check(pins, live) == :ok

      tampered = Map.put(pins, "wasm_blake3", String.duplicate("0", 64))

      assert {:error, [{"wasm_blake3", zeros, live_hash}]} = VerifyPins.check(tampered, live)
      assert zeros == String.duplicate("0", 64)
      assert live_hash == pins["wasm_blake3"]
    end

    test "an absent pin is a mismatch" do
      pins = @pins_path |> File.read!() |> VerifyPins.parse() |> Map.delete("abi_version")
      live = %{"abi_version" => "1"}
      assert {:error, mismatches} = VerifyPins.check(pins, live)
      assert {"abi_version", nil, "1"} in mismatches
    end
  end
end
