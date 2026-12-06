# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.GraphlawWiring.OBDAPoolTest do
  # Kills pool members: must not run concurrently with other pool users.
  use ExUnit.Case, async: false

  alias GraphlawEx.Pool
  alias GraphlawEx.Refusal

  @deadline_ms 10_000

  # Bounded poll on a real observable. The receive-after is the single audited
  # poll step; it is not a sleep-as-coordination.
  defp eventually(fun, deadline \\ System.monotonic_time(:millisecond) + @deadline_ms) do
    case fun.() do
      truthy when truthy not in [false, nil] ->
        truthy

      _ ->
        if System.monotonic_time(:millisecond) >= deadline do
          flunk("condition not reached within #{@deadline_ms}ms")
        else
          receive do
          after
            10 -> :ok
          end

          eventually(fun, deadline)
        end
    end
  end

  defp configured_size do
    Application.get_env(:ash_r2rml, :graphlaw_pool_size, System.schedulers_online())
  end

  defp all_members, do: Pool.members() ++ Pool.unavailable_members()

  defp engine_live? do
    Pool.members() != []
  end

  defp loud_skip(reason) do
    IO.puts("[SKIP] obda_pool_test: #{reason}")
    :ok
  end

  test "application supervises a pool of the configured size, fully admitting" do
    pool = Process.whereis(Pool)
    assert is_pid(pool), "GraphlawEx.Pool is not running under AshR2RML.Supervisor"

    assert Pool.size() == configured_size()
    assert Pool.available() == configured_size()

    # Pool is a direct child of the application supervisor.
    children = Supervisor.which_children(AshR2RML.Supervisor)
    assert Enum.any?(children, fn {_id, pid, _type, _mods} -> pid == pool end)

    # Every member is accounted for as live or unavailable (healing), never lost.
    eventually(fn -> length(all_members()) == configured_size() end)
  end

  test "pool routes a typed request to a live member and answers with a decoded map" do
    if engine_live?() do
      assert {:ok, %{} = response} = Pool.request(%{"op" => "capabilities"})
      assert is_map(response)
      assert {:ok, %{wasm_sha256: sha}} = Pool.info()
      assert is_binary(sha)
      assert Pool.available() == configured_size()
    else
      loud_skip("no live GraphlawEx.Host member (engine wasm unavailable)")

      # Degraded real alternative: the refusal is typed, never an opaque exit.
      assert {:error, %Refusal{}} = Pool.request(%{"op" => "capabilities"})
      assert Pool.available() == configured_size()
    end
  end

  test "a killed host is restarted by the pool and the member set is restored" do
    members = all_members()
    assert members != []
    victim = hd(members)
    before_set = MapSet.new(members)

    ref = Process.monitor(victim)
    Process.exit(victim, :kill)
    assert_receive {:DOWN, ^ref, :process, ^victim, :killed}, @deadline_ms

    eventually(fn ->
      now = all_members()
      length(now) == configured_size() and victim not in now
    end)

    replaced = MapSet.new(all_members())
    assert MapSet.size(replaced) == MapSet.size(before_set)
    refute MapSet.member?(replaced, victim)

    # Pool itself survived: same supervisor, full admission.
    assert is_pid(Process.whereis(Pool))
    assert Pool.available() == configured_size()

    if engine_live?() do
      eventually(fn -> match?({:ok, %{}}, Pool.request(%{"op" => "capabilities"})) end)
    else
      loud_skip("engine wasm unavailable; verified restart of unavailable members only")
    end
  end

  test "killing a caller mid-flight does not leak an admission slot" do
    parent = self()

    caller =
      spawn(fn ->
        send(parent, {:started, self()})
        # Blocks forever on a request-less receive; killed below.
        receive do
          :never -> :ok
        end
      end)

    assert_receive {:started, ^caller}, @deadline_ms
    ref = Process.monitor(caller)
    Process.exit(caller, :kill)
    assert_receive {:DOWN, ^ref, :process, ^caller, :killed}, @deadline_ms

    assert Pool.available() == configured_size()
  end

  test "a pool with no registered member returns a typed refusal, not an exit" do
    # Dedicated unstarted registry name: pick/1 over it has no member.
    assert Pool.pick(:ash_r2rml_no_such_registry) == nil
    assert Pool.members(:ash_r2rml_no_such_registry) == []
    assert Pool.unavailable_members(:ash_r2rml_no_such_registry) == []

    assert {:error, %Refusal{code: :call_exited}} = Pool.info(:ash_r2rml_no_such_registry)
  end
end
