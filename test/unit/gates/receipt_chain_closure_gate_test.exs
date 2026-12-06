# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.Gates.ReceiptChainClosureGateTest do
  use ExUnit.Case, async: true

  alias AshR2RML.Error
  alias AshR2RML.Law
  alias GraphlawEx.Result.Admitted
  alias GraphlawEx.Result.Receipt

  defp id(char), do: "blake3:" <> String.duplicate(char, 64)

  defp receipt(step, parent, child),
    do: %Receipt{step: step, parent: parent, child: child}

  # states s0..s2, two receipts linking them
  defp closed do
    states = [id("a"), id("b"), id("c")]

    %Admitted{
      states: states,
      receipts: [
        receipt("https://schema.org/Action", Enum.at(states, 0), Enum.at(states, 1)),
        receipt("https://schema.org/UpdateAction", Enum.at(states, 1), Enum.at(states, 2))
      ],
      nquads: ""
    }
  end

  defp code({:error, %Error{code: code}}), do: code

  test "a closed chain is accepted and returned unchanged" do
    chain = closed()
    assert {:ok, ^chain} = Law.verify_chain(id("a"), chain)
  end

  test "a single-state, zero-receipt chain closes" do
    chain = %Admitted{states: [id("a")], receipts: [], nquads: ""}
    assert {:ok, ^chain} = Law.verify_chain(id("a"), chain)
  end

  test "tampered states[0] is refused as digest mismatch" do
    chain = closed()
    tampered = %{chain | states: List.replace_at(chain.states, 0, id("d"))}
    assert code(Law.verify_chain(id("a"), tampered)) == :REFUSED_PROJECTION_DIGEST_MISMATCH
  end

  test "tampered receipts[0].parent is refused as digest mismatch" do
    chain = closed()
    [r0 | rest] = chain.receipts
    tampered = %{chain | receipts: [%{r0 | parent: id("d")} | rest]}
    assert code(Law.verify_chain(id("a"), tampered)) == :REFUSED_PROJECTION_DIGEST_MISMATCH
  end

  test "malformed R_proj is refused as digest mismatch" do
    assert code(Law.verify_chain("sha256:abc", closed())) == :REFUSED_PROJECTION_DIGEST_MISMATCH
  end

  test "broken link between receipts and states is refused as chain open" do
    chain = closed()
    [r0, r1] = chain.receipts
    tampered = %{chain | receipts: [r0, %{r1 | parent: id("d")}]}
    assert code(Law.verify_chain(id("a"), tampered)) == :REFUSED_CHAIN_OPEN

    tampered_child = %{chain | receipts: [%{r0 | child: id("d")}, r1]}
    assert code(Law.verify_chain(id("a"), tampered_child)) == :REFUSED_CHAIN_OPEN
  end

  test "wrong receipt count is refused as chain open" do
    chain = closed()

    assert code(Law.verify_chain(id("a"), %{chain | receipts: Enum.take(chain.receipts, 1)})) ==
             :REFUSED_CHAIN_OPEN

    extra = chain.receipts ++ [receipt("https://schema.org/Action", id("c"), id("e"))]
    assert code(Law.verify_chain(id("a"), %{chain | receipts: extra})) == :REFUSED_CHAIN_OPEN
  end

  test "a chain with no states is refused as chain open" do
    assert code(Law.verify_chain(id("a"), %Admitted{states: [], receipts: [], nquads: ""})) ==
             :REFUSED_CHAIN_OPEN
  end
end
