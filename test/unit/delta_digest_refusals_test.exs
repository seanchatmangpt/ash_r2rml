# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.DeltaDigestRefusalsTest do
  use ExUnit.Case, async: true

  alias AshR2RML.Delta
  alias AshR2RML.Refusal

  # Before the fix every non-matching shape below raised CaseClauseError.

  test "a real GraphlawEx refusal struct becomes a typed refusal" do
    refusal = GraphlawEx.Refusal.new(:call_exited, "pool gone")
    assert {:error, %Refusal{code: :REFUSED_WORKER_CRASHED, subject: :delta}} = Delta.digest_result({:error, refusal})
  end

  test "a bare error term becomes a typed refusal" do
    assert {:error, %Refusal{code: :REFUSED_WORKER_CRASHED, evidence: %{error: ":boom"}}} =
             Delta.digest_result({:error, :boom})
  end

  test "an ok shape without an id becomes a typed refusal" do
    assert {:error, %Refusal{code: :REFUSED_WORKER_CRASHED, evidence: %{result: "%{other: 1}"}}} =
             Delta.digest_result({:ok, %{other: 1}})
  end

  test "an unexpected term becomes a typed refusal" do
    assert {:error, %Refusal{code: :REFUSED_WORKER_CRASHED}} = Delta.digest_result(:nonsense)
  end

  test "valid blake3 ids and AshR2RML errors keep their existing mapping" do
    assert "blake3:abc" = Delta.digest_result({:ok, %{id: "blake3:abc"}})

    error = AshR2RML.Error.new(:REFUSED_UNAUTHORIZED, message: "no lease")

    assert {:error, %Refusal{code: :REFUSED_UNAUTHORIZED}} = Delta.digest_result({:error, error})
  end

  test "the real canonical op yields a blake3 digest through root_digest" do
    graph = [{"urn:uuid:00000000-0000-0000-0000-000000000001", "https://schema.org/name", {:literal, "a"}}]
    assert "blake3:" <> _ = Delta.root_digest(graph)
  end
end
