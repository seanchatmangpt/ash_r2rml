# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule Mix.Tasks.AshR2rml.VerifyPins do
  @shortdoc "Verifies priv/graphlaw.pins against graphlaw_ex's live pins (offline, O(1))"

  @moduledoc """
  Compares `priv/graphlaw.pins` with the values `graphlaw_ex` carries:

    * `graphlaw_version` and `abi_version` from `GraphlawEx.WasmConfig.manifest/0`
    * `wasm_blake3` from `GraphlawEx.WasmConfig.pinned_blake3/0`
    * `registry_blake3` from `GraphlawEx.Capability.Registry.registry_blake3/0`

  The registry's own `graphlaw_version/0` and `abi_version/0` must also agree with the MANIFEST.

  No network, no artifact read. Raises with `REFUSED_ARTIFACT_INTEGRITY` on any mismatch.

      mix ash_r2rml.verify_pins
  """

  use Mix.Task

  @keys ~w(graphlaw_version abi_version wasm_blake3 registry_blake3)
  @pins_path Path.expand("../../../priv/graphlaw.pins", __DIR__)

  @doc "The four pin keys, in canonical order."
  @spec keys() :: [String.t()]
  def keys, do: @keys

  @doc """
  Parses pins text (`key=value` lines; blank lines and `#` comments ignored).

      iex> Mix.Tasks.AshR2rml.VerifyPins.parse("# c\\na=1\\n\\nb = two\\n")
      %{"a" => "1", "b" => "two"}
  """
  @spec parse(String.t()) :: %{optional(String.t()) => String.t()}
  def parse(text) when is_binary(text) do
    text
    |> String.split(["\r\n", "\n"])
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == "" or String.starts_with?(&1, "#")))
    |> Enum.flat_map(fn line ->
      case String.split(line, "=", parts: 2) do
        [k, v] -> [{String.trim(k), String.trim(v)}]
        _ -> []
      end
    end)
    |> Map.new()
  end

  @doc """
  Pure comparison of pinned values against live values (both string-keyed maps).

  Returns `:ok` or `{:error, mismatches}` where each mismatch is
  `{key, pinned, live}` (`nil` marks an absent value).

      iex> pins = %{"abi_version" => "1"}
      iex> Mix.Tasks.AshR2rml.VerifyPins.check(pins, %{"abi_version" => "1"})
      :ok
      iex> Mix.Tasks.AshR2rml.VerifyPins.check(pins, %{"abi_version" => "2"})
      {:error, [{"abi_version", "1", "2"}]}
  """
  @spec check(map(), map()) :: :ok | {:error, [{String.t(), String.t() | nil, String.t() | nil}]}
  def check(pins, live) when is_map(pins) and is_map(live) do
    keys = pins |> Map.keys() |> Enum.concat(@keys) |> Enum.uniq()

    mismatches =
      Enum.flat_map(keys, fn k ->
        pinned = Map.get(pins, k)
        live_v = Map.get(live, k)

        if pinned in [nil, ""] or pinned != live_v, do: [{k, pinned, live_v}], else: []
      end)

    case mismatches do
      [] -> :ok
      mismatches -> {:error, mismatches}
    end
  end

  @doc "Live values from graphlaw_ex public functions, string-keyed."
  @spec live() :: %{String.t() => String.t() | nil}
  def live do
    manifest =
      case GraphlawEx.WasmConfig.manifest() do
        {:ok, m} -> m
        _ -> %{}
      end

    %{
      "graphlaw_version" => stringify(manifest["graphlaw_version"]),
      "abi_version" => stringify(manifest["abi_version"]),
      "wasm_blake3" => GraphlawEx.WasmConfig.pinned_blake3(),
      "registry_blake3" => GraphlawEx.Capability.Registry.registry_blake3()
    }
  end

  @impl Mix.Task
  def run(_args) do
    Mix.Task.run("app.config")
    Application.load(:graphlaw_ex)

    pins =
      case File.read(@pins_path) do
        {:ok, text} -> parse(text)
        {:error, reason} -> Mix.raise("REFUSED_ARTIFACT_INTEGRITY: cannot read #{@pins_path}: #{inspect(reason)}")
      end

    live = live()

    case check(pins, live) |> and_registry_agrees(live) do
      :ok ->
        Mix.shell().info("ash_r2rml: graphlaw pins OK")

      {:error, mismatches} ->
        detail = Enum.map_join(mismatches, "; ", fn {k, p, l} -> "#{k}: pinned=#{inspect(p)} live=#{inspect(l)}" end)
        Mix.raise("REFUSED_ARTIFACT_INTEGRITY: #{detail}")
    end
  end

  # The registry (GraphlawEx.Capability.Registry) must describe the same release and ABI as the
  # wasm MANIFEST; a disagreement is an integrity mismatch even when every pin matches.
  defp and_registry_agrees(:ok, live) do
    reg = %{
      "graphlaw_version" => GraphlawEx.Capability.Registry.graphlaw_version(),
      "abi_version" => stringify(GraphlawEx.Capability.Registry.abi_version())
    }

    mismatches =
      for {k, v} <- reg, live[k] != v, do: {"registry." <> k, live[k], v}

    if mismatches == [], do: :ok, else: {:error, mismatches}
  end

  defp and_registry_agrees(error, _live), do: error

  defp stringify(nil), do: nil
  defp stringify(v) when is_binary(v), do: v
  defp stringify(v), do: to_string(v)
end
