# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.GraphlawSeamTest do
  use ExUnit.Case, async: true

  alias AshR2RML.Error
  alias AshR2RML.Graphlaw
  alias GraphlawEx.Capability.Refusal, as: CapRefusal
  alias GraphlawEx.Refusal, as: GraphlawRefusal

  describe "authority is enforced through Dispatch.run/3" do
    test "a law request without a signed lease under :required policy is REFUSED_LEASE_REQUIRED" do
      assert {:error, %Error{code: :REFUSED_LEASE_REQUIRED} = err} =
               Graphlaw.run("law", %{"steps" => []}, lease_policy: :required)

      assert err.details.graphlaw_code == :ceiling_unmet
      assert err.details.graphlaw_public_code == :REFUSED_LEASE_REQUIRED
      assert err.details.graphlaw_category == :forbidden
    end

    test "request/2 routes through the same gate" do
      assert {:error, %Error{code: :REFUSED_LEASE_REQUIRED}} =
               Graphlaw.request(%{"op" => "law", "steps" => []}, lease_policy: :required)
    end

    test "a malformed lease is REFUSED_UNAUTHORIZED" do
      assert {:error, %Error{code: :REFUSED_UNAUTHORIZED}} =
               Graphlaw.run("law", %{"steps" => []}, lease: "not-a-lease", lease_policy: :required)
    end

    test "request/2 without a binary op is REFUSED_INVALID_OPTION" do
      assert {:error, %Error{code: :REFUSED_INVALID_OPTION}} = Graphlaw.request(%{"nope" => 1})
    end

    test "observe-floor ops run on the pool and return the decoded result" do
      assert {:ok, %GraphlawEx.Result.Capabilities{}} = Graphlaw.run("capabilities")
    end
  end

  describe "Telemetry.admit/3 wraps run/3" do
    test "emits an admit stop event for the op with the refused outcome" do
      id = "graphlaw-seam-#{System.unique_integer([:positive])}"
      test_pid = self()

      :telemetry.attach(
        id,
        [:graphlaw_ex, :admit, :stop],
        fn _e, _m, meta, _c -> send(test_pid, {:admit, meta}) end,
        nil
      )

      on_exit(fn -> :telemetry.detach(id) end)

      assert {:error, %Error{}} = Graphlaw.run("law", %{"steps" => []}, lease_policy: :required)
      assert_receive {:admit, %{op: "law", outcome: :refused}}
    end
  end

  describe "refusal translation" do
    test "authority codes map to REFUSED_UNAUTHORIZED" do
      for code <- [:malformed_lease, :lease_not_carried, :trusted_keys_absent] do
        err = code |> CapRefusal.build() |> Graphlaw.translate_refusal()
        assert err.code == :REFUSED_UNAUTHORIZED
        assert err.details.graphlaw_code == code
      end

      err = Graphlaw.translate_refusal(CapRefusal.ceiling_unmet("below floor", %{"required_by" => "op"}))
      assert err.code == :REFUSED_UNAUTHORIZED
    end

    test "the required-policy ceiling refusal maps to REFUSED_LEASE_REQUIRED" do
      refusal = CapRefusal.ceiling_unmet("policy", %{"required_by" => "lease_policy"})
      assert Graphlaw.translate_refusal(refusal).code == :REFUSED_LEASE_REQUIRED
    end

    test "lease_revoked carries a hint and maps to REFUSED_LEASE_REQUIRED" do
      err = :lease_revoked |> GraphlawRefusal.new() |> Graphlaw.translate_refusal()
      assert err.code == :REFUSED_LEASE_REQUIRED
      assert err.hint =~ "revocation"
      assert err.details.graphlaw_category == :forbidden
    end

    test "engine kinds map to dialect and raw-sql codes" do
      ambiguous = CapRefusal.build(:engine_refused, "x", %{"kind" => "ambiguous"})
      assert Graphlaw.translate_refusal(ambiguous).code == :REFUSED_AMBIGUOUS_DIALECT

      raw_sql = CapRefusal.build(:engine_refused, "x", %{"kind" => "RawSqlForbidden"})
      assert Graphlaw.translate_refusal(raw_sql).code == :REFUSED_RAW_SQL_FORBIDDEN
    end

    test "tier mismatch and artifact integrity keep their own codes" do
      tier = CapRefusal.build(:REFUSED_TIER_MISMATCH)
      assert Graphlaw.translate_refusal(tier).code == :REFUSED_TIER_MISMATCH

      err = :wasm_digest_mismatch |> GraphlawRefusal.new() |> Graphlaw.translate_refusal()
      assert err.code == :REFUSED_ARTIFACT_INTEGRITY
    end

    test "translate/1 normalizes arbitrary terms and passes AshR2RML.Error through" do
      assert %Error{code: :REFUSED_INVALID_OPTION} = Graphlaw.translate({:nif_error, :boom})
      existing = Error.new(:REFUSED_QUERY_TIMEOUT)
      assert Graphlaw.translate(existing) == existing
    end
  end

  describe "refusal vocabulary" do
    test "the five new codes are in the catalog with hints" do
      for code <- [
            :REFUSED_AMBIGUOUS_DIALECT,
            :REFUSED_TIER_MISMATCH,
            :REFUSED_RAW_SQL_FORBIDDEN,
            :REFUSED_ARTIFACT_INTEGRITY,
            :REFUSED_LEASE_REQUIRED
          ] do
        assert code in Error.codes()
        assert is_binary(Error.new(code).hint)
      end
    end
  end
end
