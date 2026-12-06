# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.MaterializationBound do
  @moduledoc false
  # Fail-closed default bounds for the pure materializers (Parity, Delta, NQuads): an item bound
  # (`:max`, default application env `:max_materialization_items`, else
  # `GraphlawEx.Capability.Limits.datalog_derived_facts/0`) and a byte bound
  # (`:max_bytes`, default env `:max_materialization_bytes`, else
  # `Limits.datalog_output_bytes/0`, measured with
  # `:erlang.external_size/1`, which does not allocate the encoding). `:infinity` opts out.

  alias AshR2RML.Refusal

  alias GraphlawEx.Capability.Limits

  @doc """
  The engine-derived default bounds: items from `Limits.datalog_derived_facts/0`, bytes from
  `Limits.datalog_output_bytes/0`, and join steps from `Limits.datalog_join_steps/0`
  (informational; the pure materializers do not join).
  """
  @spec defaults() :: %{
          items: non_neg_integer(),
          bytes: non_neg_integer(),
          join_steps: non_neg_integer()
        }
  def defaults do
    %{
      items: Limits.datalog_derived_facts(),
      bytes: Limits.datalog_output_bytes(),
      join_steps: Limits.datalog_join_steps()
    }
  end

  @spec check(atom(), String.t(), non_neg_integer(), term(), keyword()) ::
          :ok | {:error, Refusal.t()}
  def check(subject, label, count, term, opts) do
    %{items: default_items, bytes: default_bytes} = defaults()
    unsafe? = Keyword.get(opts, :unsafe, false) == true
    items = limit(opts, :max, :max_materialization_items, default_items, unsafe?)
    bytes = limit(opts, :max_bytes, :max_materialization_bytes, default_bytes, unsafe?)

    cond do
      exceeds?(count, items) ->
        refuse(subject, "#{label} count #{count} exceeds max #{items}", %{count: count, max: items})

      bytes != :infinity and exceeds?(:erlang.external_size(term), bytes) ->
        size = :erlang.external_size(term)

        refuse(subject, "#{label} size #{size} bytes exceeds max_bytes #{bytes}", %{
          bytes: size,
          max_bytes: bytes
        })

      true ->
        :ok
    end
  end

  # `:infinity` is honoured only with an explicit `unsafe: true` opt; otherwise fail closed
  # to the configured default.
  defp limit(opts, key, env_key, default, unsafe?) do
    case Keyword.fetch(opts, key) do
      {:ok, :infinity} when unsafe? -> :infinity
      # Caller :infinity without `unsafe: true` fails closed to the engine default, not the
      # app env: an explicit opt-out must not be silently downgraded to a tighter env bound.
      {:ok, :infinity} -> default
      {:ok, n} when is_integer(n) and n >= 0 -> n
      _ -> env_limit(env_key, default, unsafe?)
    end
  end

  defp env_limit(env_key, default, unsafe?) do
    case Application.get_env(:ash_r2rml, env_key, default) do
      :infinity when not unsafe? -> default
      other -> other
    end
  end

  defp exceeds?(_n, :infinity), do: false
  defp exceeds?(n, max), do: n > max

  defp refuse(subject, detail, evidence) do
    {:error, Refusal.new(:REFUSED_RESOURCE_BOUND, subject, detail, evidence)}
  end
end
