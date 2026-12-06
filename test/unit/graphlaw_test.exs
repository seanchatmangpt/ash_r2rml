# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.GraphlawTest do
  use ExUnit.Case, async: true

  alias AshR2RML.Error
  alias AshR2RML.Graphlaw
  alias GraphlawEx.Refusal, as: GraphlawRefusal

  describe "translate_refusal/1 and Error.from_graphlaw/1" do
    test "maps every GraphlawEx.Refusal code to a valid AshR2RML.Error catalog code" do
      valid_codes = MapSet.new(Error.codes())

      for code <- GraphlawRefusal.codes() do
        refusal = GraphlawRefusal.new(code, "test #{code}", %{"k" => "v"})
        err = Graphlaw.translate_refusal(refusal)

        assert %Error{} = err
        assert MapSet.member?(valid_codes, err.code), "code #{inspect(err.code)} not in AshR2RML.Error.codes/0"
        assert err.details.graphlaw_code == code
        assert err.details.graphlaw_class == refusal.class
        assert err.details.broken_term == refusal.broken_term
        assert err.details.graphlaw_details == %{"k" => "v"}
        assert Error.from_graphlaw(refusal) == err
      end
    end

    test "preserves retryable?/1 semantics" do
      for code <- [:call_timeout, :fuel_exhausted] do
        err = code |> GraphlawRefusal.new() |> Graphlaw.translate_refusal()
        assert err.code == :REFUSED_QUERY_TIMEOUT
        assert Error.retryable?(err)
      end

      for code <- [:saturated, :resource_limit, :call_trapped, :wasm_digest_mismatch, :lease_revoked] do
        err = code |> GraphlawRefusal.new() |> Graphlaw.translate_refusal()
        refute Error.retryable?(err)
      end
    end

    test "handles unknown/future refusal codes without raising" do
      synthetic = %GraphlawRefusal{
        code: :future_engine_code,
        class: :unsupported,
        broken_term: :R_missing_standing,
        message: "future refusal",
        details: %{},
        raw: %{"code" => "FutureCode"}
      }

      err = Graphlaw.translate_refusal(synthetic)
      assert %Error{code: :REFUSED_WORKER_CRASHED} = err
      assert err.details.graphlaw_code == :future_engine_code
      assert err.details.raw == %{"code" => "FutureCode"}
    end
  end

  describe "request/2 option validation" do
    test "refuses non-positive timeout_ms with REFUSED_INVALID_OPTION" do
      for bad <- [0, -10, "500", nil] do
        assert {:error, %Error{code: :REFUSED_INVALID_OPTION}} =
                 Graphlaw.request(%{"op" => "capabilities"}, timeout_ms: bad)
      end
    end
  end

  describe "live supervised GraphlawEx.Pool" do
    test "starts automatically under AshR2RML.Supervisor and answers info/0 and capabilities" do
      assert Process.whereis(AshR2RML.Supervisor) != nil
      assert Process.whereis(GraphlawEx.Pool) != nil
      assert Graphlaw.available?()
      assert Graphlaw.healthy?()

      assert {:ok, %{wasm_sha256: sha}} = Graphlaw.info()
      assert is_binary(sha) and byte_size(sha) == 64

      assert {:ok, %GraphlawEx.Result.Capabilities{}} = Graphlaw.request(%{"op" => "capabilities"})
    end

    test "emits telemetry span events on request/2" do
      test_pid = self()
      handler_id = "graphlaw-test-#{System.unique_integer([:positive])}"

      :telemetry.attach_many(
        handler_id,
        [
          [:ash_r2rml, :graphlaw, :request, :start],
          [:ash_r2rml, :graphlaw, :request, :stop]
        ],
        fn event, measurements, metadata, _config ->
          send(test_pid, {:telemetry, event, measurements, metadata})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler_id) end)

      assert {:ok, _} = Graphlaw.request(%{"op" => "capabilities"})

      assert_receive {:telemetry, [:ash_r2rml, :graphlaw, :request, :start], %{system_time: _}, %{op: "capabilities"}}

      assert_receive {:telemetry, [:ash_r2rml, :graphlaw, :request, :stop], %{duration: _},
                      %{op: "capabilities", status: :ok}}
    end

    test "translates an unknown capability refusal into AshR2RML.Error" do
      assert {:error, %Error{} = err} = Graphlaw.request(%{"op" => "__nonexistent_op__"})
      assert err.code in Error.codes()
      assert err.details.graphlaw_code == :unknown_capability
    end
  end
end
