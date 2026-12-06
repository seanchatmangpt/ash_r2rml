# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.GraphlawWiring.AuthorityKillswitchTest do
  # async: false -- the kill-switch epoch lives in a node-global :persistent_term and
  # the lease policy / test-mode flags in the :graphlaw_ex application env.
  use ExUnit.Case, async: false

  alias AshR2RML.Error
  alias AshR2RML.Graphlaw
  alias GraphlawEx.Authority
  alias GraphlawEx.KillSwitch
  alias GraphlawEx.KillSwitch.Ed25519

  setup do
    prior_mode = Application.fetch_env(:graphlaw_ex, :kill_switch_test_mode)
    prior_policy = Application.fetch_env(:graphlaw_ex, :lease_policy)

    Application.put_env(:graphlaw_ex, :kill_switch_test_mode, true)
    :ok = KillSwitch.reset()

    on_exit(fn ->
      # Test mode is still on here, so the erase is lawful; then restore app env.
      :ok = KillSwitch.reset()
      restore(:kill_switch_test_mode, prior_mode)
      restore(:lease_policy, prior_policy)
    end)

    :ok
  end

  defp restore(key, {:ok, v}), do: Application.put_env(:graphlaw_ex, key, v)
  defp restore(key, :error), do: Application.delete_env(:graphlaw_ex, key)

  defp revocation_doc(epoch, scope) do
    rev = %{"epoch" => epoch, "scope" => scope, "issued_unix" => 1_769_000_000, "reason" => "wiring-test"}
    seed = :binary.copy(<<7>>, 32)
    {public, sig} = Ed25519.sign(seed, KillSwitch.canonical_json(rev))

    doc = %{
      "revocation" => rev,
      "attestation" => %{
        "key_id" => "ops-test",
        "alg" => "ed25519",
        "signature" => Base.encode16(sig, case: :lower)
      }
    }

    {doc, %{"ops-test" => Base.encode16(public, case: :lower)}}
  end

  describe "lease policy fails closed (pure authority gate)" do
    test "default policy is :required" do
      Application.delete_env(:graphlaw_ex, :lease_policy)
      assert Authority.lease_policy() == :required
    end

    test "a lease-less law request is refused up front" do
      assert {:error, refusal} = Authority.check_request(%{"op" => "law", "steps" => []}, nil, [])
      assert refusal.code == :ceiling_unmet
      assert refusal.details["required_by"] == "lease_policy"
    end

    test "the sql op floor is :construct; no lease and an unsigned lease are both refused" do
      assert {:error, %{code: :ceiling_unmet}} = Authority.check_op("sql", nil)
      assert {:error, %{code: :ceiling_unmet}} = Authority.check_op("sql", %{ceiling: :construct})
    end

    test "a malformed lease is refused, never downgraded to observe" do
      assert {:error, %{code: :malformed_lease}} = Authority.check_op("sparql", "not-a-lease")
      assert {:error, %{code: :malformed_lease}} = Authority.check_op("sparql", %{signed_lease: 42})
    end

    test "an unknown op is refused as unknown_capability" do
      assert {:error, %{code: :unknown_capability}} = Authority.check_op("no-such-op", nil)
    end
  end

  describe "authority refusals through AshR2RML.Graphlaw.run/3" do
    test "lease-less law is REFUSED_LEASE_REQUIRED with forbidden category" do
      assert {:error, %Error{code: :REFUSED_LEASE_REQUIRED} = err} =
               Graphlaw.run("law", %{"steps" => []}, lease_policy: :required)

      assert err.details.graphlaw_category == :forbidden
    end

    test "lease-less sql is REFUSED_UNAUTHORIZED" do
      assert {:error, %Error{code: :REFUSED_UNAUTHORIZED} = err} = Graphlaw.sql(%{text: ""}, [])
      assert Error.graphlaw_class(err) == err.details.graphlaw_class
      assert err.class == :forbidden
    end

    test "a malformed lease is REFUSED_UNAUTHORIZED" do
      assert {:error, %Error{code: :REFUSED_UNAUTHORIZED}} =
               Graphlaw.run("law", %{"steps" => []}, lease: "garbage")
    end

    test "an unsigned lease claiming construct cannot self-grant" do
      assert {:error, %Error{code: :REFUSED_UNAUTHORIZED}} =
               Graphlaw.sql(%{text: ""}, lease: %{ceiling: :construct})
    end
  end

  describe "kill switch" do
    test "install refuses a document signed by an untrusted key and leaves the epoch at 0" do
      {doc, _keys} = revocation_doc(5, "all")
      assert {:error, refusal} = KillSwitch.install(doc, %{"someone-else" => String.duplicate("00", 32)})
      assert refusal.code == :lease_revoked
      assert KillSwitch.current_epoch() == 0
      assert KillSwitch.check(String.duplicate("a", 64)) == :ok
    end

    test "install refuses a tampered revocation (signature does not verify)" do
      {doc, keys} = revocation_doc(5, "all")
      tampered = put_in(doc, ["revocation", "epoch"], 6)
      assert {:error, refusal} = KillSwitch.install(tampered, keys)
      assert refusal.details.reason == :invalid_signature
      assert KillSwitch.current_epoch() == 0
    end

    test "a trusted revocation trips the switch fail-closed; stale epochs cannot roll it back" do
      digest = String.duplicate("b", 64)
      {doc, keys} = revocation_doc(9, "all")

      assert {:ok, %{epoch: 9, scope: "all"}} = KillSwitch.install(doc, keys)
      assert KillSwitch.current_epoch() == 9
      assert {:error, revoked} = KillSwitch.check(digest)
      assert revoked.code == :lease_revoked

      {older, keys2} = revocation_doc(3, String.duplicate("c", 64))
      assert {:error, stale} = KillSwitch.install(older, keys2)
      assert stale.details.reason == :stale_epoch
      assert KillSwitch.current_epoch() == 9
      assert {:error, _} = KillSwitch.check(digest)
    end

    test "a scoped revocation covers only its digest" do
      covered = String.duplicate("d", 64)
      {doc, keys} = revocation_doc(2, covered)
      assert {:ok, _} = KillSwitch.install(doc, keys)
      assert {:error, _} = KillSwitch.check(covered)
      assert KillSwitch.check(String.duplicate("e", 64)) == :ok
    end

    test "reset is refused outside test mode" do
      Application.put_env(:graphlaw_ex, :kill_switch_test_mode, false)
      assert {:error, refusal} = KillSwitch.reset()
      assert refusal.details.reason == :test_only
      Application.put_env(:graphlaw_ex, :kill_switch_test_mode, true)
    end

    test "an engine call after an all-scope revocation is refused as lease-required, then recovers after reset" do
      assert Graphlaw.available?(),
             "GraphlawEx.Pool has no live member (graphlaw.wasm unavailable); engine-backed court cannot run"

      assert {:ok, %GraphlawEx.Result.Capabilities{}} = Graphlaw.run("capabilities")

      {doc, keys} = revocation_doc(11, "all")
      assert {:ok, _} = KillSwitch.install(doc, keys)

      assert {:error, %Error{code: :REFUSED_LEASE_REQUIRED} = err} = Graphlaw.run("capabilities")
      assert err.details.graphlaw_code == :lease_revoked
      assert err.hint =~ "revocation"

      :ok = KillSwitch.reset()
      assert {:ok, %GraphlawEx.Result.Capabilities{}} = Graphlaw.run("capabilities")
    end
  end
end
