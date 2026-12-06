# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.Application do
  @moduledoc """
  OTP application supervisor for AshR2RML.

  Supervises `GraphlawEx.Pool` directly under `AshR2RML.Supervisor` unless
  `config :ash_r2rml, start_graphlaw_pool: false` is set. `GraphlawEx.Application`
  defaults to `auto_start: false`, so `AshR2RML.Application` owns the pool
  exclusively without starting a duplicate single-host `GraphlawEx` process.
  """

  use Application

  @limit_keys [
    :timeout_ms,
    :fuel,
    :fuel_per_ms,
    :instantiate_fuel,
    :memory_limit_bytes,
    :recycle_bytes,
    :max_queue,
    :max_response_bytes,
    :table_elements,
    :instances,
    :tables,
    :memories
  ]

  @impl Application
  def start(_type, _args) do
    configure_kill_switch()
    configure_graphlaw()
    Supervisor.start_link(children(), strategy: :one_for_one, name: AshR2RML.Supervisor)
  end

  @doc """
  Pure projection of `config :ash_r2rml` onto `config :graphlaw_ex` keys.

  `:graphlaw_lease_policy` (`:required` | `:none_allowed`) maps to `:lease_policy`;
  `:graphlaw_limits` (keyword of graphlaw_ex limit keys) is passed through, unknown
  keys dropped. Absent keys are omitted so graphlaw_ex defaults (lease policy
  `:required`) stay in force.

      iex> AshR2RML.Application.graphlaw_env(graphlaw_lease_policy: :required,
      ...>   graphlaw_limits: [max_queue: 8, bogus: 1])
      [lease_policy: :required, max_queue: 8]
      iex> AshR2RML.Application.graphlaw_env([])
      []
  """
  @spec graphlaw_env(keyword()) :: keyword()
  def graphlaw_env(cfg) when is_list(cfg) do
    policy =
      case Keyword.get(cfg, :graphlaw_lease_policy) do
        p when p in [:required, :none_allowed] -> [lease_policy: p]
        _ -> []
      end

    limits =
      case Keyword.get(cfg, :graphlaw_limits, []) do
        l when is_list(l) -> Keyword.take(l, @limit_keys)
        _ -> []
      end

    policy ++ limits
  end

  defp configure_graphlaw do
    :ash_r2rml
    |> Application.get_all_env()
    |> graphlaw_env()
    |> Enum.each(fn {k, v} -> Application.put_env(:graphlaw_ex, k, v) end)
  end

  @doc """
  Child specs for the current configuration (pure: no environment writes).
  `GraphlawEx.KillSwitch.Server` is included only when `:kill_switch_path` is
  configured, and is ordered BEFORE the pool so a persisted trip is enforced before
  any worker serves a call. `start/2` hands the path to `GraphlawEx.KillSwitch.Store`
  through `:graphlaw_ex, :kill_switch_path` before the children start.
  """
  @spec children() :: [Supervisor.child_spec() | {module(), term()} | module()]
  def children do
    kill_switch_children() ++ pool_children()
  end

  defp configure_kill_switch do
    case Application.get_env(:ash_r2rml, :kill_switch_path) do
      path when is_binary(path) and path != "" ->
        Application.put_env(:graphlaw_ex, :kill_switch_path, path)

      _ ->
        :ok
    end
  end

  defp pool_children do
    if Application.get_env(:ash_r2rml, :start_graphlaw_pool, true) do
      [{GraphlawEx.Pool, AshR2RML.Graphlaw.pool_opts()}]
    else
      []
    end
  end

  defp kill_switch_children do
    case Application.get_env(:ash_r2rml, :kill_switch_path) do
      path when is_binary(path) and path != "" -> [GraphlawEx.KillSwitch.Server]
      _ -> []
    end
  end
end
