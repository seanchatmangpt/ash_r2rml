# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
#
# SPDX-License-Identifier: MIT

# Tiered tests: `:postgres` is excluded by default; run with `mix test --include postgres`.
# `:sqlite` stays included; lane contract files guard on AshSqlite availability.
ExUnit.start(exclude: [:postgres])

# The GraphlawEx pool loads its WASM engine asynchronously; poll the observable (bounded) so
# engine-backed tests never race pool startup.
deadline = System.monotonic_time(:millisecond) + 60_000

wait_ready = fn wait_ready ->
  cond do
    GraphlawEx.Pool.members() != [] ->
      :ready

    System.monotonic_time(:millisecond) > deadline ->
      :timeout

    true ->
      receive do
      after
        50 -> wait_ready.(wait_ready)
      end
  end
end

wait_ready.(wait_ready)
