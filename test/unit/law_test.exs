# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.LawTest do
  use ExUnit.Case, async: true

  alias AshR2RML.Error
  alias AshR2RML.Law
  alias GraphlawEx.Result.Admitted
  alias GraphlawEx.Result.Receipt

  doctest AshR2RML.Law

  @r0 "blake3:" <> String.duplicate("a", 64)
  @r1 "blake3:" <> String.duplicate("b", 64)
  @r2 "blake3:" <> String.duplicate("c", 64)

  defp receipt(parent, child, step),
    do: Receipt.from_map(%{"step" => step, "parent" => parent, "child" => child}, lossless: true)

  defp admitted(states, receipts), do: %Admitted{states: states, receipts: receipts, nquads: ""}

  describe "r_proj/1" do
    test "accepts blake3 ids" do
      assert {:ok, @r0} = Law.r_proj(@r0)
    end

    test "refuses wrong prefix, wrong length, uppercase hex and non-binaries" do
      for bad <- [
            "sha256:" <> String.duplicate("a", 64),
            "blake3:abc",
            "blake3:" <> String.duplicate("A", 64),
            @r0 <> "\n",
            nil,
            42
          ] do
        assert {:error, %Error{code: :REFUSED_PROJECTION_DIGEST_MISMATCH}} = Law.r_proj(bad)
      end
    end
  end

  describe "verify_chain/2" do
    test "closes on a zero-step chain" do
      a = admitted([@r0], [])
      assert {:ok, ^a} = Law.verify_chain(@r0, a)
    end

    test "closes on a linked multi-step chain" do
      a = admitted([@r0, @r1, @r2], [receipt(@r0, @r1, "s1"), receipt(@r1, @r2, "s2")])
      assert {:ok, ^a} = Law.verify_chain(@r0, a)
    end

    test "accepts the raw response map" do
      map = %{
        "states" => [@r0, @r1],
        "receipts" => [%{"step" => "s", "parent" => @r0, "child" => @r1}],
        "nquads" => ""
      }

      assert {:ok, %Admitted{states: [@r0, @r1]}} = Law.verify_chain(@r0, map)
    end

    test "refuses when states[0] differs from R_proj" do
      a = admitted([@r1, @r2], [receipt(@r1, @r2, "s")])

      assert {:error, %Error{code: :REFUSED_PROJECTION_DIGEST_MISMATCH} = e} = Law.verify_chain(@r0, a)
      assert e.details.states_0 == @r1
      assert e.details.r_proj == @r0
    end

    test "refuses when receipts[0].parent differs from R_proj" do
      a = admitted([@r0, @r1], [receipt(@r2, @r1, "s")])

      assert {:error, %Error{code: :REFUSED_PROJECTION_DIGEST_MISMATCH} = e} = Law.verify_chain(@r0, a)
      assert e.details.receipt_0_parent == @r2
    end

    test "refuses a broken link in the middle of the chain" do
      a = admitted([@r0, @r1, @r2], [receipt(@r0, @r1, "s1"), receipt(@r0, @r2, "s2")])

      assert {:error, %Error{code: :REFUSED_CHAIN_OPEN} = e} = Law.verify_chain(@r0, a)
      assert e.details.index == 1
    end

    test "refuses a child that does not match the next state" do
      a = admitted([@r0, @r1], [receipt(@r0, @r2, "s")])
      assert {:error, %Error{code: :REFUSED_CHAIN_OPEN}} = Law.verify_chain(@r0, a)
    end

    test "refuses a receipt count that does not match the transition count" do
      too_few = admitted([@r0, @r1, @r2], [receipt(@r0, @r1, "s1")])
      too_many = admitted([@r0], [receipt(@r0, @r1, "s1")])

      assert {:error, %Error{code: :REFUSED_CHAIN_OPEN}} = Law.verify_chain(@r0, too_few)
      assert {:error, %Error{code: :REFUSED_CHAIN_OPEN}} = Law.verify_chain(@r0, too_many)
    end

    test "verify_chain/3 refuses a truncated reply (states [r_proj], no receipts) for 1 step" do
      a = admitted([@r0], [])
      assert {:ok, ^a} = Law.verify_chain(@r0, a)

      assert {:error, %Error{code: :REFUSED_CHAIN_OPEN} = e} = Law.verify_chain(@r0, a, 1)
      assert e.details.steps == 1
      assert e.details.receipts == 0
    end

    test "verify_chain/3 closes when receipts match the step count" do
      a = admitted([@r0, @r1], [receipt(@r0, @r1, "s")])
      assert {:ok, ^a} = Law.verify_chain(@r0, a, 1)
      assert {:error, %Error{code: :REFUSED_CHAIN_OPEN}} = Law.verify_chain(@r0, a, 2)
    end

    test "refuses non-struct receipts (nil, plain map) with a typed error, not KeyError" do
      for bad <- [nil, %{}, %{"parent" => @r0}, "x"] do
        a = admitted([@r0, @r1], [bad])
        assert {:error, %Error{code: :REFUSED_CHAIN_OPEN}} = Law.verify_chain(@r0, a)
      end

      assert {:error, %Error{code: :REFUSED_CHAIN_OPEN}} =
               Law.verify_chain(@r0, admitted([@r0, @r1], [receipt(@r0, @r1, "s"), nil]))

      assert {:error, %Error{code: :REFUSED_CHAIN_OPEN}} =
               Law.verify_chain(@r0, admitted([@r0], nil))
    end

    test "refuses an empty or missing states list" do
      assert {:error, %Error{code: :REFUSED_CHAIN_OPEN}} = Law.verify_chain(@r0, admitted([], []))
      assert {:error, %Error{code: :REFUSED_CHAIN_OPEN}} = Law.verify_chain(@r0, %{})
    end

    test "refuses a malformed R_proj before inspecting the chain" do
      assert {:error, %Error{code: :REFUSED_PROJECTION_DIGEST_MISMATCH}} =
               Law.verify_chain("nope", admitted([@r0], []))
    end

    test "refusals carry hint and code in the message" do
      {:error, e} = Law.verify_chain(@r0, admitted([@r1], []))
      assert Exception.message(e) =~ "REFUSED_PROJECTION_DIGEST_MISMATCH"
      assert is_binary(e.hint)
    end
  end

  describe "engine round trip (real GraphlawEx pool)" do
    setup do
      if AshR2RML.Graphlaw.available?(),
        do: :ok,
        else: {:skip, "GraphlawEx.Pool has no live member (graphlaw.wasm unavailable)"}
    end

    @nquads "<https://schema.org/name> <https://schema.org/description> \"o\" .\n"

    test "project/2 mints a blake3 R_proj equal to the engine canonical id" do
      assert {:ok, id} = Law.project(@nquads, dialect: "nquads")
      assert {:ok, ^id} = Law.r_proj(id)
      assert {:ok, ^id} = Law.project(@nquads, dialect: "nquads")
    end

    test "run/3 without a lease is refused as unauthorized or lease-required, never admitted" do
      steps = [%{"op" => "noop"}]

      assert {:error, %Error{code: code}} = Law.run(@nquads, steps, dialect: "nquads")
      assert code in [:REFUSED_UNAUTHORIZED, :REFUSED_LEASE_REQUIRED, :REFUSED_INVALID_OPTION]
    end
  end
end
