# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.OBDA.WorkerGuardianKillTest do
  # The in-flight counter is node-wide: run alone so the baseline is stable.
  use ExUnit.Case, async: false

  alias AshR2RML.OBDA.Worker

  defp in_flight do
    {:ok, 1} = Worker.run(fn -> 1 end)
    :counters.get(:persistent_term.get({Worker, :gate}), 1)
  end

  test "externally killing the guardian releases the slot and starves no caller" do
    baseline = in_flight()
    test_pid = self()

    task =
      Task.async(fn ->
        Worker.run(fn ->
          {:links, links} = Process.info(self(), :links)
          send(test_pid, {:worker_links, links})

          receive do
            :never -> :ok
          end
        end)
      end)

    assert_receive {:worker_links, [guardian]}, 5_000
    assert is_pid(guardian)
    assert :counters.get(:persistent_term.get({Worker, :gate}), 1) == baseline + 1

    Process.exit(guardian, :kill)

    assert {:error, %AshR2RML.Error{code: :REFUSED_WORKER_CRASHED}} = Task.await(task, 5_000)
    assert :counters.get(:persistent_term.get({Worker, :gate}), 1) == baseline

    # Not starved: a full bound's worth of callers is still admitted.
    results =
      1..Worker.max_concurrent()
      |> Enum.map(fn i -> Task.async(fn -> Worker.run(fn -> i end) end) end)
      |> Task.await_many(5_000)

    refute Enum.any?(results, &match?({:error, %{code: :REFUSED_RESOURCE_BOUND}}, &1))
    assert in_flight() == baseline
  end
end
